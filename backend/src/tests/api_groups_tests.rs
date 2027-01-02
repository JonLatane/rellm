//! Groups through the gRPC API: making and changing one, joining, inviting and leaving, and what of its posts a member, a moderator and
//! a passer-by see.

use tonic::Code;

use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::tests::factories::{GroupOpts, PostOpts, create_group, create_membership, create_post, create_user, grant_permissions, nobody_id};
use crate::tests::server::{TestApi, access_token, refusal, with_token};

/// A user and the token they call with.
fn person(api: &TestApi, name: &str, permissions: Vec<Permission>) -> (models::User, String) {
    let conn = &mut api.conn();
    let user = create_user(conn, name);
    if !permissions.is_empty() {
        grant_permissions(conn, &user, permissions);
    }
    let token = access_token(conn, &user);
    (user, token)
}

fn group_called(name: &str) -> Group {
    Group {
        name: name.to_string(),
        description: "For specs".to_string(),
        visibility: Visibility::GlobalPublic as i32,
        default_membership_moderation: Moderation::Unmoderated as i32,
        default_post_moderation: Moderation::Unmoderated as i32,
        default_event_moderation: Moderation::Unmoderated as i32,
        ..Default::default()
    }
}

fn membership(user: &models::User, group: &Group) -> Membership {
    Membership { user_id: user.id.to_proto_id(), group_id: group.id.clone(), ..Default::default() }
}

async fn member_count(api: &mut TestApi, group: &Group) -> u32 {
    let request = GetGroupsRequest { group_id: Some(group.id.clone()), ..Default::default() };
    api.client.get_groups(request).await.unwrap().into_inner().groups[0].member_count
}

async fn members(api: &mut TestApi, token: &str, request: GetMembersRequest) -> Vec<String> {
    let found = api.client.get_members(with_token(token, request)).await.unwrap().into_inner();
    let mut names: Vec<_> = found.members.into_iter().map(|m| m.user.unwrap().username).collect();
    names.sort();
    names
}

#[tokio::test(flavor = "multi_thread")]
async fn a_group_is_made_by_its_first_admin_and_found_by_name() {
    let mut api = TestApi::new();
    let (_, token) = person(&api, "grp_maker", vec![Permission::CreateGroups]);
    let (_, other) = person(&api, "grp_other", vec![]);
    assert_eq!(refusal(api.client.create_group(with_token(&other, group_called("Chess Club"))).await).1, "permission_CREATE_GROUPS_required");

    let made = api.client.create_group(with_token(&token, group_called("Chess Club!"))).await.unwrap().into_inner();
    assert_eq!((made.shortname.as_str(), made.member_count), ("ChessClub", 1));
    assert_eq!(made.default_membership_permissions, [Permission::ViewPosts as i32, Permission::ViewEvents as i32], "what members may do by default");
    assert_eq!(made.current_user_membership.as_ref().unwrap().permissions, [Permission::Admin as i32]);
    assert_eq!(refusal(api.client.create_group(with_token(&token, group_called("Chess Club!"))).await).1, "duplicate_group_name");

    for request in [
        GetGroupsRequest { group_id: Some(made.id.clone()), ..Default::default() },
        GetGroupsRequest { group_name: Some("chess cl".to_string()), ..Default::default() },
        GetGroupsRequest { group_shortname: Some("chessclub".to_string()), ..Default::default() },
    ] {
        let found = api.client.get_groups(request.clone()).await.unwrap().into_inner();
        assert_eq!((found.groups.len(), found.has_next_page), (1, Some(false)), "{request:?}");
        assert_eq!(found.groups[0].id, made.id);
        assert!(found.groups[0].current_user_membership.is_none(), "asked by nobody");
    }
    let garbled = GetGroupsRequest { group_id: Some("!".to_string()), ..Default::default() };
    assert_eq!(refusal(api.client.get_groups(garbled).await).0, Code::InvalidArgument);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_group_is_checked_before_it_is_stored() {
    let mut api = TestApi::new();
    let (_, token) = person(&api, "grp_strict", vec![Permission::CreateGroups]);
    let changes: Vec<(&str, fn(&mut Group))> = vec![
        ("name_too_short_min_1", |g| g.name = String::new()),
        ("description_too_long_max_10000", |g| g.description = "x".repeat(10001)),
        ("invalid_visibility", |g| g.visibility = 0),
        ("invalid_permission_CREATE_GROUPS", |g| g.default_membership_permissions = vec![Permission::CreateGroups as i32]),
        ("invalid_default_membership_moderation", |g| g.default_membership_moderation = Moderation::Rejected as i32),
        ("invalid_default_post_moderation", |g| g.default_post_moderation = 0),
        ("invalid_default_event_moderation", |g| g.default_event_moderation = 0),
        ("blank_shortname", |g| g.name = "!!!".to_string()),
    ];
    for (error, change) in changes {
        let mut group = group_called("Strict");
        change(&mut group);
        assert_eq!(refusal(api.client.create_group(with_token(&token, group)).await).1, error);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn only_its_admins_change_or_delete_a_group() {
    let mut api = TestApi::new();
    let (_, token) = person(&api, "grp_owner", vec![Permission::CreateGroups]);
    let (_, stranger) = person(&api, "grp_stranger", vec![]);
    let made = api.client.create_group(with_token(&token, group_called("Gardeners"))).await.unwrap().into_inner();
    let taken = api.client.create_group(with_token(&token, group_called("Growers"))).await.unwrap().into_inner();

    let changed = Group { name: "The Gardeners".to_string(), description: "Spades out".to_string(), ..made.clone() };
    assert_eq!(refusal(api.client.update_group(with_token(&stranger, changed.clone())).await).1, "group_permission_ADMIN_required");
    let updated = api.client.update_group(with_token(&token, changed)).await.unwrap().into_inner();
    assert_eq!((updated.shortname.as_str(), updated.description.as_str()), ("TheGardeners", "Spades out"));
    let duplicate = Group { name: taken.name.clone(), ..made.clone() };
    assert_eq!(refusal(api.client.update_group(with_token(&token, duplicate)).await).1, "duplicate_group_name");
}

#[tokio::test(flavor = "multi_thread")]
async fn joining_an_open_group_and_leaving_it() {
    let mut api = TestApi::new();
    let (_, owner) = person(&api, "grp_host", vec![Permission::CreateGroups]);
    let (joiner, token) = person(&api, "grp_joiner", vec![]);
    let group = api.client.create_group(with_token(&owner, group_called("Open"))).await.unwrap().into_inner();

    let joined = api.client.create_membership(with_token(&token, membership(&joiner, &group))).await.unwrap().into_inner();
    assert_eq!((joined.user_moderation(), joined.group_moderation()), (Moderation::Approved, Moderation::Unmoderated));
    assert_eq!(joined.permissions, group.default_membership_permissions);
    assert_eq!(member_count(&mut api, &group).await, 2);
    assert_eq!(refusal(api.client.create_membership(with_token(&token, membership(&joiner, &group))).await).1, "membership_already_exists");

    let by_name = GetMembersRequest { group_id: group.id.clone(), username: Some("GRP_J".to_string()), ..Default::default() };
    assert_eq!(members(&mut api, &token, by_name).await, ["grp_joiner"]);

    api.client.delete_membership(with_token(&token, membership(&joiner, &group))).await.unwrap();
    assert_eq!(member_count(&mut api, &group).await, 1);
    let everyone = GetMembersRequest { group_id: group.id.clone(), ..Default::default() };
    assert_eq!(members(&mut api, &token, everyone).await, ["grp_host"]);
    assert!(api.client.delete_membership(with_token(&token, membership(&joiner, &group))).await.is_err(), "no longer a member");

    let nowhere = Membership { group_id: nobody_id(), ..membership(&joiner, &group) };
    assert_eq!(refusal(api.client.create_membership(with_token(&token, nowhere)).await), (Code::NotFound, "group_not_found".to_string()));
}

#[tokio::test(flavor = "multi_thread")]
async fn joining_a_moderated_group_waits_for_its_moderators() {
    let mut api = TestApi::new();
    let (_, owner) = person(&api, "grp_mod_host", vec![Permission::CreateGroups]);
    let (joiner, token) = person(&api, "grp_mod_joiner", vec![]);
    let (admin, admin_token) = person(&api, "grp_server_admin", vec![Permission::Admin]);
    let moderated = Group { default_membership_moderation: Moderation::Pending as i32, ..group_called("Moderated") };
    let group = api.client.create_group(with_token(&owner, moderated)).await.unwrap().into_inner();

    let asked = api.client.create_membership(with_token(&token, membership(&joiner, &group))).await.unwrap().into_inner();
    assert_eq!((asked.group_moderation(), asked.permissions.len()), (Moderation::Pending, 0));
    assert_eq!(member_count(&mut api, &group).await, 1, "not in yet");
    let pending = GetMembersRequest { group_id: group.id.clone(), group_moderation: Some(Moderation::Pending as i32), ..Default::default() };
    assert_eq!(refusal(api.client.get_members(with_token(&token, pending.clone())).await).1, "group_permission_MODERATE_USERS_required");
    assert_eq!(members(&mut api, &owner, pending.clone()).await, ["grp_mod_joiner"]);
    let pending_by_name = GetMembersRequest { username: Some("nobody_like".to_string()), ..pending };
    assert!(members(&mut api, &owner, pending_by_name).await.is_empty());

    let approved = Membership { group_moderation: Moderation::Approved as i32, permissions: vec![Permission::ViewPosts as i32], ..asked.clone() };
    assert_eq!(refusal(api.client.update_membership(with_token(&token, approved.clone())).await).1, "group_permission_MODERATE_USERS_required");
    let approved = api.client.update_membership(with_token(&admin_token, approved)).await.unwrap().into_inner();
    assert_eq!((approved.group_moderation(), approved.permissions.as_slice()), (Moderation::Approved, &[Permission::ViewPosts as i32][..]));
    assert_eq!(member_count(&mut api, &group).await, 2);
    assert_eq!(refusal(api.client.update_membership(with_token(&admin_token, membership(&admin, &group))).await).1, "membership_not_found");

    // Put out by an admin who isn't a member, which is counted too; and someone who was turned away can't wipe that.
    assert_eq!(refusal(api.client.delete_membership(with_token(&token, Membership { user_id: admin.id.to_proto_id(), ..approved.clone() })).await).1, "group_permission_ADMIN_required");
    let rejected = Membership { group_moderation: Moderation::Rejected as i32, ..approved.clone() };
    api.client.update_membership(with_token(&admin_token, rejected)).await.unwrap();
    assert_eq!(refusal(api.client.delete_membership(with_token(&token, approved.clone())).await).1, "cannot_delete_rejected_membership");
    api.client.update_membership(with_token(&admin_token, Membership { group_moderation: Moderation::Approved as i32, ..approved.clone() })).await.unwrap();
    api.client.delete_membership(with_token(&admin_token, approved)).await.unwrap();
    assert_eq!(member_count(&mut api, &group).await, 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn an_invitation_waits_for_the_invited() {
    let mut api = TestApi::new();
    let (_, owner) = person(&api, "grp_inviter", vec![Permission::CreateGroups]);
    let (member, member_token) = person(&api, "grp_plain_member", vec![]);
    let (guest, guest_token) = person(&api, "grp_guest", vec![]);
    let (friend, _) = person(&api, "grp_friend", vec![]);
    let moderated = Group { default_membership_moderation: Moderation::Pending as i32, ..group_called("Invitations") };
    let group = api.client.create_group(with_token(&owner, moderated)).await.unwrap().into_inner();
    let open = api.client.create_group(with_token(&owner, group_called("Open House"))).await.unwrap().into_inner();

    assert_eq!(refusal(api.client.create_membership(with_token(&member_token, membership(&guest, &group))).await).1, "membership_required_to_invite");
    // Invited by a moderator: only their own yes is missing. By a member: the group's too. An open group never asks.
    let invited = api.client.create_membership(with_token(&owner, membership(&guest, &group))).await.unwrap().into_inner();
    assert_eq!((invited.user_moderation(), invited.group_moderation()), (Moderation::Pending, Moderation::Approved));
    api.client.create_membership(with_token(&owner, membership(&member, &group))).await.unwrap();
    let suggested = api.client.create_membership(with_token(&member_token, membership(&friend, &group))).await.unwrap().into_inner();
    assert_eq!((suggested.group_moderation(), suggested.permissions.len()), (Moderation::Pending, 0));
    let opened = api.client.create_membership(with_token(&owner, membership(&friend, &open))).await.unwrap().into_inner();
    assert_eq!((opened.user_moderation(), opened.group_moderation()), (Moderation::Pending, Moderation::Approved));
    assert_eq!(member_count(&mut api, &group).await, 1, "nobody has said yes");
    assert_eq!(refusal(api.client.create_membership(with_token(&guest_token, membership(&guest, &group))).await).1, "membership_already_exists");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_post_shared_to_a_moderated_group_shows_once_approved() {
    let mut api = TestApi::new();
    let (_, owner) = person(&api, "grp_ed", vec![Permission::CreateGroups]);
    let (author, token) = person(&api, "grp_author", vec![]);
    let moderated = Group { default_post_moderation: Moderation::Pending as i32, default_membership_permissions: vec![Permission::ViewPosts as i32, Permission::CreatePosts as i32], ..group_called("Edited") };
    let group = api.client.create_group(with_token(&owner, moderated)).await.unwrap().into_inner();
    api.client.create_membership(with_token(&token, membership(&author, &group))).await.unwrap();
    let post = create_post(&mut api.conn(), Some(&author), PostOpts { visibility: Visibility::GlobalPublic, title: Some("Letter".to_string()), ..Default::default() });

    let shared = GroupPost { group_id: group.id.clone(), post_id: post.id.to_proto_id(), ..Default::default() };
    let shared = api.client.create_group_post(with_token(&token, shared)).await.unwrap().into_inner();
    assert_eq!(shared.group_moderation(), Moderation::Pending);

    let listing = |moderation: Moderation| GetPostsRequest {
        listing_type: if moderation == Moderation::Pending { PostListingType::GroupPostsPendingModeration } else { PostListingType::GroupPosts } as i32,
        group_id: Some(group.id.clone()),
        ..Default::default()
    };
    let seen = api.client.get_posts(with_token(&owner, listing(Moderation::Approved))).await.unwrap().into_inner();
    assert!(seen.posts.is_empty());
    let waiting = api.client.get_posts(with_token(&owner, listing(Moderation::Pending))).await.unwrap().into_inner();
    assert_eq!(waiting.posts.len(), 1);

    let approved = GroupPost { group_moderation: Moderation::Approved as i32, ..shared.clone() };
    assert!(api.client.update_group_post(with_token(&token, approved.clone())).await.is_err(), "not by its author");
    let approved = api.client.update_group_post(with_token(&owner, approved)).await.unwrap().into_inner();
    assert_eq!(approved.group_moderation(), Moderation::Approved);
    let seen = api.client.get_posts(with_token(&owner, listing(Moderation::Approved))).await.unwrap().into_inner();
    assert_eq!(seen.posts[0].title.as_deref(), Some("Letter"));

    let by_post = GetGroupPostsRequest { post_id: post.id.to_proto_id(), group_id: None };
    let of_post = api.client.get_group_posts(with_token(&owner, by_post)).await.unwrap().into_inner();
    assert_eq!(of_post.group_posts.len(), 1);
    let one = GetGroupPostsRequest { post_id: post.id.to_proto_id(), group_id: Some(group.id.clone()) };
    assert_eq!(api.client.get_group_posts(with_token(&owner, one)).await.unwrap().into_inner().group_posts[0].group_id, group.id);

    api.client.delete_group_post(with_token(&token, approved)).await.unwrap();
    let seen = api.client.get_posts(with_token(&owner, listing(Moderation::Approved))).await.unwrap().into_inner();
    assert!(seen.posts.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn only_a_post_the_sharer_may_read_goes_into_a_group() {
    let mut api = TestApi::new();
    let (author, sharer, token) = {
        let conn = &mut api.conn();
        let author = create_user(conn, "ag_secret_author");
        let sharer = create_user(conn, "ag_secret_sharer");
        let sharer = grant_permissions(conn, &sharer, vec![Permission::CreatePosts, Permission::CreateGroups, Permission::ViewPosts]);
        let token = access_token(conn, &sharer);
        (author, sharer, token)
    };
    let (group, secret, direct) = {
        let conn = &mut api.conn();
        let group = create_group(conn, "ag_secret_group", GroupOpts::default());
        create_membership(conn, &sharer, &group, Moderation::Approved, Moderation::Approved, vec![Permission::Admin, Permission::CreatePosts]);
        let secret = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Limited, ..Default::default() });
        let direct = create_post(conn, Some(&sharer), PostOpts { visibility: Visibility::Direct, ..Default::default() });
        (group, secret, direct)
    };
    let share = |post: &models::Post| GroupPost { group_id: group.id.to_proto_id(), post_id: post.id.to_proto_id(), ..Default::default() };

    // Else the members, the sharer first of all, could read from the group what the author shows only to followers.
    let refused = refusal(api.client.create_group_post(with_token(&token, share(&secret))).await);
    assert_eq!(refused, (Code::NotFound, "post_not_found".to_string()));
    let read = GetPostsRequest { post_id: Some(secret.id.to_proto_id()), ..Default::default() };
    let refused = refusal(api.client.get_posts(with_token(&token, read)).await);
    assert_eq!(refused, (Code::NotFound, "post_not_found".to_string()));

    let refused = refusal(api.client.create_group_post(with_token(&token, share(&direct))).await);
    assert_eq!(refused, (Code::InvalidArgument, "Direct posts may not be added to groups".to_string()));
}
