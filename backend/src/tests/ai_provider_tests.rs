//! AI providers: whose they are, who may use them, and images made with them (against stand-ins for the providers' own APIs).

use base64::{Engine, prelude::BASE64_STANDARD};
use diesel::*;
use serde_json::json;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::ai_provider::Provider;
use crate::protos::generate_media_request::Target;
use crate::protos::*;
use crate::rpcs::{
    ImageApis, create_ai_provider, delete_ai_provider, generate_media_at, get_ai_providers, grant_ai_provider, revoke_ai_provider,
    update_ai_provider,
};
use crate::schema::{ai_providers, posts};
use crate::tests::factories::*;
use crate::tests::server::{configure, refusal};

fn gemini(key: &str) -> Option<Provider> {
    Some(Provider::GeminiCredentials(GeminiCredentials { gemini_api_key: Some(key.to_string()) }))
}
fn openai(key: &str) -> Option<Provider> {
    Some(Provider::OpenaiCredentials(OpenAiCredentials { openai_api_key: Some(key.to_string()) }))
}
fn digitalocean(key: &str) -> Option<Provider> {
    Some(Provider::DigitaloceanCredentials(DigitalOceanCredentials { digitalocean_api_key: Some(key.to_string()) }))
}
fn anthropic(key: &str) -> Option<Provider> {
    Some(Provider::AnthropicCredentials(AnthropicCredentials { anthropic_api_key: Some(key.to_string()) }))
}

fn owner(conn: &mut PgPooledConnection, name: &str) -> models::User {
    let user = create_user(conn, name);
    grant_permissions(conn, &user, vec![Permission::CreateAiProviders])
}

fn provider(conn: &mut PgPooledConnection, owner: &models::User, credentials: Option<Provider>) -> AiProvider {
    create_ai_provider(AiProvider { name: "Images".to_string(), provider: credentials, ..Default::default() }, owner, conn).unwrap()
}

fn grant(conn: &mut PgPooledConnection, provider: &AiProvider, owner: &models::User, to: &models::User, tokens: u64, models: &[&str]) -> Result<AiProviderGrant, Status> {
    let request = GrantAiProviderRequest {
        user_id: to.id.to_proto_id(),
        ai_provider_id: provider.id.clone(),
        tokens,
        model_names: models.iter().map(|m| m.to_string()).collect(),
    };
    grant_ai_provider(request, owner, conn)
}

fn request(provider: &AiProvider, model: &str) -> GenerateMediaRequest {
    GenerateMediaRequest {
        model: Some(AiModel { model_name: model.to_string(), provider: Some(provider.clone()), ..Default::default() }),
        user_prompt: "A poster".to_string(),
        ..Default::default()
    }
}

fn generate(conn: &mut PgPooledConnection, url: &str, user: &models::User, request: GenerateMediaRequest) -> Result<Media, Status> {
    let apis = ImageApis { gemini: url.to_string(), openai: url.to_string(), digitalocean: url.to_string() };
    let bucket = test_bucket();
    bucket.block_on(generate_media_at(&apis, request, user, conn, bucket.bucket))
}

fn openai_answer(tokens: Option<i64>) -> serde_json::Value {
    json!({"data": [{"b64_json": BASE64_STANDARD.encode("an image")}], "usage": {"total_tokens": tokens}})
}

/// Somewhere nobody answers: for what must be refused before anyone is asked.
const NOWHERE: &str = "http://127.0.0.1:1";

#[test]
fn a_provider_needs_a_name_and_a_key_which_is_never_shown_again() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let plain = create_user(conn, "aip_plain");
        let user = owner(conn, "aip_owner");
        let asked = |name: &str, provider: Option<Provider>| AiProvider { name: name.to_string(), provider, ..Default::default() };
        assert_eq!(refusal(create_ai_provider(asked("x", gemini("k")), &plain, conn)).1, "permission_CREATE_AI_PROVIDERS_required");
        for (name, credentials, error) in [
            ("x", None, "provider_required"),
            ("x", gemini(" "), "gemini_api_key_required"),
            ("x", openai(""), "openai_api_key_required"),
            ("x", digitalocean(""), "digitalocean_api_key_required"),
            ("x", anthropic("key"), "ai_provider_not_yet_supported"),
            (" ", gemini("key"), "name_required"),
        ] {
            assert_eq!(refusal(create_ai_provider(asked(name, credentials), &user, conn)), (Code::InvalidArgument, error.to_string()));
        }
        for (made, shown, read) in [
            (gemini("g-key"), Some(Provider::GeminiCredentials(Default::default())), gemini_api_key_from_configuration as fn(&_) -> _),
            (openai("o-key"), Some(Provider::OpenaiCredentials(Default::default())), openai_api_key_from_configuration),
            (digitalocean("d-key"), Some(Provider::DigitaloceanCredentials(Default::default())), digitalocean_api_key_from_configuration),
        ] {
            let answer = create_ai_provider(asked(" Mine ", made), &user, conn)?;
            assert_eq!((answer.name.as_str(), &answer.provider), ("Mine", &shown), "no key");
            assert_eq!(answer.owner.unwrap().user_id, user.id.to_proto_id());
            let stored: serde_json::Value = ai_providers::table.find(answer.id.to_db_id_or_err("id")?).select(ai_providers::configuration).first(conn).unwrap();
            assert!(read(&stored).unwrap().ends_with("-key"));
        }
        Ok(())
    });
}

#[test]
fn changing_and_deleting_a_provider_is_for_its_owner_or_an_admin() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, other, admin) = (owner(conn, "aip_mine"), owner(conn, "aip_other"), create_user(conn, "aip_admin"));
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let mine = provider(conn, &user, gemini("first"));
        grant(conn, &mine, &user, &other, 5, &[])?;

        let renamed = AiProvider { name: "Renamed".to_string(), provider: None, ..mine.clone() };
        assert_eq!(refusal(update_ai_provider(renamed.clone(), &other, conn)).1, "permission_ADMIN_required");
        let answer = update_ai_provider(renamed, &admin, conn)?;
        assert_eq!((answer.name.as_str(), answer.grants.len()), ("Renamed", 1));
        assert_eq!(answer.owner.unwrap().user_id, user.id.to_proto_id(), "still the owner's");
        let key = |conn: &mut PgPooledConnection| {
            let stored: serde_json::Value = ai_providers::table.find(mine.id.to_db_id().unwrap()).select(ai_providers::configuration).first(conn).unwrap();
            (gemini_api_key_from_configuration(&stored), openai_api_key_from_configuration(&stored))
        };
        assert_eq!(key(conn), (Some("first".to_string()), None), "a rename keeps the key");

        for (credentials, error) in [
            (gemini(""), "gemini_api_key_required"),
            (openai(""), "openai_api_key_required"),
            (digitalocean(" "), "digitalocean_api_key_required"),
            (anthropic("key"), "ai_provider_not_yet_supported"),
        ] {
            assert_eq!(refusal(update_ai_provider(AiProvider { provider: credentials, ..mine.clone() }, &user, conn)).1, error);
        }
        let switched = update_ai_provider(AiProvider { name: String::new(), provider: openai("second"), ..mine.clone() }, &user, conn)?;
        assert_eq!(switched.name, "Renamed", "a blank name changes nothing");
        assert_eq!(key(conn), (None, Some("second".to_string())));

        let named = DeleteAiProviderRequest { provider: Some(mine.clone()) };
        assert_eq!(refusal(delete_ai_provider(named.clone(), &other, conn)).1, "permission_ADMIN_required");
        assert_eq!(refusal(delete_ai_provider(DeleteAiProviderRequest::default(), &user, conn)).1, "provider_required");
        delete_ai_provider(named.clone(), &user, conn)?;
        assert_eq!(refusal(delete_ai_provider(named, &user, conn)).0, Code::NotFound);
        assert!(get_ai_providers(User::default(), &other, conn)?.ai_models.is_empty(), "its grants are gone with it");
        Ok(())
    });
}

#[test]
fn a_grant_lends_some_models_without_telling_who_else_has_them() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, friend, other) = (owner(conn, "aip_lender"), create_user(conn, "aip_friend"), create_user(conn, "aip_third"));
        let admin = create_user(conn, "aip_lend_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let lent = provider(conn, &user, gemini("key"));

        assert_eq!(refusal(grant(conn, &lent, &admin, &friend, 1, &[])), (Code::PermissionDenied, "ai_provider_owner_required".to_string()), "not even an admin lends what isn't theirs");
        assert_eq!(refusal(grant(conn, &lent, &user, &user, 1, &[])).1, "cannot_grant_self");
        let given = grant(conn, &lent, &user, &friend, 40, &["gemini-3-pro-image", "gone-model"])?;
        assert_eq!((given.tokens_remaining, given.ai_model_grantee.unwrap().user_id), (40, friend.id.to_proto_id()));
        grant(conn, &lent, &user, &other, 7, &[])?;

        let of_friend = get_ai_providers(User::default(), &friend, conn)?;
        assert!(of_friend.providers.is_empty());
        let mut names: Vec<_> = of_friend.ai_models.iter().map(|m| (m.model_name.as_str(), m.capabilities.len())).collect();
        names.sort();
        assert_eq!(names, [("gemini-3-pro-image", 2), ("gone-model", 0)]);
        for model in &of_friend.ai_models {
            assert_eq!(model.grant.as_ref().unwrap().tokens_remaining, 40);
            assert!(model.provider.as_ref().unwrap().grants.is_empty(), "who else has a grant is the owner's to know");
        }
        let all = crate::logic::GEMINI_MODELS.len();
        assert_eq!(get_ai_providers(User::default(), &other, conn)?.ai_models.len(), all, "no list of models: all of them");

        let of_owner = get_ai_providers(User { id: user.id.to_proto_id(), ..Default::default() }, &admin, conn)?;
        assert_eq!((of_owner.providers[0].grants.len(), of_owner.ai_models.len()), (2, all));
        assert!(of_owner.ai_models.iter().all(|m| m.grant.is_none()));
        let theirs = User { id: user.id.to_proto_id(), ..Default::default() };
        assert_eq!(refusal(get_ai_providers(theirs, &friend, conn)).1, "permission_ADMIN_required");

        let back = RevokeAiProviderRequest { user_id: friend.id.to_proto_id(), ai_provider_id: lent.id.clone() };
        assert_eq!(refusal(revoke_ai_provider(back.clone(), &friend, conn)).1, "ai_provider_owner_required");
        revoke_ai_provider(back, &user, conn)?;
        assert!(get_ai_providers(User::default(), &friend, conn)?.ai_models.is_empty());
        Ok(())
    });
}

#[test]
fn an_image_is_made_for_its_askers_post() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|_, _| {
        ("HTTP/1.1 200 OK", json!({"steps": [{"content": [{"type": "text"}]}, {"content": [{"type": "image", "mime_type": "image/webp", "data": BASE64_STANDARD.encode("an image")}]}], "usage": {"total_tokens": 30}}))
    });
    conn.test_transaction::<_, Status, _>(|conn| {
        configure(conn, |c| {
            c.external_cdn_config = Some(serde_json::to_value(ExternalCdnConfig { frontend_host: "ai.test".to_string(), ..Default::default() }).unwrap())
        });
        let (user, friend) = (owner(conn, "aip_artist"), create_user(conn, "aip_commissioner"));
        let gemini = provider(conn, &user, gemini("the-key"));
        let old = create_media(conn, Some(&friend), "test/ai/old");
        let post = create_post(conn, Some(&friend), PostOpts { title: Some("Bake sale".to_string()), content: Some("Bring pies".to_string()), ..Default::default() });
        update(posts::table.find(post.id)).set(posts::media.eq(vec![Some(old.id)])).execute(conn).unwrap();

        let asked = GenerateMediaRequest { target: Some(Target::PostId(post.id.to_proto_id())), ..request(&gemini, "gemini-3-pro-image") };
        assert_eq!(refusal(generate(conn, NOWHERE, &friend, asked.clone())), (Code::PermissionDenied, "no_access_to_provider".to_string()));
        grant(conn, &gemini, &user, &friend, 100, &["gemini-3-pro-image"])?;
        assert_eq!(refusal(generate(conn, NOWHERE, &friend, request(&gemini, "gemini-3.1-flash-image"))).1, "model_not_granted");
        assert_eq!(refusal(generate(conn, NOWHERE, &user, asked.clone())).1, "not_your_post");

        let made = generate(conn, &url, &friend, asked)?;
        assert!(made.generated);
        assert_eq!(made.sizes[0].content_type, "image/webp");
        let media: Vec<Option<i64>> = posts::table.find(post.id).select(posts::media).first(conn).unwrap();
        assert_eq!(media, [Some(made.id.to_db_id_or_err("id")?), Some(old.id)], "before what was there");
        let sent = requests.lock().unwrap()[0].clone();
        for part in ["x-goog-api-key: the-key", "A poster", "Bake sale", "Bring pies", "https://ai.test/post/"] {
            assert!(sent.contains(part), "{part}: {sent}");
        }
        let left = get_ai_providers(User::default(), &friend, conn)?.ai_models[0].grant.clone().unwrap();
        assert_eq!((left.tokens_remaining, left.overage), (70, 0));
        Ok(())
    });
}

#[test]
fn an_event_lends_its_date_and_place_to_the_prompt() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|_, _| ("HTTP/1.1 200 OK", openai_answer(Some(5))));
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, other) = (owner(conn, "aip_host"), owner(conn, "aip_not_host"));
        let digitalocean = provider(conn, &user, digitalocean("do-key"));
        let (event, event_post) = create_event(conn, &user, EventOpts { title: Some("Summer Fest".to_string()), default_occasion: None, ..Default::default() });
        let place = Location { uniformly_formatted_address: "1 Main St, Durham, NC".to_string(), ..Default::default() };
        let (occasion, _) = create_occasion(conn, &event, Some(&user), OccasionOpts {
            title: Some("Day Two".to_string()),
            location: Some(serde_json::to_value(place).unwrap()),
            ..Default::default()
        });
        let of_event = |provider: &AiProvider, model: &str| GenerateMediaRequest { target: Some(Target::OccasionId(occasion.post_id.to_proto_id())), ..request(provider, model) };
        let made = generate(conn, &url, &user, of_event(&digitalocean, "openai-gpt-image-2"))?;
        let media: Vec<Option<i64>> = posts::table.find(event_post.id).select(posts::media).first(conn).unwrap();
        assert_eq!(media, [Some(made.id.to_db_id_or_err("id")?)]);
        let sent = requests.lock().unwrap()[0].clone();
        assert!(sent.starts_with("POST /v1/images/generations"), "{sent}");
        for part in ["Bearer do-key", "Summer Fest: Day Two", "1 Main St"] {
            assert!(sent.contains(part), "{part}: {sent}");
        }
        let others = provider(conn, &other, openai("key"));
        assert_eq!(refusal(generate(conn, NOWHERE, &other, of_event(&others, "gpt-image-1"))).1, "permission_MODERATE_POSTS_required");
        Ok(())
    });
}

#[test]
fn only_ones_own_pictures_are_edited() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|_, _| ("HTTP/1.1 200 OK", openai_answer(None)));
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, friend) = (owner(conn, "aip_editor"), create_user(conn, "aip_editee"));
        let openai = provider(conn, &user, openai("o-key"));
        let path = format!("test/ai/{}", uuid::Uuid::new_v4());
        test_bucket().block_on(test_bucket().bucket.put_object(&path, b"the reference")).unwrap();
        let picture = create_media(conn, Some(&friend), &path);
        let edit = |model: &str, provider: &AiProvider, media: String| GenerateMediaRequest { media_ids: vec![media], ..request(provider, model) };

        assert_eq!(refusal(generate(conn, NOWHERE, &user, edit("gpt-image-1", &openai, picture.id.to_proto_id()))).1, "not_your_media");
        assert_eq!(refusal(generate(conn, NOWHERE, &user, edit("gpt-image-1", &openai, nobody_id()))).1, "reference_media_not_found");
        let digitalocean = provider(conn, &user, digitalocean("key"));
        assert_eq!(refusal(generate(conn, NOWHERE, &user, edit("openai-gpt-image-1", &digitalocean, picture.id.to_proto_id()))).1, "model_does_not_support_image_editing");

        // Too dear for what is left, then just affordable: a model that doesn't say what it used costs one token.
        grant(conn, &openai, &user, &friend, 100, &[])?;
        let asked = edit("gpt-image-1", &openai, picture.id.to_proto_id());
        assert_eq!(refusal(generate(conn, NOWHERE, &friend, asked.clone())).1, "insufficient_tokens_for_request");
        grant(conn, &openai, &user, &friend, 300, &[])?;
        generate(conn, &url, &friend, asked)?;
        let sent = requests.lock().unwrap()[0].clone();
        assert!(sent.starts_with("POST /v1/images/edits") && sent.contains("the reference"), "{sent}");
        assert_eq!(get_ai_providers(User::default(), &friend, conn)?.ai_models[0].grant.as_ref().unwrap().tokens_remaining, 299);
        Ok(())
    });
}

#[test]
fn what_one_image_costs_beyond_the_grant_is_owed() {
    let mut conn = test_conn();
    let (url, _) = serve_capturing(|_, _| ("HTTP/1.1 200 OK", openai_answer(Some(50))));
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, friend) = (owner(conn, "aip_generous"), create_user(conn, "aip_spender"));
        let openai = provider(conn, &user, openai("key"));
        grant(conn, &openai, &user, &friend, 20, &[])?;
        generate(conn, &url, &friend, request(&openai, "gpt-image-1"))?;
        let left = get_ai_providers(User::default(), &friend, conn)?.ai_models[0].grant.clone().unwrap();
        assert_eq!((left.tokens_remaining, left.overage), (0, 30));
        assert_eq!(refusal(generate(conn, NOWHERE, &friend, request(&openai, "gpt-image-1"))).1, "no_tokens_remaining");
        assert_eq!(grant(conn, &openai, &user, &friend, 20, &[])?.overage, 0, "a new grant forgives it");
        Ok(())
    });
}

#[test]
fn a_request_that_makes_no_sense_asks_no_provider() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = owner(conn, "aip_confused");
        let openai = provider(conn, &user, openai("key"));
        let good = request(&openai, "gpt-image-1");
        let without_provider = Some(AiModel { provider: None, ..good.model.clone().unwrap() });
        for (asked, error) in [
            (GenerateMediaRequest { model: None, ..good.clone() }, "model_required"),
            (GenerateMediaRequest { model: without_provider, ..good.clone() }, "model_provider_required"),
            (request(&openai, " "), "model_name_required"),
            (GenerateMediaRequest { user_prompt: " ".to_string(), ..good.clone() }, "user_prompt_required"),
            (request(&openai, "gemini-3-pro-image"), "model_not_supported_by_provider"),
            (GenerateMediaRequest { target: Some(Target::PostId(nobody_id())), ..good.clone() }, "post_not_found"),
        ] {
            assert_eq!(refusal(generate(conn, NOWHERE, &user, asked)).1, error);
        }
        Ok(())
    });
}

#[test]
fn a_provider_that_fails_costs_nothing() {
    let mut conn = test_conn();
    let not_base64 = json!({"data": [{"b64_json": "%"}], "steps": [{"content": [{"type": "image", "data": "%"}]}]});
    for (status, answer, gemini_error, openai_error) in [
        ("HTTP/1.1 400 Bad Request", json!({"error": {"message": "no"}}), "gemini_request_failed", "openai_request_failed"),
        ("HTTP/1.1 200 OK", json!({}), "gemini_no_image_returned", "openai_no_image_returned"),
        ("HTTP/1.1 200 OK", json!({"steps": [{"content": [{"type": "image"}]}]}), "gemini_no_image_returned", "openai_no_image_returned"),
        ("HTTP/1.1 200 OK", not_base64, "gemini_invalid_image_data", "openai_invalid_image_data"),
    ] {
        let (url, _) = serve_capturing(move |_, _| (status, answer.clone()));
        conn.test_transaction::<_, Status, _>(|conn| {
            let (user, friend) = (owner(conn, "aip_unlucky"), create_user(conn, "aip_waiting"));
            let gemini = provider(conn, &user, gemini("key"));
            let openai = provider(conn, &user, openai("key"));
            grant(conn, &openai, &user, &friend, 20, &[])?;
            assert_eq!(refusal(generate(conn, &url, &user, request(&gemini, "gemini-3-pro-image"))).1, gemini_error);
            assert_eq!(refusal(generate(conn, &url, &friend, request(&openai, "gpt-image-1"))).1, openai_error);
            assert_eq!(get_ai_providers(User::default(), &friend, conn)?.ai_models[0].grant.as_ref().unwrap().tokens_remaining, 20);
            Ok(())
        });
    }
    // An edit that fails, too.
    let (url, _) = serve_capturing(|_, _| ("HTTP/1.1 500 Internal Server Error", json!({})));
    let image = crate::logic::OpenAiImageInput { content_type: "not a type".to_string(), bytes: vec![1] };
    assert_eq!(crate::logic::openai_generate_image(&url, "key", "gpt-image-1", "x", &[image]).err().unwrap().message(), "openai_request_failed");
}
