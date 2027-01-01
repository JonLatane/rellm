use lazy_static::lazy_static;

use crate::protos::ServerConfiguration;
use super::ServerSummaryInfo;
use super::federated_preview::{federated_summary, parse_federated_id};

use rocket::{
    Route, State,
    http::{Status, uri::Origin},
    routes,
};
use rocket_cache_response::CacheResponse;

use crate::{
    db_connection::{PgPool, PgPooledConnection},
    protos::{Event, GetPostsRequest, MediaReference, PostContext, Visibility},
    rpcs,
    web::RocketState,
};
use crate::{
    itertools::Itertools,
    protos::{GetEventsRequest, Post},
};
use crate::{
    logic::{market_product_headline, market_product_summary},
    marshaling::{MarshalableMarketProduct, ToDbId, ToProtoMarshalableMarketProduct},
    models,
};

use super::{PreviewContext, RellmResponder, RellmSummary, render_elm_index};

// The Elm SPA's pages: each of these serves `index.html` with a link-preview
// `RellmSummary` for its path. Adding a new page here wires up its link preview; if
// the app's own internal (client-side) router doesn't yet understand the
// path, that's a separate problem.
lazy_static! {
    pub static ref ELM_PREVIEW_PAGES: Vec<Route> = routes![
        posts,
        events,
        market,
        market_product,
        media_page,
        video_page,
        videos_page,
        audio_page,
        images_page,
        about,
        about_rellm,
        post,
        event,
        user,
        user_posts,
        user_friends,
        user_followers,
        user_following,
        user_id_posts,
        user_id_friends,
        user_id_followers,
        user_id_following,
        people,
        messages,
        sessions,
        follow_requests,
        server,
        group_home,
        group_posts,
        group_post,
        group_events,
        group_event,
        group_members,
        group_member,
        event_ai,
    ];
}

macro_rules! webui {
    // The `rank` arms come first: `rank = 3` would otherwise parse as a `$summary:expr` assignment.
    ($name:tt, $web_route:tt, rank = $rank:literal) => {
        #[rocket::get($web_route, rank = $rank)]
        pub async fn $name(
            state: &State<RocketState>,
            origin: &Origin<'_>,
            host: &rocket::http::uri::Host<'_>,
        ) -> CacheResponse<Result<RellmResponder, Status>> {
            serve_page(state, origin, host, |_, _, _| None).await
        }
    };
    ($name:tt, $web_route:tt) => {
        #[rocket::get($web_route)]
        pub async fn $name(
            state: &State<RocketState>,
            origin: &Origin<'_>,
            host: &rocket::http::uri::Host<'_>,
        ) -> CacheResponse<Result<RellmResponder, Status>> {
            serve_page(state, origin, host, |_, _, _| None).await
        }
    };
    ($name:tt, $web_route:tt, $summary:expr, rank = $rank:literal) => {
        #[rocket::get($web_route, rank = $rank)]
        pub async fn $name(
            state: &State<RocketState>,
            origin: &Origin<'_>,
            host: &rocket::http::uri::Host<'_>,
        ) -> CacheResponse<Result<RellmResponder, Status>> {
            serve_page(state, origin, host, $summary).await
        }
    };
    ($name:tt, $web_route:tt, $summary:expr) => {
        #[rocket::get($web_route)]
        pub async fn $name(
            state: &State<RocketState>,
            origin: &Origin<'_>,
            host: &rocket::http::uri::Host<'_>,
        ) -> CacheResponse<Result<RellmResponder, Status>> {
            serve_page(state, origin, host, $summary).await
        }
    };
}

/// Renders the Elm SPA's `index.html` for a request, with the link-preview `RellmSummary` that `summary` makes for it.
async fn serve_page(
    state: &State<RocketState>,
    origin: &Origin<'_>,
    host: &rocket::http::uri::Host<'_>,
    summary: impl FnOnce(PgPooledConnection, &ServerConfiguration, &str) -> Option<RellmSummary>,
) -> CacheResponse<Result<RellmResponder, Status>> {
    let connection = state.pool.get().unwrap();
    let mut connection = connection;
    let configuration = crate::web::subdomain_web::request_configuration(&mut connection, host);
    let context = PreviewContext::new(host, origin.path().as_str(), &configuration.display_name());
    let path = origin.path().as_str().to_string();
    let summary = summary(connection, &configuration, &path);
    render_elm_index(summary, &context).await
}

webui!(
    posts,
    "/posts",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Posts | {}", configuration.display_name())),
            description: Some(format!("Recent posts from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    events,
    "/events",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Events | {}", configuration.display_name())),
            description: Some(format!("Upcoming events from {} -- browse, search and RSVP", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    media_page,
    "/media",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Media | {}", configuration.display_name())),
            description: Some(format!("Videos and audio from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    video_page,
    "/video",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Videos | {}", configuration.display_name())),
            description: Some(format!("Videos from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    videos_page,
    "/videos",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Videos | {}", configuration.display_name())),
            description: Some(format!("Videos from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    audio_page,
    "/audio",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Audio | {}", configuration.display_name())),
            description: Some(format!("Audio from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    images_page,
    "/images",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Images | {}", configuration.display_name())),
            description: Some(format!("Images from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    market,
    "/market",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Market | {}", configuration.display_name())),
            description: Some(format!("Products and subscriptions from {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    market_product,
    "/market/product/<_>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let product_id = path_component(path, 3)?;
        let product = models::get_market_product(product_id.to_db_id().ok()?, &mut connection).ok()?;
        let product = MarshalableMarketProduct(product).to_proto();
        Some(RellmSummary {
            title: Some(format!(
                "{} | Market | {}",
                market_product_headline(&product),
                configuration.display_name()
            )),
            description: Some(market_product_summary(&product)),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    about,
    "/about",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("About Community | {}", configuration.display_name())),
            description: Some(format!("About {}, and the Rellm software it runs on", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    about_rellm,
    "/about_rellm",
    |_connection: PgPooledConnection, _configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some("About Rellm".to_string()),
            description: Some(
                "Information about the Rellm federated social network stack".to_string(),
            ),
            image: None, //configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
/// `/post/{id}` is written out by hand rather than with `webui!`: a Bluesky post's summary
/// (`/post/{did}~{rkey}@bluesky:`) comes from a network lookup, which the macro's synchronous summary closure can't do.
#[rocket::get("/post/<_..>")]
pub async fn post(
    state: &State<RocketState>,
    origin: &Origin<'_>,
    host: &rocket::http::uri::Host<'_>,
) -> CacheResponse<Result<RellmResponder, Status>> {
    // No connection is held across an `.await` here: see `RocketState::pool`.
    let configuration = crate::web::subdomain_web::request_configuration(&mut state.pool.get().unwrap(), host);
    let context = PreviewContext::new(host, origin.path().as_str(), &configuration.display_name());
    let path = origin.path().as_str().to_string();
    let summary = post_page_summary(&path, &configuration, &state.pool).await;
    render_elm_index(summary, &context).await
}

async fn post_page_summary(
    path: &str,
    configuration: &ServerConfiguration,
    pool: &PgPool,
) -> Option<RellmSummary> {
    if let Some(federated) = path_component(path, 2).and_then(|id| parse_federated_id(&id)) {
        return Some(
            federated_summary(&federated, &configuration.display_name(), configuration.logo_url())
                .await,
        );
    }
    let connection = &mut pool.get().unwrap();
    let post = match federated_path_component(path, 2) {
        Some(FederatedId::Local(post_id)) => get_post(post_id, connection),
        // A post on some other Rellm server: not one this server can look up.
        Some(FederatedId::Federated(_, _domain)) => None,
        None => return None,
    };

    post_summary(
        "Post".to_string(),
        post,
        configuration.display_name(),
        configuration.logo_url(),
        None,
        connection,
    )
}
webui!(
    event,
    "/event/<_>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let event = match federated_path_component(path, 2) {
            Some(FederatedId::Local(occasion_id)) => get_event(occasion_id, &mut connection),
            Some(FederatedId::Federated(_, _)) => None,
            None => return None,
        };
        let post = event.and_then(|e| e.post);

        post_summary(
            "Event".to_string(),
            post,
            configuration.display_name(),
            configuration.logo_url(),
            None,
            &mut connection,
        )
    }
);
webui!(user, "/user/<_>");
webui!(
    people,
    "/people",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("People | {}", configuration.display_name())),
            description: Some(format!("People on {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);

webui!(
    messages,
    "/messages",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Messages | {}", configuration.display_name())),
            description: Some(format!("Your direct messages and emails on {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);

webui!(
    sessions,
    "/sessions",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Sessions | {}", configuration.display_name())),
            description: Some(format!("Manage where you're signed in to {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);

webui!(
    user_posts,
    "/<_>/posts",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Posts | {}", username, configuration.display_name())),
            description: Some(format!("Posts by {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_friends,
    "/<_>/friends",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Friends | {}", username, configuration.display_name())),
            description: Some(format!("Friends of {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_followers,
    "/<_>/followers",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Followers | {}", username, configuration.display_name())),
            description: Some(format!("People following {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_following,
    "/<_>/following",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Following | {}", username, configuration.display_name())),
            description: Some(format!("People {} follows on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_id_posts,
    "/user/<_>/posts",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name_from_user_id(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Posts | {}", username, configuration.display_name())),
            description: Some(format!("Posts by {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_id_friends,
    "/user/<_>/friends",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name_from_user_id(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Friends | {}", username, configuration.display_name())),
            description: Some(format!("Friends of {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_id_followers,
    "/user/<_>/followers",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name_from_user_id(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Followers | {}", username, configuration.display_name())),
            description: Some(format!("People following {} on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    user_id_following,
    "/user/<_>/following",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let username = username_or_real_name_from_user_id(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Following | {}", username, configuration.display_name())),
            description: Some(format!("People {} follows on {}", username, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    },
    rank = 10
);

webui!(
    follow_requests,
    "/people/follow_requests",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("Follow Requests | {}", configuration.display_name())),
            description: Some(format!("Pending follow requests on {}", configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    group_home,
    "/g/<_>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: {}", group_name, configuration.display_name())),
            description: Some(format!("The {} group on {}", group_name, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    group_posts,
    "/g/<_>/posts",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{}: Posts | {}", group_name, configuration.display_name())),
            description: Some(format!("Posts in the {} group on {}", group_name, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    group_post,
    "/g/<_>/p/<_..>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        let post = match federated_path_component(path, 4) {
            Some(FederatedId::Local(post_id)) => get_post(post_id, &mut connection),
            Some(FederatedId::Federated(_, _)) => None,
            None => return None,
        };

        post_summary(
            "Post".to_string(),
            post,
            configuration.display_name(),
            configuration.logo_url(),
            Some(group_name),
            &mut connection,
        )
    }
);
webui!(
    group_events,
    "/g/<_>/events",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let shortname = path_component(path, 2).unwrap();
        let group_name = rpcs::get_groups(
            crate::protos::GetGroupsRequest {
                group_shortname: Some(shortname),
                ..Default::default()
            },
            &None,
            &mut connection,
        )
        .ok()
        .and_then(|r| r.groups.get(0).map(|g| g.name.clone()))
        .unwrap_or("Group".to_string());
        Some(RellmSummary {
            title: Some(format!("{}: Events | {}", group_name, configuration.display_name())),
            description: Some(format!("Events in the {} group on {}", group_name, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);

webui!(
    group_event,
    "/g/<_>/e/<_>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        let event = match federated_path_component(path, 4) {
            Some(FederatedId::Local(occasion_id)) => get_event(occasion_id, &mut connection),
            Some(FederatedId::Federated(_, _)) => None,
            None => return None,
        };
        let post = event.and_then(|e| e.post);
        post_summary(
            "Event".to_string(),
            post,
            configuration.display_name(),
            configuration.logo_url(),
            Some(group_name),
            &mut connection,
        )
    }
);
webui!(
    group_members,
    "/g/<_>/members",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("Members | {} | {}", group_name, configuration.display_name())),
            description: Some(format!("Members of the {} group on {}", group_name, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(
    group_member,
    "/g/<_>/m/<_>",
    |mut connection: PgPooledConnection, configuration: &ServerConfiguration, path: &str| {
        let group_name = group_name(path, &mut connection);

        Some(RellmSummary {
            title: Some(format!("{} | Member Details | {}", group_name, configuration.display_name())),
            description: Some(format!("Membership in the {} group on {}", group_name, configuration.short_name())),
            image: configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);
webui!(server, "/server/<_..>");

webui!(
    event_ai,
    "/event_ai",
    |_connection: PgPooledConnection, configuration: &ServerConfiguration, _path: &str| {
        Some(RellmSummary {
            title: Some(format!("AI Event Importer | {}", configuration.display_name())),
            description: Some(format!("AI-powered bulk import of events to {}", configuration.short_name())),
            image: None, //configuration.logo_url().or(Some("/favicon.png".to_string())),
        })
    }
);

fn username_or_real_name(path: &str, connection: &mut PgPooledConnection) -> String {
    match federated_path_component(path, 1) {
        Some(FederatedId::Local(username)) => rpcs::get_users(
            crate::protos::GetUsersRequest {
                username: Some(username.clone()),
                ..Default::default()
            },
            &None,
            connection,
        )
        .ok()
        .and_then(|r| r.users.into_iter().next())
        .map(|u| {
            if u.real_name.is_empty() {
                u.username
            } else {
                u.real_name
            }
        })
        .unwrap_or(username),
        Some(FederatedId::Federated(ref username, _)) => username.clone(),
        None => "User".to_string(),
    }
}

fn username_or_real_name_from_user_id(path: &str, connection: &mut PgPooledConnection) -> String {
    match federated_path_component(path, 2) {
        Some(FederatedId::Local(user_id)) => rpcs::get_users(
            crate::protos::GetUsersRequest {
                user_id: Some(user_id.clone()),
                ..Default::default()
            },
            &None,
            connection,
        )
        .ok()
        .and_then(|r| r.users.into_iter().next())
        .map(|u| {
            if u.real_name.is_empty() {
                u.username
            } else {
                u.real_name
            }
        })
        .unwrap_or(user_id),
        Some(FederatedId::Federated(ref user_id, _)) => user_id.clone(),
        None => "User".to_string(),
    }
}

fn group_name(path: &str, connection: &mut PgPooledConnection) -> String {
    match federated_path_component(path, 2) {
        Some(FederatedId::Local(shortname)) => rpcs::get_groups(
            crate::protos::GetGroupsRequest {
                group_shortname: Some(shortname.clone()),
                ..Default::default()
            },
            &None,
            connection,
        )
        .ok()
        .and_then(|r| r.groups.get(0).map(|g| g.name.clone()))
        .unwrap_or(shortname.clone()),
        Some(FederatedId::Federated(ref shortname, _)) => shortname.clone(),
        None => "Group".to_string(),
    }
}

pub(crate) fn post_summary(
    entity_type: String,
    post: Option<Post>,
    server_name: String,
    server_logo: Option<String>,
    group_name: Option<String>,
    connection: &mut PgPooledConnection,
) -> Option<RellmSummary> {
    let basic_logo = server_logo.or(Some("/favicon.png".to_string()));
    let server_and_group_name = match group_name {
        Some(group_name) => format!("{} | {}", group_name, server_name),
        None => server_name,
    };
    let (title, description, image) = match post {
        Some(post) if post.visibility() == Visibility::GlobalPublic => {
            let mut ancestor_post = post.clone();
            while let Some(parent_id) = ancestor_post.reply_to_post_id.clone() {
                match get_post(parent_id, connection) {
                    Some(parent) => ancestor_post = parent,
                    // A public reply to something the public can't see: as far up as can be shown.
                    None => break,
                }
            }
            if ancestor_post.context() == PostContext::Occasion {
                let event = get_event_from_post(&ancestor_post.id, connection);
                ancestor_post = match event {
                    Some(event) => match event.post {
                        Some(post) => post,
                        None => ancestor_post,
                    },
                    None => ancestor_post,
                };
                // if event.is_some() && event.unwrap().post.is_some() {
                //     ancestor_post = event.unwrap().post.unwrap();
                // }
            }
            let ancestor_entity_type = match ancestor_post.context() {
                PostContext::Occasion | PostContext::Event => "Event".to_string(),
                _ => entity_type,
            };

            let mut title = ancestor_post.title.map_or(
                format!(
                    "{} Details | {}",
                    ancestor_entity_type, server_and_group_name
                ),
                |title| {
                    format!(
                        "{} | {} Details | {}",
                        title.clone(),
                        ancestor_entity_type,
                        server_and_group_name
                    )
                },
            );
            if ancestor_post.id != post.id {
                title = format!("Comments | {}", title);
            }
            let is_image = |m: &&MediaReference| {
                m.sizes.iter().any(|s| s.content_type.starts_with("image"))
            };
            let image_ref: Option<&MediaReference> = post
                .media
                .iter()
                .find(is_image)
                .or(ancestor_post.media.iter().find(is_image));
            let image = image_ref.map_or(basic_logo, |mr| Some(format!("/media/{}", mr.id)));
            (title, post.content.clone(), image)
        }
        _ => (
            format!("{} Details | {}", entity_type, server_and_group_name),
            None,
            basic_logo,
        ),
    };

    Some(RellmSummary {
        title: Some(title),
        description,
        image,
    })
}

pub(crate) fn get_post(post_id: String, connection: &mut PgPooledConnection) -> Option<Post> {
    let post = rpcs::get_posts(
        GetPostsRequest {
            post_id: Some(post_id),
            ..Default::default()
        },
        &None,
        connection,
    )
    .ok()
    .and_then(|r| r.posts.into_iter().next());
    post
}

fn get_event(occasion_id: String, connection: &mut PgPooledConnection) -> Option<Event> {
    let event = rpcs::get_events(
        GetEventsRequest {
            post_id: Some(occasion_id),
            ..Default::default()
        },
        &None,
        connection,
    )
    .ok()
    .and_then(|r| r.events.into_iter().next());
    event
}

pub(crate) fn get_event_from_post(post_id: &str, connection: &mut PgPooledConnection) -> Option<Event> {
    let event = rpcs::get_events(
        GetEventsRequest {
            post_id: Some(post_id.to_string()),
            // occasion_id: Some(occasion_id),
            ..Default::default()
        },
        &None,
        connection,
    )
    .ok()
    .and_then(|r| r.events.into_iter().next());
    event
}

enum FederatedId {
    Local(String),
    Federated(String, String),
}

fn federated_path_component(path: &str, index: usize) -> Option<FederatedId> {
    let path_component = path_component(path, index);
    match path_component {
        Some(path_component) if path_component.split('@').count() == 1 => {
            Some(FederatedId::Local(path_component))
        }
        Some(path_component) => {
            let mut path_components = path_component.split('@');
            let username = path_components.next().unwrap().to_string();
            let domain = path_components.next().unwrap().to_string();
            Some(FederatedId::Federated(username, domain))
        }
        _ => None,
    }
}

fn path_component(path: &str, index: usize) -> Option<String> {
    let path_components = path.split('/').collect_vec();
    if path_components.len() <= index {
        return None;
    }
    Some(path_components[index].to_string())
}
