//! Specs for semantic search: the shared search documents (`*_search_document`, defined next to the
//! tsvector builders), the embedding tables' upkeep (`logic::embeddings::sync_embeddings`), the
//! `SearchSettings` toggle, and hybrid ranking in `GetPosts`.
//!
//! Everything outside `with_model` runs without the embedding model. The specs in `with_model`
//! download it (~120MB, once, into `RELLM_EMBEDDING_CACHE_DIR`) so they're `#[ignore]`d by default:
//! `cargo test --lib embeddings_tests -- --ignored`.

use diesel::sql_types::{BigInt, Nullable, Text};
use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::logic::embeddings::{self, EmbeddingKind, SyncContext, TextEmbedder};
use crate::protos::*;
use crate::tests::factories::*;

#[derive(QueryableByName)]
struct Doc {
    #[diesel(sql_type = Nullable<Text>)]
    doc: Option<String>,
}

fn document(conn: &mut PgPooledConnection, function: &str, id: i64) -> String {
    sql_query(format!("SELECT {}($1) AS doc", function))
        .bind::<BigInt, _>(id)
        .get_result::<Doc>(conn)
        .unwrap()
        .doc
        .unwrap_or_default()
}

fn title_post(conn: &mut PgPooledConnection, author: &crate::models::User, title: &str) -> crate::models::Post {
    create_post(
        conn,
        Some(author),
        PostOpts { title: Some(title.to_string()), ..Default::default() },
    )
}

#[test]
fn a_post_document_holds_the_same_fields_full_text_search_indexes() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let author = create_user_with_profile(conn, "pizzafan", "Pia Zanotti", "");
        let post = create_post(
            conn,
            Some(&author),
            PostOpts {
                title: Some("Best dough".to_string()),
                content: Some("Slow fermentation".to_string()),
                ..Default::default()
            },
        );
        let doc = document(conn, "post_search_document", post.id);
        for word in ["Best dough", "pizzafan", "Slow fermentation", "Pia Zanotti"] {
            assert!(doc.contains(word), "{:?} missing from {:?}", word, doc);
        }
        // Most important text first: title before content.
        assert!(doc.find("Best dough").unwrap() < doc.find("Slow fermentation").unwrap());
        // ...and every word of the document is a lexeme of posts.search_text (same source).
        let matches: i64 = posts::table
            .filter(posts::id.eq(post.id))
            .filter(diesel::dsl::sql::<diesel::sql_types::Bool>(
                "search_text @@ to_tsquery('simple', 'dough & fermentation & zanotti & pizzafan')",
            ))
            .count()
            .get_result(conn)?;
        assert_eq!(matches, 1);
        Ok(())
    });
}

#[test]
fn a_user_profile_document_is_username_name_and_bio() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let user = create_user_with_profile(conn, "gardener", "Greta Green", "I grow tomatoes");
        let doc = document(conn, "user_search_document", user.id);
        assert_eq!(doc, "gardener\nGreta Green\nI grow tomatoes");
        Ok(())
    });
}

#[test]
fn an_event_document_adds_occasion_places_and_dates_but_not_a_hidden_location() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let organizer = create_user(conn, "organizer");
        let location = serde_json::json!({"uniformly_formatted_address": "1 Infinite Loop, Cupertino"});
        let make = |conn: &mut PgPooledConnection, title: &str, info: serde_json::Value| {
            let (event, post) = create_event(
                conn,
                &organizer,
                EventOpts {
                    title: Some(title.to_string()),
                    info,
                    default_occasion: None,
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &event,
                Some(&organizer),
                OccasionOpts { location: Some(location.clone()), ..Default::default() },
            );
            post.id
        };
        let open = make(conn, "Open house", serde_json::json!({}));
        let hidden_place = make(conn, "Hidden-place supper", serde_json::json!({"hide_location_until_rsvp_approved": true}));

        let open_doc = document(conn, "event_search_document", open);
        assert!(open_doc.contains("Open house"));
        assert!(open_doc.contains("1 Infinite Loop, Cupertino"));
        assert!(open_doc.contains("20"), "has a date: {:?}", open_doc);

        let hidden_place_doc = document(conn, "event_search_document", hidden_place);
        assert!(hidden_place_doc.contains("Hidden-place supper"));
        assert!(!hidden_place_doc.contains("Infinite Loop"), "the hidden location appeared in the event document");
        Ok(())
    });
}

#[test]
fn an_event_document_leaves_out_occasions_the_event_s_viewers_could_not_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let organizer = create_user(conn, "occasion_privacy");
        let (event, post) = create_event(
            conn,
            &organizer,
            EventOpts { title: Some("Garden party".to_string()), default_occasion: None, ..Default::default() },
        );
        let occasion = |conn: &mut PgPooledConnection, title: &str, address: &str, visibility, moderation| {
            create_occasion(
                conn,
                &event,
                Some(&organizer),
                OccasionOpts {
                    title: Some(title.to_string()),
                    visibility,
                    moderation,
                    location: Some(serde_json::json!({"uniformly_formatted_address": address})),
                    ..Default::default()
                },
            );
        };
        occasion(conn, "Public toast", "10 Open Road", Visibility::ServerPublic, Moderation::Unmoderated);
        occasion(conn, "Secret meeting", "99 Hidden Lane", Visibility::Private, Moderation::Unmoderated);
        occasion(conn, "Awaiting review", "5 Pending Place", Visibility::ServerPublic, Moderation::Pending);
        occasion(conn, "Followers only", "7 Limited Lane", Visibility::Limited, Moderation::Unmoderated);

        let doc = document(conn, "event_search_document", post.id);
        assert!(doc.contains("Public toast") && doc.contains("10 Open Road"), "{:?}", doc);
        for leaked in ["Secret meeting", "99 Hidden Lane", "Awaiting review", "5 Pending Place", "Followers only", "7 Limited Lane"] {
            assert!(!doc.contains(leaked), "{:?} leaked into {:?}", leaked, doc);
        }

        // LIMITED event + LIMITED occasion: equally "open" but the audiences can differ (different
        // authors' followers), so the occasion's text stays out of the shared embedding.
        let (limited_event, limited_post) = create_event(
            conn,
            &organizer,
            EventOpts {
                title: Some("Followers brunch".to_string()),
                visibility: Visibility::Limited,
                default_occasion: None,
                ..Default::default()
            },
        );
        create_occasion(
            conn,
            &limited_event,
            Some(&organizer),
            OccasionOpts {
                title: Some("Brunch table".to_string()),
                visibility: Visibility::Limited,
                location: Some(serde_json::json!({"uniformly_formatted_address": "3 Brunch Boulevard"})),
                ..Default::default()
            },
        );
        let limited_doc = document(conn, "event_search_document", limited_post.id);
        assert!(limited_doc.contains("Followers brunch"));
        assert!(!limited_doc.contains("3 Brunch Boulevard"), "limited occasion leaked");
        Ok(())
    });
}

#[test]
fn a_document_with_nothing_to_embed_gets_one_null_embedding_row_and_is_not_retried() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        // No author, title or content: an empty document, so the model is never needed.
        let blank = create_post(conn, None, PostOpts { title: None, content: None, ..Default::default() });
        let mut ctx = SyncContext::unrestricted();
        let stats = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        assert_eq!(stats.empty, 1);
        assert!(ctx.embedder.is_none(), "the model must not load for empty documents");

        let stored: (Option<Vec<u8>>, i64) = post_embeddings::table
            .filter(post_embeddings::post_id.eq(blank.id))
            .select((post_embeddings::embedding, post_embeddings::document_hash))
            .first(conn)?;
        assert_eq!(stored.0, None);

        // Second pass: it's no longer "missing", and the sweep finds it unchanged.
        let again = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        assert_eq!((again.embedded, again.empty, again.unchanged), (0, 0, 1));
        Ok(())
    });
}

#[test]
fn an_expired_time_budget_ends_the_run_with_work_left_for_next_time() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "slowpoke");
        let post = title_post(conn, &author, "Waits for its turn");
        let mut ctx = SyncContext::unrestricted();
        ctx.deadline = std::time::Instant::now();
        let stats = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        assert!(stats.out_of_time);
        assert_eq!(stats.embedded, 0);
        assert!(ctx.embedder.is_none(), "an out-of-budget run must not load the model");
        let stored: i64 = post_embeddings::table
            .filter(post_embeddings::post_id.eq(post.id))
            .count()
            .get_result(conn)?;
        assert_eq!(stored, 0);
        Ok(())
    });
}

#[test]
fn semantic_search_is_on_by_default_and_the_setting_turns_it_off() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        assert!(embeddings::semantic_search_enabled(conn)); // nothing saved: default on
        // The default configuration reads as enabled, with the default model and the choices offered.
        let settings = crate::rpcs::get_server_configuration_proto(conn).unwrap().search_settings.unwrap();
        assert!(settings.semantic_search_enabled);
        // The model is the cluster's, never a setting: with no embedding service there is none to report.
        assert!(settings.model_chosen_by_cluster);
        assert!(settings.embedding_model.is_empty() || settings.available_models.len() == 1);

        update(server_configurations::table.filter(server_configurations::active.eq(true)))
            .set(server_configurations::search_settings.eq(
                serde_json::to_value(SearchSettings { semantic_search_enabled: false, ..Default::default() }).unwrap(),
            ))
            .execute(conn)?;
        assert!(!embeddings::semantic_search_enabled(conn));
        assert!(!crate::rpcs::get_server_configuration_proto(conn).unwrap().search_settings.unwrap().semantic_search_enabled);
        // Disabled: no semantic ranking is attempted at all.
        assert_eq!(embeddings::semantic_ranking(conn, EmbeddingKind::Post, "anything", &[1, 2]), None);
        Ok(())
    });
}

#[test]
fn the_stored_model_choice_is_ignored_and_the_cluster_decides() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        crate::rpcs::get_server_configuration_proto(conn).unwrap(); // creates the default row if there is none
        // An older version stored a choice; it no longer does anything.
        update(server_configurations::table.filter(server_configurations::active.eq(true)))
            .set(server_configurations::search_settings.eq(serde_json::json!({
                "semantic_search_enabled": true,
                "embedding_model": "all-minilm-l6-v2",
            })))
            .execute(conn)
            .unwrap();
        assert_ne!(embeddings::active_model(conn).id, "all-minilm-l6-v2");
        let settings = crate::rpcs::get_server_configuration_proto(conn).unwrap().search_settings.unwrap();
        assert_ne!(settings.embedding_model, "all-minilm-l6-v2");
        assert!(settings.model_chosen_by_cluster);
        Ok(())
    });
}

#[test]
fn configure_server_ignores_an_embedding_model_sent_by_the_client() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let mut config = crate::rpcs::get_server_configuration_proto(conn).unwrap();
        config.search_settings = Some(SearchSettings { embedding_model: "no-such-model".to_string(), ..Default::default() });
        assert!(crate::rpcs::validations::validate_configuration(&config).is_ok());
        Ok(())
    });
}

#[test]
fn saving_the_configuration_without_search_settings_keeps_what_was_saved() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = create_user(conn, "older_client_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);

        // The admin turns semantic search off and picks a model...
        let mut config = crate::rpcs::get_server_configuration_proto(conn)?;
        config.search_settings = Some(SearchSettings {
            semantic_search_enabled: false,
            embedding_model: "all-minilm-l6-v2".to_string(),
            ..Default::default()
        });
        crate::rpcs::configure_server(config, &admin, conn)?;
        assert!(!embeddings::semantic_search_enabled(conn));

        // ...then a client that predates `search_settings` saves something else, sending none.
        let mut older_client_request = crate::rpcs::get_server_configuration_proto(conn)?;
        older_client_request.search_settings = None;
        crate::rpcs::configure_server(older_client_request, &admin, conn)?;

        assert!(!embeddings::semantic_search_enabled(conn), "it must stay off");
        Ok(())
    });
}

#[test]
fn rows_embedded_by_another_model_are_redone_when_the_model_changes() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        // A blank document needs no model, so this runs without downloading one: what matters is
        // that a row from a *different* model counts as missing and is rewritten for the new one.
        let blank = create_post(conn, None, PostOpts { title: None, content: None, ..Default::default() });
        let mut ctx = SyncContext::unrestricted();
        ctx.spec = embeddings::model_spec("all-minilm-l6-v2").unwrap();
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        let model_of = |conn: &mut PgPooledConnection| -> String {
            post_embeddings::table
                .filter(post_embeddings::post_id.eq(blank.id))
                .select(post_embeddings::model)
                .first(conn)
                .unwrap()
        };
        assert_eq!(model_of(conn), "all-minilm-l6-v2");

        let mut switched = SyncContext::unrestricted();
        switched.spec = embeddings::model_spec("bge-small-en-v1.5").unwrap();
        let stats = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut switched)?;
        assert_eq!(stats.empty, 1, "the old model's row was redone");
        assert_eq!(model_of(conn), "bge-small-en-v1.5");
        Ok(())
    });
}

/// A deterministic stand-in for the model, so the sync and hybrid-search paths are tested in CI without
/// downloading anything. Each word maps to a "concept" (a tiny synonym table), concepts are hashed into
/// a bag-of-concepts vector as long as the default model's (so storage and the index see the real size), and that is normalized: texts about the same concepts are
/// close, texts about different ones are not -- enough to exercise everything around the model.
struct FakeEmbedder;

impl FakeEmbedder {
    /// `Some(concept)` for words the fake "understands" (synonyms share one), `None` for filler.
    fn concept(word: &str) -> Option<&'static str> {
        match word.to_lowercase().as_str() {
            "dog" | "dogs" | "puppy" | "puppies" | "canine" => Some("dog"),
            "bread" | "loaf" | "sourdough" | "dough" => Some("bread"),
            "tax" | "taxes" | "accountant" | "fiscal" => Some("tax"),
            _ => None,
        }
    }

    fn slot(word: &str, dims: usize) -> usize {
        word.bytes().fold(7usize, |h, b| h.wrapping_mul(31).wrapping_add(b as usize)) % dims
    }

    /// Concept words weigh a lot, filler (titles' other words, usernames, "Test content") barely --
    /// roughly how a real model attends to a document's topic.
    fn vector(text: &str) -> Vec<f32> {
        Self::vector_dims(text, embeddings::default_model().dimensions as usize)
    }

    fn vector_dims(text: &str, dims: usize) -> Vec<f32> {
        let mut v = vec![0f32; dims];
        for word in text.split(|c: char| !c.is_alphanumeric()).filter(|w| w.len() > 2) {
            match Self::concept(word) {
                Some(concept) => v[Self::slot(concept, dims)] += 3.0,
                None => v[Self::slot(&word.to_lowercase(), dims)] += 0.1,
            }
        }
        let norm = v.iter().map(|x| x * x).sum::<f32>().sqrt();
        if norm > 0.0 {
            v.iter_mut().for_each(|x| *x /= norm);
        }
        v
    }
}

impl TextEmbedder for FakeEmbedder {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        Ok(texts.iter().map(|t| Self::vector(t)).collect())
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        Ok(Self::vector(text))
    }
}

#[test]
fn sync_embeds_and_re_embeds_only_what_changed_through_the_embedder_seam() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "seam_sync");
        let post = title_post(conn, &author, "Adopting a puppy");
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));

        let first = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        assert!(first.embedded >= 1);
        let stored = |conn: &mut PgPooledConnection| -> (i64, i32) {
            post_embeddings::table
                .filter(post_embeddings::post_id.eq(post.id))
                .select((post_embeddings::document_hash, diesel::dsl::sql::<diesel::sql_types::Integer>("octet_length(embedding)")))
                .first(conn)
                .unwrap()
        };
        let (hash, bytes) = stored(conn);
        assert_eq!(bytes, embeddings::default_model().dimensions as i32 * 4);

        assert_eq!(embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?.embedded, 0, "unchanged");

        update(posts::table.filter(posts::id.eq(post.id))).set(posts::title.eq("Adopting a kitten")).execute(conn)?;
        assert_eq!(embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?.embedded, 1, "edited");
        assert_ne!(stored(conn).0, hash);
        Ok(())
    });
}

#[test]
fn hybrid_search_finds_posts_by_meaning_and_never_returns_one_the_viewer_cannot_see() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut conn = test_conn();
    // Search uses the process-wide query embedder; give it the fake for this test, and restore after.
    embeddings::install_server_embedder(Box::new(FakeEmbedder));
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "meaning_author");
        let viewer = create_user(conn, "meaning_viewer");
        let dog = title_post(conn, &author, "Adopting a puppy from the shelter");
        let tax = title_post(conn, &author, "Corporate tax deadlines for the accountant");
        // The closest match of all -- but private to its author, so the viewer must never see it.
        let private_dog = create_post(
            conn,
            Some(&author),
            PostOpts {
                title: Some("Canine puppy dog diary".to_string()),
                content: Some("Private notes".to_string()),
                visibility: Visibility::Private,
                ..Default::default()
            },
        );
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;

        let search = |conn: &mut PgPooledConnection, who: &crate::models::User| -> Vec<String> {
            crate::rpcs::get_posts(
                GetPostsRequest {
                    listing_type: PostListingType::TextSearch as i32,
                    search_text: Some("getting canine".to_string()),
                    ..Default::default()
                },
                &Some(who),
                conn,
            )
            .unwrap()
            .posts
            .iter()
            .map(|p| p.id.clone())
            .collect()
        };
        let id_of = |p: &crate::models::Post| crate::marshaling::ToProtoId::to_proto_id(&p.id).to_string();

        // "getting canine" shares no word with the puppy post: full-text alone finds nothing.
        let found = search(conn, &viewer);
        assert!(found.contains(&id_of(&dog)), "found by meaning: {:?}", found);
        assert!(!found.contains(&id_of(&tax)), "unrelated stays out: {:?}", found);
        assert!(!found.contains(&id_of(&private_dog)), "never a post the viewer can't see: {:?}", found);
        // Its own author does see their private post.
        assert!(search(conn, &author).contains(&id_of(&private_dog)));
        Ok(())
    });
    embeddings::unload_server_embedder();
}

/// An index that "knows" every vector: for each kind it answers with a fixed list of ids, *whatever* the viewer
/// may see -- standing in for the vector search service, which knows nothing about visibility. The RPCs must
/// therefore filter its answers themselves.
struct EverythingIndex(std::collections::HashMap<&'static str, Vec<i64>>);

impl embeddings::SemanticIndex for EverythingIndex {
    fn supports_global(&self) -> bool {
        true
    }
    fn search(&self, _conn: &mut PgPooledConnection, query: &embeddings::IndexQuery) -> Option<Vec<(i64, f32)>> {
        assert!(query.scope.is_none(), "global mode asks for 'anywhere', not a candidate scope");
        Some(self.0.get(query.kind.name())?.iter().map(|id| (*id, 0.95)).collect())
    }
}

/// Global-mode search installs process-wide state (the query embedder and the index); this takes the lock, installs
/// both, runs `body`, and puts everything back.
fn with_everything_index(kinds: Vec<(&'static str, Vec<i64>)>, body: impl FnOnce()) {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    embeddings::install_server_embedder(Box::new(FakeEmbedder));
    embeddings::install_semantic_index(Box::new(EverythingIndex(kinds.into_iter().collect())));
    body();
    embeddings::reset_semantic_index();
    embeddings::unload_server_embedder();
}

/// An index that says it can search "anywhere" but then can't answer -- what the vector search service looks like in
/// the moment between going down and its client noticing.
struct CannotAnswerIndex;

impl embeddings::SemanticIndex for CannotAnswerIndex {
    fn supports_global(&self) -> bool {
        true
    }
    fn search(&self, _conn: &mut PgPooledConnection, _query: &embeddings::IndexQuery) -> Option<Vec<(i64, f32)>> {
        None
    }
}

/// Like `with_everything_index` for any index; the fake model embeds queries.
fn with_index(index: Box<dyn embeddings::SemanticIndex>, body: impl FnOnce()) {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    embeddings::install_server_embedder(Box::new(FakeEmbedder));
    embeddings::install_semantic_index(index);
    body();
    embeddings::reset_semantic_index();
    embeddings::unload_server_embedder();
}

/// What the optional vector search service being unavailable must look like to a user: nothing -- the semantic search
/// still works, through the Postgres scan. One scenario per search type, each run against a few unavailable indexes.
fn unavailable_indexes() -> Vec<(&'static str, Box<dyn embeddings::SemanticIndex>)> {
    vec![
        ("claims to be up but cannot answer", Box::new(CannotAnswerIndex)),
        (
            "a real client pointed at nothing",
            Box::new(embeddings::RemoteIndex::new("http://127.0.0.1:9", None).expect("the client starts lazily")),
        ),
    ]
}

#[test]
fn without_the_vector_service_posts_are_still_found_by_meaning_through_the_postgres_scan() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "fallback_posts_author");
        let viewer = create_user(conn, "fallback_posts_viewer");
        let dog = title_post(conn, &author, "Adopting a puppy");
        let private_dog = create_post(
            conn,
            Some(&author),
            PostOpts { title: Some("Private puppy diary".to_string()), visibility: Visibility::Private, ..Default::default() },
        );
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        let id_of = |p: &crate::models::Post| crate::marshaling::ToProtoId::to_proto_id(&p.id).to_string();
        for (why, index) in unavailable_indexes() {
            with_index(index, || {
                let found: Vec<String> = crate::rpcs::get_posts(
                    GetPostsRequest {
                        listing_type: PostListingType::TextSearch as i32,
                        search_text: Some("getting canine".to_string()),
                        ..Default::default()
                    },
                    &Some(&viewer),
                    conn,
                )
                .unwrap()
                .posts
                .iter()
                .map(|p| p.id.clone())
                .collect();
                assert!(found.contains(&id_of(&dog)), "{}: found by meaning via the scan: {:?}", why, found);
                assert!(!found.contains(&id_of(&private_dog)), "{}: and still never a private post: {:?}", why, found);
            });
        }
        Ok(())
    });
}

#[test]
fn without_the_vector_service_users_events_and_media_fall_back_to_the_postgres_scan_too() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let viewer = create_user(conn, "fallback_all_viewer");
        let organizer = create_user(conn, "fallback_all_organizer");
        let profile = create_user_with_profile(conn, "fallback_trainer", "Fay Trainer", "trains puppies and rescue dogs");
        let (event, _event_post) = create_event(
            conn,
            &organizer,
            EventOpts { title: Some("Puppy meetup".to_string()), default_occasion: None, ..Default::default() },
        );
        let (_occasion, occasion_post) = create_occasion(conn, &event, Some(&organizer), OccasionOpts::default());
        let media = create_media_with_opts(conn, Some(&organizer), MediaOpts { name: Some("Puppy video"), ..Default::default() });
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));
        for kind in EmbeddingKind::ALL {
            embeddings::sync_embeddings(conn, kind, &mut ctx)?;
        }
        for (why, index) in unavailable_indexes() {
            with_index(index, || {
                let users: Vec<String> = crate::rpcs::get_users(
                    GetUsersRequest {
                        listing_type: UserListingType::UsersTextSearch as i32,
                        search_text: Some("canine".to_string()),
                        ..Default::default()
                    },
                    &Some(&viewer),
                    conn,
                )
                .unwrap()
                .users
                .iter()
                .map(|u| u.username.clone())
                .collect();
                assert!(users.contains(&profile.username), "{}: users: {:?}", why, users);

                let occasions: Vec<String> = crate::rpcs::get_events(
                    GetEventsRequest {
                        listing_type: EventListingType::EventTextSearch as i32,
                        search_text: Some("canine".to_string()),
                        ..Default::default()
                    },
                    &Some(&viewer),
                    conn,
                )
                .unwrap()
                .events
                .iter()
                .flat_map(|e| e.occasions.iter().map(|o| o.post.as_ref().map(|p| p.id.clone()).unwrap_or_default()))
                .collect();
                let occasion_id = crate::marshaling::ToProtoId::to_proto_id(&occasion_post.id).to_string();
                assert!(occasions.contains(&occasion_id), "{}: events: {:?}", why, occasions);

                let found: Vec<String> = crate::rpcs::get_media(
                    GetMediaRequest { search_text: Some("canine".to_string()), ..Default::default() },
                    &Some(&viewer),
                    conn,
                )
                .unwrap()
                .media
                .iter()
                .map(|m| m.id.clone())
                .collect();
                let media_id = crate::marshaling::ToProtoId::to_proto_id(&media.id).to_string();
                assert!(found.contains(&media_id), "{}: media: {:?}", why, found);
            });
        }
        Ok(())
    });
}

#[test]
fn a_remote_index_that_fails_stops_asking_so_the_fallback_is_immediate() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let remote = embeddings::RemoteIndex::new("http://127.0.0.1:9", None)?;
        assert!(embeddings::SemanticIndex::supports_global(&remote), "believed up until it fails");
        let vector = FakeEmbedder::vector("dog");
        let query = embeddings::IndexQuery {
            kind: EmbeddingKind::Post,
            spec: embeddings::default_model(),
            vector: &vector,
            scope: None,
            limit: 5,
        };
        assert_eq!(embeddings::SemanticIndex::search(&remote, conn, &query), None);
        // The breaker is open: callers now skip it and use the Postgres scan without waiting on a timeout.
        assert!(!embeddings::SemanticIndex::supports_global(&remote), "down: take the scan path directly");
        let started = std::time::Instant::now();
        assert_eq!(embeddings::SemanticIndex::search(&remote, conn, &query), None);
        assert!(started.elapsed() < std::time::Duration::from_millis(200), "no second wait: {:?}", started.elapsed());
        Ok(())
    });
}

#[test]
fn global_mode_posts_finds_semantic_only_matches_and_never_shows_what_the_viewer_cannot_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "global_posts_author");
        let viewer = create_user(conn, "global_posts_viewer");
        let dog = title_post(conn, &author, "Adopting a puppy");
        let private_dog = create_post(
            conn,
            Some(&author),
            PostOpts { title: Some("Private puppy diary".to_string()), visibility: Visibility::Private, ..Default::default() },
        );
        let id_of = |p: &crate::models::Post| crate::marshaling::ToProtoId::to_proto_id(&p.id).to_string();
        // The index returns both (it can't tell them apart); neither shares a word with the search.
        with_everything_index(vec![("post", vec![private_dog.id, dog.id])], || {
            let search = |conn: &mut PgPooledConnection, who: &crate::models::User| -> Vec<String> {
                crate::rpcs::get_posts(
                    GetPostsRequest {
                        listing_type: PostListingType::TextSearch as i32,
                        search_text: Some("zzzunmatchable".to_string()),
                        ..Default::default()
                    },
                    &Some(who),
                    conn,
                )
                .unwrap()
                .posts
                .iter()
                .map(|p| p.id.clone())
                .collect()
            };
            assert_eq!(search(conn, &viewer), vec![id_of(&dog)], "found by meaning; the private one filtered out");
            let as_author = search(conn, &author);
            assert!(as_author.contains(&id_of(&dog)) && as_author.contains(&id_of(&private_dog)), "{:?}", as_author);
        });
        Ok(())
    });
}

#[test]
fn global_mode_users_returns_only_profiles_the_viewer_may_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let viewer = create_user(conn, "global_users_viewer");
        let open = create_user_with_profile(conn, "open_profile", "Olive Open", "trains puppies");
        let hidden = create_user_with(conn, "hidden_profile", Visibility::Private, Moderation::Unmoderated);
        with_everything_index(vec![("user_profile", vec![hidden.id, open.id])], || {
            let response = crate::rpcs::get_users(
                GetUsersRequest {
                    listing_type: UserListingType::UsersTextSearch as i32,
                    search_text: Some("zzzunmatchable".to_string()),
                    ..Default::default()
                },
                &Some(&viewer),
                conn,
            )
            .unwrap();
            let names: Vec<String> = response.users.iter().map(|u| u.username.clone()).collect();
            assert_eq!(names, vec!["open_profile".to_string()]);
        });
        Ok(())
    });
}

#[test]
fn global_mode_events_returns_only_occasions_of_events_the_viewer_may_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let organizer = create_user(conn, "global_events_organizer");
        let viewer = create_user(conn, "global_events_viewer");
        let make = |conn: &mut PgPooledConnection, title: &str, visibility: Visibility| {
            let (event, _post) = create_event(
                conn,
                &organizer,
                EventOpts { title: Some(title.to_string()), visibility, default_occasion: None, ..Default::default() },
            );
            let (_occasion, occasion_post) =
                create_occasion(conn, &event, Some(&organizer), OccasionOpts { visibility, ..Default::default() });
            (event, occasion_post)
        };
        let (open_event, open_occasion_post) = make(conn, "Puppy meetup", Visibility::ServerPublic);
        let (private_event, _) = make(conn, "Private dog club", Visibility::Private);
        with_everything_index(vec![("event", vec![private_event.post_id, open_event.post_id])], || {
            let response = crate::rpcs::get_events(
                GetEventsRequest {
                    listing_type: EventListingType::EventTextSearch as i32,
                    search_text: Some("zzzunmatchable".to_string()),
                    ..Default::default()
                },
                &Some(&viewer),
                conn,
            )
            .unwrap();
            let found: Vec<String> = response
                .events
                .iter()
                .flat_map(|e| e.occasions.iter().map(|o| o.post.as_ref().map(|p| p.id.clone()).unwrap_or_default()))
                .collect();
            let open_id = crate::marshaling::ToProtoId::to_proto_id(&open_occasion_post.id).to_string();
            assert_eq!(found, vec![open_id], "only the visible event's occasion: {:?}", found);
        });
        Ok(())
    });
}

#[test]
fn global_mode_media_returns_only_media_the_viewer_may_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let owner = create_user(conn, "global_media_owner");
        let viewer = create_user(conn, "global_media_viewer");
        let open = create_media_with_opts(conn, Some(&owner), MediaOpts { name: Some("Puppy video"), ..Default::default() });
        let private = create_media_with_opts(
            conn,
            Some(&owner),
            MediaOpts { name: Some("Private diary"), visibility: Visibility::Private, ..Default::default() },
        );
        with_everything_index(vec![("media", vec![private.id, open.id])], || {
            let response = crate::rpcs::get_media(
                GetMediaRequest { search_text: Some("zzzunmatchable".to_string()), ..Default::default() },
                &Some(&viewer),
                conn,
            )
            .unwrap();
            let found: Vec<String> = response.media.iter().map(|m| m.id.clone()).collect();
            let open_id = crate::marshaling::ToProtoId::to_proto_id(&open.id).to_string();
            assert_eq!(found, vec![open_id], "{:?}", found);
        });
        Ok(())
    });
}

/// Starts the real model service (gRPC, auth and all) in-process on a free port, backed by the fake model, and
/// returns its URL. Runs on its own thread/runtime for the life of the test process.
fn start_model_service(secret: Option<&str>) -> String {
    start_model_service_with(Box::new(FakeEmbedder), secret)
}

/// `start_model_service`, backed by any model.
fn start_model_service_with(embedder: embeddings::BoxedEmbedder, secret: Option<&str>) -> String {
    start_model_service_with_models(embedder, None, secret)
}

/// `start_model_service_with`, optionally with a second model that answers the search queries.
fn start_model_service_with_models(embedder: embeddings::BoxedEmbedder, queries: Option<embeddings::BoxedEmbedder>, secret: Option<&str>) -> String {
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let secret = secret.map(str::to_string);
    std::thread::spawn(move || {
        let addr = format!("127.0.0.1:{}", port).parse().unwrap();
        let runtime = tokio::runtime::Builder::new_multi_thread().enable_all().build().unwrap();
        match queries {
            Some(queries) => runtime.block_on(embeddings::model_service::serve_with_query_model(addr, embedder, queries, secret)),
            None => runtime.block_on(embeddings::model_service::serve(addr, embedder, secret)),
        }
        .unwrap();
    });
    let url = format!("http://127.0.0.1:{}", port);
    // Wait for it to accept connections.
    for _ in 0..100 {
        if std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() {
            return url;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    panic!("the model service didn't start");
}

/// A model that takes `delay` per text and remembers every text it embedded, in order.
struct SlowFake {
    delay: std::time::Duration,
    seen: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
}

impl SlowFake {
    fn new(delay_ms: u64) -> (Self, std::sync::Arc<std::sync::Mutex<Vec<String>>>) {
        let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        (SlowFake { delay: std::time::Duration::from_millis(delay_ms), seen: seen.clone() }, seen)
    }
}

impl TextEmbedder for SlowFake {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        let mut vectors = Vec::new();
        for text in texts {
            std::thread::sleep(self.delay);
            self.seen.lock().unwrap().push(text.clone());
            vectors.push(FakeEmbedder::vector(text));
        }
        Ok(vectors)
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        Ok(self.embed_documents(&[text.to_string()])?.remove(0))
    }
}

/// One raw `Embed` call (documents) with a client-side deadline, the way a job's call is made: how many vectors came back,
/// or the error (a deadline passing is `Err`, and drops the call on the service).
fn embed_call(url: &str, texts: Vec<String>, timeout: std::time::Duration) -> Result<usize, tonic::Status> {
    embed_call_as(url, texts, timeout, crate::internal_protos::embed_request::Purpose::Document)
}

/// `embed_call` for either purpose (a search query is `Purpose::Query`).
fn embed_call_as(
    url: &str,
    texts: Vec<String>,
    timeout: std::time::Duration,
    purpose: crate::internal_protos::embed_request::Purpose,
) -> Result<usize, tonic::Status> {
    use crate::internal_protos::{embedding_service_client::EmbeddingServiceClient, EmbedRequest};
    tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
        let channel = tonic::transport::Channel::from_shared(url.to_string()).unwrap().connect().await.unwrap();
        let mut request = tonic::Request::new(EmbedRequest { purpose: purpose as i32, texts, model_id: String::new() });
        request.set_timeout(timeout);
        EmbeddingServiceClient::new(channel).embed(request).await.map(|r| r.into_inner().vectors.len())
    })
}

fn labelled(prefix: &str, n: usize) -> Vec<String> {
    (0..n).map(|i| format!("{prefix}{i}")).collect()
}

#[test]
fn the_service_still_accepts_calls_as_long_as_before_short_calls() {
    // A job pod from before `TEXTS_PER_CALL` sends 64 texts at a time; the service must keep serving those during a rolling
    // deploy (the service is usually updated first).
    let url = start_model_service(None);
    assert_eq!(
        embed_call(&url, labelled("old", embeddings::MAX_TEXTS_PER_REQUEST), std::time::Duration::from_secs(30)).unwrap(),
        embeddings::MAX_TEXTS_PER_REQUEST
    );
}

/// A gRPC service that only records how many texts each `Embed` call carried, and answers with the fake model's vectors.
struct RecordingService(std::sync::Arc<std::sync::Mutex<Vec<usize>>>);

#[tonic::async_trait]
impl crate::internal_protos::embedding_service_server::EmbeddingService for RecordingService {
    async fn describe(
        &self,
        _request: tonic::Request<crate::internal_protos::DescribeRequest>,
    ) -> Result<tonic::Response<crate::internal_protos::ModelDescription>, tonic::Status> {
        let spec = embeddings::default_model();
        Ok(tonic::Response::new(crate::internal_protos::ModelDescription { model_id: spec.id.to_string(), dimensions: spec.dimensions }))
    }
    async fn embed(
        &self,
        request: tonic::Request<crate::internal_protos::EmbedRequest>,
    ) -> Result<tonic::Response<crate::internal_protos::EmbedResponse>, tonic::Status> {
        let texts = request.into_inner().texts;
        self.0.lock().unwrap().push(texts.len());
        Ok(tonic::Response::new(crate::internal_protos::EmbedResponse {
            vectors: texts.iter().map(|t| crate::internal_protos::Vector { values: FakeEmbedder::vector(t) }).collect(),
            model_id: embeddings::default_model().id.to_string(),
        }))
    }
}

#[test]
fn the_client_splits_documents_into_short_calls_and_keeps_their_order() {
    use embeddings::model_service::TEXTS_PER_CALL;
    assert!(TEXTS_PER_CALL <= 16, "a call holds up every other namespace for as long as it takes: keep it short");
    assert!(TEXTS_PER_CALL <= embeddings::MAX_TEXTS_PER_REQUEST, "what a client sends must be acceptable to the service");

    let sizes = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let service = RecordingService(sizes.clone());
    std::thread::spawn(move || {
        tokio::runtime::Builder::new_multi_thread().enable_all().build().unwrap().block_on(async move {
            tonic::transport::Server::builder()
                .add_service(crate::internal_protos::embedding_service_server::EmbeddingServiceServer::new(service))
                .serve(format!("127.0.0.1:{}", port).parse().unwrap())
                .await
                .unwrap();
        });
    });
    for _ in 0..100 {
        if std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }

    let mut remote = embeddings::RemoteEmbedder::connect(&format!("http://127.0.0.1:{}", port), None).expect("connects");
    let texts = labelled("doc ", TEXTS_PER_CALL * 2 + 3);
    let vectors = remote.embed_documents(&texts).unwrap();
    assert_eq!(*sizes.lock().unwrap(), vec![TEXTS_PER_CALL, TEXTS_PER_CALL, 3], "documents go out in short calls");
    assert_eq!(vectors, FakeEmbedder.embed_documents(&texts).unwrap(), "and the vectors come back in the texts' order");

    sizes.lock().unwrap().clear();
    remote.embed_query("a query").unwrap();
    assert_eq!(*sizes.lock().unwrap(), vec![1], "a query is one call of one text");
}

#[test]
fn a_call_the_client_gave_up_on_stops_being_worked_on() {
    let (fake, seen) = SlowFake::new(100);
    let url = start_model_service_with(Box::new(fake), None);
    // 30 texts would take 3s; the client gives up after 300ms.
    assert!(embed_call(&url, labelled("t", 30), std::time::Duration::from_millis(300)).is_err());
    std::thread::sleep(std::time::Duration::from_millis(1000));
    let after_a_second = seen.lock().unwrap().len();
    std::thread::sleep(std::time::Duration::from_millis(1000));
    let after_two = seen.lock().unwrap().len();
    assert_eq!(after_a_second, after_two, "the abandoned call kept the model busy (embedded {after_a_second}, then {after_two})");
    assert!(after_two < 30, "the whole abandoned call was embedded anyway");
}

#[test]
fn a_call_abandoned_while_it_waits_never_runs() {
    let (fake, seen) = SlowFake::new(100);
    let url = start_model_service_with(Box::new(fake), None);
    let first_url = url.clone();
    let first = std::thread::spawn(move || embed_call(&first_url, labelled("a", 10), std::time::Duration::from_secs(20)));
    std::thread::sleep(std::time::Duration::from_millis(250));
    // Queued behind the first call (1s of work), and gives up after 200ms.
    assert!(embed_call(&url, labelled("b", 10), std::time::Duration::from_millis(200)).is_err());
    assert_eq!(first.join().unwrap().unwrap(), 10);
    std::thread::sleep(std::time::Duration::from_millis(500));
    assert_eq!(*seen.lock().unwrap(), labelled("a", 10), "the abandoned call's texts must never reach the model");
}

#[test]
fn a_search_query_does_not_wait_behind_queued_document_work() {
    use crate::internal_protos::embed_request::Purpose;
    let (fake, seen) = SlowFake::new(100);
    let url = start_model_service_with(Box::new(fake), None);
    // A backfill call: ten documents, a second of model time.
    let documents_url = url.clone();
    let documents = std::thread::spawn(move || embed_call(&documents_url, labelled("d", 10), std::time::Duration::from_secs(20)));
    std::thread::sleep(std::time::Duration::from_millis(250));

    let asked = std::time::Instant::now();
    assert_eq!(embed_call_as(&url, vec!["q".to_string()], std::time::Duration::from_secs(20), Purpose::Query).unwrap(), 1);
    let waited = asked.elapsed();
    assert_eq!(documents.join().unwrap().unwrap(), 10, "the documents are still all embedded");

    let order = seen.lock().unwrap().clone();
    assert_eq!(order.len(), 11);
    let position = order.iter().position(|t| t == "q").unwrap();
    assert!(position <= 4, "the query ran after {position} documents instead of ahead of them: {order:?}");
    assert!(waited < std::time::Duration::from_millis(600), "a query waited {waited:?} behind document work");
}

/// A model whose documents stay "running" until released: it says when one starts, and holds it until told to finish (or
/// 20s pass, so a broken test fails instead of hanging). Queries are instant.
struct GatedFake {
    started: std::sync::mpsc::Sender<()>,
    release: std::sync::mpsc::Receiver<()>,
    seen: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
}

impl TextEmbedder for GatedFake {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        let mut vectors = Vec::new();
        for text in texts {
            let _ = self.started.send(());
            let _ = self.release.recv_timeout(std::time::Duration::from_secs(20));
            self.seen.lock().unwrap().push(text.clone());
            vectors.push(FakeEmbedder::vector(text));
        }
        Ok(vectors)
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        self.seen.lock().unwrap().push(text.to_string());
        Ok(FakeEmbedder::vector(text))
    }
}

#[test]
fn a_query_does_not_wait_for_a_document_the_model_is_running_when_it_has_a_model_of_its_own() {
    // A query that arrives mid-document used to wait out the document (the one wait priority can't remove); with a model of
    // its own it doesn't. Deterministic: the document is held mid-run until the query has been answered, so a query that
    // waited for it would time out instead of passing.
    let (started, started_signal) = std::sync::mpsc::channel();
    let (release_document, release) = std::sync::mpsc::channel();
    let documents_seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let documents_model = GatedFake { started, release, seen: documents_seen.clone() };
    let (quick, queries_seen) = SlowFake::new(0);
    let url = start_model_service_with_models(Box::new(documents_model), Some(Box::new(quick)), None);
    let documents_url = url.clone();
    let documents = std::thread::spawn(move || embed_call(&documents_url, labelled("d", 1), std::time::Duration::from_secs(30)));
    started_signal.recv_timeout(std::time::Duration::from_secs(10)).expect("the document never started running");

    // The document is now mid-run on the documents' model, and stays there.
    let query = ask_query(&url, "q");
    release_document.send(()).unwrap();
    assert_eq!(query.expect("the query should be answered while the document is still running"), 1);
    assert_eq!(documents.join().unwrap().unwrap(), 1);
    assert_eq!(*queries_seen.lock().unwrap(), vec!["q".to_string()], "only the query ran on the queries' model");
    assert_eq!(*documents_seen.lock().unwrap(), vec!["d0".to_string()], "only documents ran on the documents' model");
}

fn ask_query(url: &str, text: &str) -> Result<usize, tonic::Status> {
    embed_call_as(url, vec![text.to_string()], std::time::Duration::from_secs(20), crate::internal_protos::embed_request::Purpose::Query)
}

#[test]
fn a_repeated_search_query_is_answered_without_running_the_model_again() {
    let (fake, seen) = SlowFake::new(150);
    let url = start_model_service_with(Box::new(fake), None);
    let first = std::time::Instant::now();
    ask_query(&url, "xyz").unwrap();
    let first_took = first.elapsed();
    let second = std::time::Instant::now();
    ask_query(&url, "xyz").unwrap();
    let second_took = second.elapsed();
    assert_eq!(*seen.lock().unwrap(), vec!["xyz".to_string()], "the model ran again for a query it had already embedded");
    assert!(second_took < first_took / 2, "the repeat took {second_took:?}, the first {first_took:?}");
    ask_query(&url, "something else").unwrap();
    assert_eq!(seen.lock().unwrap().len(), 2, "a different query still runs the model");
}

#[test]
fn identical_queries_arriving_together_share_one_run_of_the_model() {
    let (fake, seen) = SlowFake::new(400);
    let url = start_model_service_with(Box::new(fake), None);
    // Five servers answering the same search at once.
    let calls: Vec<_> = (0..5)
        .map(|_| {
            let url = url.clone();
            let call = std::thread::spawn(move || ask_query(&url, "xyz"));
            std::thread::sleep(std::time::Duration::from_millis(30));
            call
        })
        .collect();
    for call in calls {
        assert_eq!(call.join().unwrap().unwrap(), 1, "every caller gets its vector");
    }
    // One snapshot: `assert_eq!` keeps its arguments' temporaries alive while it builds the failure message, so locking `seen`
    // again there would deadlock instead of reporting the failure.
    let runs = seen.lock().unwrap().clone();
    assert_eq!(runs.len(), 1, "five identical queries should cost one run of the model: {runs:?}");
}

#[test]
fn documents_and_long_queries_are_not_cached() {
    let (fake, seen) = SlowFake::new(10);
    let url = start_model_service_with(Box::new(fake), None);
    for _ in 0..2 {
        embed_call(&url, vec!["same document".to_string()], std::time::Duration::from_secs(20)).unwrap();
    }
    assert_eq!(seen.lock().unwrap().len(), 2, "documents are unique and would only fill the cache");
    seen.lock().unwrap().clear();
    let long = "q".repeat(600);
    ask_query(&url, &long).unwrap();
    ask_query(&url, &long).unwrap();
    assert_eq!(seen.lock().unwrap().len(), 2, "a text that long isn't a search: it isn't kept");
}

#[test]
fn a_query_abandoned_before_it_runs_is_skipped() {
    use crate::internal_protos::embed_request::Purpose;
    let (fake, seen) = SlowFake::new(150);
    let url = start_model_service_with(Box::new(fake), None);
    let documents_url = url.clone();
    let documents = std::thread::spawn(move || embed_call(&documents_url, labelled("d", 3), std::time::Duration::from_secs(20)));
    std::thread::sleep(std::time::Duration::from_millis(50));
    // Waits for the text under way (~100ms more) and gives up after 30ms.
    assert!(embed_call_as(&url, vec!["gone".to_string()], std::time::Duration::from_millis(30), Purpose::Query).is_err());
    documents.join().unwrap().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(300));
    assert!(!seen.lock().unwrap().contains(&"gone".to_string()), "a query nobody was waiting for any more still ran: {:?}", seen.lock().unwrap());
}

#[test]
fn the_model_service_embeds_for_a_remote_client_and_reports_its_model() {
    let url = start_model_service(Some("s3cret"));
    let mut remote = embeddings::RemoteEmbedder::connect(&url, Some("s3cret".to_string())).expect("connects");
    assert_eq!(remote.spec().id, embeddings::default_model().id, "the client learns the service's model");

    // Same vectors as the model run locally -- the client is a drop-in TextEmbedder.
    let docs = vec!["Adopting a puppy".to_string(), "Corporate tax deadlines".to_string()];
    assert_eq!(remote.embed_documents(&docs).unwrap(), FakeEmbedder.embed_documents(&docs).unwrap());
    assert_eq!(remote.embed_query("canine").unwrap(), FakeEmbedder.embed_query("canine").unwrap());
    // More texts than one request allows are split across calls transparently.
    let many: Vec<String> = (0..150).map(|i| format!("dog {}", i)).collect();
    assert_eq!(remote.embed_documents(&many).unwrap().len(), 150);
}

/// A fake model whose identity can be changed while it is being served: stands in for the cluster's model service being
/// restarted with a different model. Vectors are as long as the *current* model's.
#[derive(Clone)]
struct SwitchableFake(std::sync::Arc<std::sync::Mutex<&'static embeddings::ModelSpec>>);

impl SwitchableFake {
    fn new(spec: &'static embeddings::ModelSpec) -> Self {
        SwitchableFake(std::sync::Arc::new(std::sync::Mutex::new(spec)))
    }
    fn switch_to(&self, spec: &'static embeddings::ModelSpec) {
        *self.0.lock().unwrap() = spec;
    }
}

impl TextEmbedder for SwitchableFake {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        *self.0.lock().unwrap()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        let dims = self.spec().dimensions as usize;
        Ok(texts.iter().map(|t| FakeEmbedder::vector_dims(t, dims)).collect())
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        Ok(FakeEmbedder::vector_dims(text, self.spec().dimensions as usize))
    }
}

fn start_switchable_model_service(fake: SwitchableFake) -> String {
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    std::thread::spawn(move || {
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(embeddings::model_service::serve(
                format!("127.0.0.1:{}", port).parse().unwrap(),
                Box::new(fake),
                None,
            ))
            .unwrap();
    });
    for _ in 0..100 {
        if std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() {
            return format!("http://127.0.0.1:{}", port);
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    panic!("the model service didn't start");
}

fn gemma() -> &'static embeddings::ModelSpec {
    embeddings::model_spec("embeddinggemma-300m-int8").unwrap()
}

#[test]
fn the_cluster_model_is_followed_when_the_service_switches_models() {
    let e5 = embeddings::default_model();
    let service = SwitchableFake::new(e5);
    let url = start_switchable_model_service(service.clone());
    // A tracker of its own (the process-wide one reads the environment), re-checking as often as it is asked.
    let tracker: &'static embeddings::ClusterModelTracker = Box::leak(Box::new(
        embeddings::ClusterModelTracker::new(std::time::Duration::from_secs(3600)).with_min_gap(std::time::Duration::ZERO),
    ));
    assert!(tracker.known().is_none());
    assert_eq!(tracker.refresh_blocking(&url, None).map(|m| m.id), Some(e5.id));

    // The operator restarts the service with another model. Until it is asked again the last known model stays in force
    // (so nothing flips to "unknown" and reloads), then the new one is adopted.
    service.switch_to(gemma());
    assert_eq!(tracker.known().map(|m| m.id), Some(e5.id));
    assert_eq!(tracker.refresh_blocking(&url, None).map(|m| m.id), Some(gemma().id));

    // A service that can't be reached doesn't make it forget.
    assert_eq!(tracker.refresh_blocking("http://127.0.0.1:9", None).map(|m| m.id), Some(gemma().id));
    assert_eq!(tracker.known().map(|m| m.id), Some(gemma().id));
}

/// A fake that counts how many times it is asked to embed anything.
struct CountingFake(std::sync::Arc<std::sync::atomic::AtomicUsize>);

impl TextEmbedder for CountingFake {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        self.0.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        Ok(texts.iter().map(|t| FakeEmbedder::vector(t)).collect())
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        self.0.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        Ok(FakeEmbedder::vector(text))
    }
}

#[test]
fn a_blank_search_never_asks_the_embedder() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    embeddings::install_server_embedder(Box::new(CountingFake(asked.clone())));
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "blank_search");
        let post = title_post(conn, &author, "Adopting a puppy");
        for blank in ["", "   ", "\n\t"] {
            assert!(embeddings::semantic_ranking(conn, EmbeddingKind::Post, blank, &[post.id]).is_none(), "{:?}", blank);
            assert!(embeddings::semantic_ranking_global(conn, EmbeddingKind::Post, blank).is_none(), "{:?}", blank);
        }
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 0, "a blank query must not be embedded");
        // (The same goes for the RPCs: a blank `search_text` is refused as `search_text_required` before any ranking.)
        assert!(embeddings::semantic_ranking(conn, EmbeddingKind::Post, "puppy", &[post.id]).is_some());
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1, "a real query is");
        Ok(())
    });
    embeddings::unload_server_embedder();
}

#[test]
fn an_unreachable_embedding_service_just_means_no_known_model_and_is_not_asked_again_at_once() {
    // Nothing listens on port 9 (discard). A server (or e2e/dev setup) pointed at a service that isn't there must carry on:
    // no model is known, so every search stays full-text, and asking again is backed off rather than repeated per search.
    let tracker: &'static embeddings::ClusterModelTracker =
        Box::leak(Box::new(embeddings::ClusterModelTracker::new(std::time::Duration::from_secs(3600))));
    let started = std::time::Instant::now();
    assert!(tracker.refresh_blocking("http://127.0.0.1:9", None).is_none());
    assert!(started.elapsed().as_secs() < 15, "a dead service must not hold anything up");
    assert!(tracker.known().is_none());
    // Just failed: nothing is due, so this neither blocks nor starts another probe.
    assert!(tracker.current("http://127.0.0.1:9", None).is_none());
}

#[test]
fn an_invalidated_cluster_model_is_re_checked_on_the_next_ask_without_blocking_it() {
    let service = SwitchableFake::new(embeddings::default_model());
    let url = start_switchable_model_service(service.clone());
    let tracker: &'static embeddings::ClusterModelTracker = Box::leak(Box::new(
        embeddings::ClusterModelTracker::new(std::time::Duration::from_secs(3600)).with_min_gap(std::time::Duration::ZERO),
    ));
    tracker.refresh_blocking(&url, None);
    service.switch_to(gemma());

    // Fresh answer, long refresh interval, nothing invalidated: no re-check, so it still says the old model.
    assert_eq!(tracker.current(&url, None).map(|m| m.id), Some(embeddings::default_model().id));
    std::thread::sleep(std::time::Duration::from_millis(300));
    assert_eq!(tracker.known().map(|m| m.id), Some(embeddings::default_model().id), "no needless asking");

    // A refusal invalidates it: the next ask returns immediately with the old answer and re-checks in the background.
    tracker.invalidate();
    let answered_with = tracker.current(&url, None).map(|m| m.id);
    assert_eq!(answered_with, Some(embeddings::default_model().id), "never blocks on the re-check");
    let started = std::time::Instant::now();
    while tracker.known().map(|m| m.id) != Some(gemma().id) {
        assert!(started.elapsed().as_secs() < 10, "the re-check should have adopted the new model");
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
}

#[test]
fn a_client_for_the_old_model_is_refused_cleanly_and_a_new_one_works_after_the_service_switches() {
    let e5 = embeddings::default_model();
    let service = SwitchableFake::new(e5);
    let url = start_switchable_model_service(service.clone());
    let mut old_client = embeddings::RemoteEmbedder::connect(&url, None).unwrap();
    assert_eq!(old_client.embed_query("canine").unwrap().len(), e5.dimensions as usize);

    service.switch_to(gemma());
    // The old client still believes it talks to e5: the service refuses rather than return vectors from the wrong
    // model (which would be silently incomparable with everything stored).
    let refused = old_client.embed_query("canine").unwrap_err();
    assert!(format!("{:#}", refused).contains("model_mismatch"), "{:#}", refused);
    assert!(old_client.embed_documents(&["a puppy".to_string()]).is_err());

    // A client connected afterwards learns the new model and its vector size.
    let mut new_client = embeddings::RemoteEmbedder::connect(&url, None).unwrap();
    assert_eq!(new_client.spec().id, gemma().id);
    assert_eq!(new_client.embed_query("canine").unwrap().len(), gemma().dimensions as usize);
}

#[test]
fn servers_and_jobs_never_load_a_model_themselves() {
    let _guard = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    // Without a configured service there is no way to embed: refused outright, nothing loaded.
    if embeddings::embedding_service_config().is_none() {
        let refused = embeddings::load_embedder();
        let message = format!("{:?}", refused.err().expect("must refuse"));
        assert!(message.contains("RELLM_EMBEDDING_SERVICE_URL"), "{}", message);
    }
}

#[test]
fn the_model_service_refuses_callers_without_the_secret() {
    let url = start_model_service(Some("right"));
    let denied = embeddings::RemoteEmbedder::connect(&url, Some("wrong".to_string()));
    assert!(denied.is_err(), "a wrong secret must not even learn the model");
    let anonymous = embeddings::RemoteEmbedder::connect(&url, None);
    assert!(anonymous.is_err(), "no secret must be refused too");
}

#[test]
fn a_server_embeds_search_queries_and_the_job_embeds_documents_through_the_model_service() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let url = start_model_service(None);
    let mut conn = test_conn();
    embeddings::install_server_embedder(Box::new(embeddings::RemoteEmbedder::connect(&url, None).unwrap()));
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "remote_model_author");
        let dog = title_post(conn, &author, "Adopting a puppy from the shelter");
        // The job side: sync with a remote embedder.
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(embeddings::RemoteEmbedder::connect(&url, None).unwrap()));
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
        // The server side: a semantic-only search through the remote query embedder.
        let timer = embeddings::search_timing::begin(EmbeddingKind::Post);
        let ranking = embeddings::semantic_ranking(conn, EmbeddingKind::Post, "getting canine", &[dog.id]).unwrap();
        assert_eq!(ranking.first().map(|m| m.0), Some(dog.id));
        // The steps of a Postgres-scan search are told apart: configuration, embedding, loading the vectors, scoring them.
        let steps = embeddings::search_timing::recorded();
        let names: Vec<_> = steps.iter().map(|(stage, _)| *stage).collect();
        use embeddings::search_timing::Stage;
        assert_eq!(names, vec![Stage::Configuration, Stage::Embed, Stage::VectorLoad, Stage::Similarity]);
        let note = |stage| steps.iter().find(|(s, _)| *s == stage).and_then(|(_, n)| n.clone()).unwrap_or_default();
        assert!(note(Stage::VectorLoad).starts_with("1 vectors, "), "{}", note(Stage::VectorLoad));
        assert!(note(Stage::Embed).contains("waiting for this server's embedder"));
        drop(timer);
        Ok(())
    });
    embeddings::unload_server_embedder();
}

#[test]
fn checking_the_server_embedder_does_not_wait_for_a_search_using_it() {
    // A search holds the embedder's lock for its whole call to the embedding service. The checks that every search makes
    // first (is semantic search ready? which model is it?) must not queue behind that, or the wait would go unseen.
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    embeddings::install_server_embedder(Box::new(FakeEmbedder));
    let spec = embeddings::default_model();
    let busy = embeddings::server_embedder(spec).expect("installed");
    let _held = busy.lock().unwrap(); // a search in the middle of its embed call
    let (done, answered) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = done.send(embeddings::server_embedder(spec).is_some());
    });
    let found = answered.recv_timeout(std::time::Duration::from_secs(5));
    drop(_held);
    embeddings::unload_server_embedder();
    assert_eq!(found, Ok(true), "the check waited for the embedder's lock");
}

#[test]
fn the_postgres_scan_index_needs_a_scope_and_answers_only_within_it() {
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let author = create_user(conn, "scan_scope");
        let a = title_post(conn, &author, "Dog puppy");
        let b = title_post(conn, &author, "Dog canine");
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;

        let vector = FakeEmbedder::vector("dog puppy canine");
        let spec = embeddings::default_model();
        let ask = |conn: &mut PgPooledConnection, scope: Option<&[i64]>| {
            embeddings::semantic_index().search(
                conn,
                &embeddings::IndexQuery { kind: EmbeddingKind::Post, spec, vector: &vector, scope, limit: 10 },
            )
        };
        assert_eq!(ask(conn, None), None, "a per-query scan can't answer 'anywhere'");
        let only_a = ask(conn, Some(&[a.id])).unwrap();
        assert_eq!(only_a.iter().map(|m| m.0).collect::<Vec<_>>(), vec![a.id]);
        let both = ask(conn, Some(&[a.id, b.id])).unwrap();
        assert_eq!(both.len(), 2);
        Ok(())
    });
}

use crate::schema::{post_embeddings, posts, server_configurations};

/// The server's query embedder is process-wide state; tests that install, replace or free it (or save a
/// configuration, which does) take this so they can't interfere with each other.
static EMBEDDER_STATE: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[cfg(feature = "embedding-service")]
mod with_model {
    use super::*;
    use crate::rpcs::get_posts;

    fn wait_for_server_model() {
        let local = embeddings::LocalEmbedder::load(embeddings::default_model(), 2).expect("model loads");
        embeddings::install_server_embedder(Box::new(local));
        assert!(embeddings::server_embedder(embeddings::default_model()).is_some());
    }

    #[test]
    #[ignore = "downloads the embedding model"]
    fn sync_embeds_posts_and_re_embeds_only_what_changed() {
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let author = create_user(conn, "alice");
            let post = title_post(conn, &author, "Adopting a puppy from the shelter");
            let mut ctx = SyncContext::unrestricted();
            let first = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            assert!(first.embedded >= 1);

            let hash_of = |conn: &mut PgPooledConnection| -> (i64, usize) {
                post_embeddings::table
                    .filter(post_embeddings::post_id.eq(post.id))
                    .select((post_embeddings::document_hash, diesel::dsl::sql::<diesel::sql_types::Integer>("octet_length(embedding)")))
                    .first::<(i64, i32)>(conn)
                    .map(|(h, n)| (h, n as usize))
                    .unwrap()
            };
            let (hash, bytes) = hash_of(conn);
            assert_eq!(bytes, embeddings::default_model().dimensions as usize * 4);

            // Nothing changed: nothing re-embedded.
            let second = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            assert_eq!(second.embedded, 0);

            // Editing the post and renaming its author both change the document -> re-embedded.
            update(posts::table.filter(posts::id.eq(post.id)))
                .set(posts::title.eq("Adopting a kitten"))
                .execute(conn)?;
            let third = embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            assert_eq!(third.embedded, 1);
            assert_ne!(hash_of(conn).0, hash);
            Ok(())
        });
    }

    /// The model service takes up to `MAX_TEXTS_PER_REQUEST` documents per call, and the jobs send full requests while
    /// backfilling. Every text must embed, to a vector of the registry's size, and the same as when it is embedded alone
    /// (a document in a request is compared against queries, which are always embedded alone). There is no batching in the
    /// service: a regression here would mean texts were being run together again (which fails outright for dynamically
    /// quantized models, and made the service's memory spike).
    fn a_full_request_embeds_every_text_the_same_as_alone(spec: &'static embeddings::ModelSpec) {
        use embeddings::TextEmbedder;
        let mut embedder = embeddings::LocalEmbedder::load(spec, 2).expect("model loads");
        let texts: Vec<String> = (0..embeddings::MAX_TEXTS_PER_REQUEST)
            .map(|i| format!("Document number {i}: {}", "community potluck and puppy adoption day ".repeat(1 + i % 7)))
            .collect();

        let together = embedder.embed_documents(&texts).expect("a full request must embed");
        assert_eq!(together.len(), texts.len());
        let dimensions = spec.dimensions as usize;
        for v in &together {
            assert_eq!(v.len(), dimensions, "vectors have the registry's dimensions (a longer native vector is cut)");
            let norm = v.iter().map(|x| x * x).sum::<f32>().sqrt();
            assert!((norm - 1.0).abs() < 1e-4, "vectors are unit length (norm {norm})");
        }

        for i in [0, 1, texts.len() / 2, texts.len() - 1] {
            let alone = embedder.embed_documents(&texts[i..=i]).expect("a single text must embed").remove(0);
            let cosine: f32 = alone.iter().zip(&together[i]).map(|(a, b)| a * b).sum();
            assert!(cosine > 0.9999, "text {i} embeds differently depending on the other texts in its request (cosine {cosine})");
        }
    }

    #[test]
    #[ignore = "downloads the embedding model"]
    fn a_full_request_embeds_every_text_the_same_as_alone_for_the_default_model() {
        a_full_request_embeds_every_text_the_same_as_alone(embeddings::default_model());
    }

    // The same through fastembed's loader (the default model goes through `OnnxEngine`): the smallest built-in model.
    #[test]
    #[ignore = "downloads the embedding model"]
    fn a_full_request_embeds_every_text_the_same_as_alone_for_a_built_in_model() {
        a_full_request_embeds_every_text_the_same_as_alone(embeddings::model_spec("bge-small-en-v1.5").unwrap());
    }

    #[test]
    #[ignore = "downloads the embedding model"]
    fn related_text_ranks_above_unrelated_text_and_search_finds_posts_sharing_no_words() {
        wait_for_server_model();
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let author = create_user(conn, "bob");
            let dog = title_post(conn, &author, "Adopting a puppy from the shelter");
            let tax = title_post(conn, &author, "Quarterly corporate tax filing deadlines");
            let mut ctx = SyncContext::unrestricted();
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;

            let ranking = embeddings::semantic_ranking(
                conn,
                EmbeddingKind::Post,
                "getting a new dog",
                &[dog.id, tax.id],
            )
            .expect("semantic search should be ready");
            eprintln!("similarities: {:?}", ranking);
            assert_eq!(ranking.first().map(|r| r.0), Some(dog.id));
            assert!(!ranking.iter().any(|r| r.0 == tax.id), "unrelated text must fall under the threshold");

            // "getting a new dog" shares no word with "Adopting a puppy..." -- full-text finds
            // nothing, but GetPosts' hybrid search does.
            let response = get_posts(
                GetPostsRequest {
                    listing_type: PostListingType::TextSearch as i32,
                    search_text: Some("getting a new dog".to_string()),
                    ..Default::default()
                },
                &Some(&author),
                conn,
            )
            .map_err(|s| anyhow::anyhow!("{:?}", s))?;
            let found: Vec<String> = response.posts.iter().map(|p| p.id.clone()).collect();
            assert!(found.contains(&crate::marshaling::ToProtoId::to_proto_id(&dog.id).to_string()), "{:?}", found);
            Ok(())
        });
    }

    #[test]
    #[ignore = "downloads the embedding model"]
    fn a_profile_found_only_by_meaning_is_returned_by_the_all_users_search() {
        wait_for_server_model();
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let trainer = create_user_with_profile(conn, "pawsitive", "Sam Rivers", "I train puppies and rescue dogs");
            let baker = create_user_with_profile(conn, "doughboy", "Dee Baker", "Sourdough bread and pastries");
            let mut ctx = SyncContext::unrestricted();
            embeddings::sync_embeddings(conn, EmbeddingKind::UserProfile, &mut ctx)?;

            let response = crate::rpcs::get_users(
                GetUsersRequest {
                    listing_type: UserListingType::UsersTextSearch as i32,
                    search_text: Some("canine behaviorist".to_string()),
                    ..Default::default()
                },
                &None,
                conn,
            )
            .map_err(|s| anyhow::anyhow!("{:?}", s))?;
            let names: Vec<String> = response.users.iter().map(|u| u.username.clone()).collect();
            assert!(names.contains(&trainer.username), "{:?}", names);
            assert!(!names.contains(&baker.username), "{:?}", names);
            Ok(())
        });
    }

    // ---- Model comparison -------------------------------------------------------------------
    //
    // `cargo test --lib embeddings_tests::with_model::compare_models -- --ignored --nocapture`
    // (set COMPARE_MODEL=<model id> to run one model per process, for honest RAM numbers)
    //
    // Downloads every model in `embeddings::MODELS` and scores each on a small retrieval set: 25
    // short documents (English, Spanish, French, German; "title\ncontent" like real search documents)
    // and 29 queries each with one right document, in four kinds. None of the paraphrase/non-English
    // queries shares a word with its document, so this measures meaning, not keywords. A further 6
    // queries have no right answer and calibrate `ModelSpec.min_similarity`. It is deliberately
    // small: a sanity check and calibration aid, not a benchmark -- the differences between models
    // on your content may be larger or smaller.

    const CORPUS: [&str; 25] = [
        "Adopting a puppy from the shelter\nWhat to buy before your new dog comes home",
        "Sourdough starter troubleshooting\nMy bread won't rise and the starter smells like acetone",
        "Quarterly corporate tax filing deadlines\nWhat accountants need submitted before the fiscal year closes",
        "Learning to play jazz piano\nChord voicings and improvisation exercises for beginners",
        "Marathon training plan\nTwelve weeks of long runs, tempo work and rest days",
        "Repotting a root-bound houseplant\nWhen the roots circle the pot it's time for fresh soil",
        "Community garden volunteer day\nHelp us plant tomatoes and build raised beds this Saturday",
        "Open source licenses explained\nThe difference between permissive and copyleft software licenses",
        "Camping gear checklist\nTent, sleeping bag, stove and water filter for a weekend in the mountains",
        "How vaccines train the immune system\nAntibodies, memory cells and why boosters matter",
        "Cheap flights to Lisbon\nTips for finding airfare deals to Portugal in spring",
        "Electric cars charging at home\nInstalling a wall charger and what it costs per mile",
        "Local election results\nCity council candidates and ballot measures counted overnight",
        "Watercolor painting for beginners\nWet-on-wet technique, brushes and paper choices",
        "Debugging a memory leak in Rust\nProfiling allocations and tracking down who holds the references",
        "Neighborhood block party\nPotluck, live music and kids' games on Elm Street this weekend",
        "Receta de paella valenciana\nArroz, azafr\u{e1}n, pollo y conejo cocinados a fuego lento",
        "Consejos para ahorrar dinero\nC\u{f3}mo reducir gastos mensuales y crear un fondo de emergencia",
        "Concierto de guitarra flamenca\nUna noche de m\u{fa}sica tradicional andaluza en el teatro municipal",
        "Apprendre \u{e0} cuisiner des cr\u{ea}pes\nLa p\u{e2}te, la po\u{ea}le et les garnitures sucr\u{e9}es ou sal\u{e9}es",
        "Randonn\u{e9}e dans les Alpes\nSentiers de montagne, refuges et conseils de s\u{e9}curit\u{e9} pour l'\u{e9}t\u{e9}",
        "Exposition d'art moderne au mus\u{e9}e\nPeintures et sculptures d'artistes contemporains \u{e0} Paris",
        "Fahrradtour entlang der Donau\nRadwege, Unterk\u{fc}nfte und Etappenplanung f\u{fc}r eine Woche",
        "Bier brauen zu Hause\nMalz, Hopfen, Hefe und G\u{e4}rung f\u{fc}r das erste eigene Bier",
        "Wohnung in Berlin suchen\nTipps f\u{fc}r Mieter bei Besichtigung, Vertrag und Kaution",
    ];

    // (kind, query, index of the right document)
    const QUERIES: [(&str, &str, usize); 29] = [
        ("english paraphrase", "getting a new dog", 0),
        ("english paraphrase", "my loaf is flat", 1),
        ("english paraphrase", "business paperwork due to the government", 2),
        ("english paraphrase", "learn improvising on the keys", 3),
        ("english paraphrase", "preparing to run 26 miles", 4),
        ("english paraphrase", "plant is too big for its container", 5),
        ("english paraphrase", "volunteers growing vegetables together", 6),
        ("english paraphrase", "rules for reusing other people's code", 7),
        ("english paraphrase", "what to pack for sleeping outdoors", 8),
        ("english paraphrase", "why do I need a second shot", 9),
        ("english paraphrase", "inexpensive airfare to Europe", 10),
        ("english paraphrase", "plug in my Tesla at the house", 11),
        ("english paraphrase", "who won the mayoral vote", 12),
        ("english paraphrase", "painting with water-based colours", 13),
        ("english paraphrase", "program keeps eating RAM", 14),
        ("english paraphrase", "street party with food and music", 15),
        ("non-english", "plato t\u{ed}pico espa\u{f1}ol con arroz", 16),
        ("non-english", "guardar dinero para imprevistos", 17),
        ("non-english", "espect\u{e1}culo de baile y guitarra del sur de Espa\u{f1}a", 18),
        ("non-english", "recette de galettes fines", 19),
        ("non-english", "marcher en haute montagne", 20),
        ("non-english", "galerie d'oeuvres d'artistes actuels", 21),
        ("non-english", "mit dem Rad an einem Fluss entlang", 22),
        ("non-english", "alkoholisches Getr\u{e4}nk selbst herstellen", 23),
        ("non-english", "eine Mietwohnung finden", 24),
        ("cross-lingual", "traditional Spanish rice dish", 16),
        ("cross-lingual", "hiking in the French mountains", 20),
        ("cross-lingual", "brewing your own beer", 23),
        ("cross-lingual", "renting an apartment in Germany", 24),
    ];

    const NO_MATCH_QUERIES: [&str; 6] = [
        "quantum chromodynamics lattice calculations",
        "medieval siege warfare tactics",
        "how to knit a sweater",
        "deep sea hydrothermal vents",
        "stock option vesting schedule",
        "volcano eruption lava flow",
    ];

    fn dir_bytes(path: &std::path::Path) -> u64 {
        std::fs::read_dir(path)
            .map(|entries| {
                entries
                    .filter_map(Result::ok)
                    .map(|e| match e.metadata() {
                        Ok(m) if m.is_dir() => dir_bytes(&e.path()),
                        Ok(m) => m.len(),
                        Err(_) => 0,
                    })
                    .sum()
            })
            .unwrap_or(0)
    }

    fn resident_megabytes() -> f64 {
        std::fs::read_to_string("/proc/self/status")
            .ok()
            .and_then(|s| s.lines().find(|l| l.starts_with("VmRSS:")).map(str::to_string))
            .and_then(|l| l.split_whitespace().nth(1).and_then(|kb| kb.parse::<f64>().ok()))
            .map(|kb| kb / 1024.0)
            .unwrap_or(0.0)
    }

    fn dot(a: &[f32], b: &[f32]) -> f32 {
        a.iter().zip(b).map(|(x, y)| x * y).sum()
    }

    #[test]
    #[ignore = "downloads every embedding model (~650MB) and takes a few minutes"]
    fn compare_models() {
        let documents: Vec<String> = CORPUS.iter().map(|d| d.to_string()).collect();
        println!("\n| model | download | RAM after load | ms/doc | R@1 | R@3 | MRR | en R@3 | non-en R@3 | cross R@3 | best min_similarity (kept / rejected) | worst right answer .. best no-answer |");
        println!("|---|---|---|---|---|---|---|---|---|---|---|---|");
        // COMPARE_MODEL=<id> runs just that model -- one process per model gives honest RAM numbers.
        let only = std::env::var("COMPARE_MODEL").ok();
        for spec in embeddings::MODELS.iter().filter(|m| only.as_deref().map_or(true, |o| o == m.id)) {
            let cache = embeddings::model_cache_dir();
            let (bytes_before, rss_before) = (dir_bytes(&cache), resident_megabytes());
            let mut embedder = embeddings::LocalEmbedder::load(spec, 2).expect("model loads");
            let downloaded_mb = dir_bytes(&cache).saturating_sub(bytes_before) as f64 / 1_048_576.0;
            let ram_mb = resident_megabytes() - rss_before;

            let started = std::time::Instant::now();
            let doc_vectors = embedder.embed_documents(&documents).unwrap();
            let ms_per_doc = started.elapsed().as_secs_f64() * 1000.0 / documents.len() as f64;

            let mut ranks: Vec<(&str, usize)> = vec![];
            let mut relevant_similarities: Vec<f32> = vec![];
            for (kind, query, relevant) in QUERIES.iter() {
                let q = embedder.embed_query(query).unwrap();
                let mut scored: Vec<(usize, f32)> = doc_vectors.iter().enumerate().map(|(i, d)| (i, dot(&q, d))).collect();
                scored.sort_by(|a, b| b.1.total_cmp(&a.1));
                let rank = scored.iter().position(|(i, _)| i == relevant).unwrap() + 1;
                relevant_similarities.push(scored.iter().find(|(i, _)| i == relevant).unwrap().1);
                ranks.push((kind, rank));
            }
            let no_match_max: Vec<f32> = NO_MATCH_QUERIES
                .iter()
                .map(|q| {
                    let v = embedder.embed_query(q).unwrap();
                    doc_vectors.iter().map(|d| dot(&v, d)).fold(f32::MIN, f32::max)
                })
                .collect();

            let n = ranks.len() as f64;
            let at = |k: usize| ranks.iter().filter(|(_, r)| *r <= k).count() as f64 / n;
            let at_for = |kind: &str, k: usize| {
                let of_kind: Vec<_> = ranks.iter().filter(|(kd, _)| *kd == kind).collect();
                of_kind.iter().filter(|(_, r)| *r <= k).count() as f64 / of_kind.len() as f64
            };
            let mrr = ranks.iter().map(|(_, r)| 1.0 / *r as f64).sum::<f64>() / n;

            // The threshold that keeps the most right answers while rejecting the most no-answer queries.
            let (mut best_t, mut best_score, mut best_kept, mut best_rejected) = (0.0, -1.0, 0.0, 0.0);
            for step in 20..=95 {
                let t = step as f32 / 100.0;
                let kept = relevant_similarities.iter().filter(|s| **s >= t).count() as f64 / n;
                let rejected = no_match_max.iter().filter(|s| **s < t).count() as f64 / no_match_max.len() as f64;
                if kept + rejected > best_score + 1e-9 {
                    (best_t, best_score, best_kept, best_rejected) = (t, kept + rejected, kept, rejected);
                }
            }
            // When the right answers and the no-answer queries don't overlap, every threshold in the gap between
            // them is "perfect" and the sweep above just reports the lowest -- the *middle* of the gap is the
            // threshold to configure (the most margin both ways).
            let worst_right = relevant_similarities.iter().cloned().fold(f32::MAX, f32::min);
            let best_no_answer = no_match_max.iter().cloned().fold(f32::MIN, f32::max);
            println!(
                "| {} | {:.0} MB | {:.0} MB | {:.0} | {:.0}% | {:.0}% | {:.2} | {:.0}% | {:.0}% | {:.0}% | {:.2} ({:.0}% / {:.0}%) (configured {:.2}) | {:.3} .. {:.3} (middle {:.2}) |",
                spec.id,
                downloaded_mb,
                ram_mb,
                ms_per_doc,
                at(1) * 100.0,
                at(3) * 100.0,
                mrr,
                at_for("english paraphrase", 3) * 100.0,
                at_for("non-english", 3) * 100.0,
                at_for("cross-lingual", 3) * 100.0,
                best_t,
                best_kept * 100.0,
                best_rejected * 100.0,
                spec.min_similarity,
                worst_right,
                best_no_answer,
                (worst_right + best_no_answer) / 2.0,
            );
        }
    }
}

/// Tests of the real per-namespace vector service (USearch index + gRPC). They need the C++ USearch build, so they
/// only exist with `--features vector-service`: `cargo test --lib --features vector-service vector_service_tests`.
#[cfg(feature = "vector-service")]
mod vector_service_tests {
    use super::*;
    use crate::logic::embeddings::vector_service::{serve, VectorIndexes};

    fn spec() -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }

    fn start_vector_service(indexes: std::sync::Arc<VectorIndexes>, secret: Option<&str>) -> String {
        let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
        let secret = secret.map(str::to_string);
        std::thread::spawn(move || {
            tokio::runtime::Builder::new_multi_thread()
                .enable_all()
                .build()
                .unwrap()
                .block_on(serve(format!("127.0.0.1:{}", port).parse().unwrap(), indexes, secret))
                .unwrap();
        });
        for _ in 0..100 {
            if std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() {
                return format!("http://127.0.0.1:{}", port);
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        panic!("the vector service didn't start");
    }

    #[test]
    fn the_index_is_built_from_embeddings_searched_and_kept_current() {
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let author = create_user(conn, "vector_index_author");
            let dog = title_post(conn, &author, "Adopting a puppy");
            let bread = title_post(conn, &author, "Sourdough loaf troubleshooting");
            let mut ctx = SyncContext::unrestricted();
            ctx.embedder = Some(Box::new(FakeEmbedder));
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;

            let indexes = VectorIndexes::new(spec());
            let query = FakeEmbedder::vector("canine puppy dog");
            assert_eq!(indexes.search(EmbeddingKind::Post, spec().id, &query, 10, 0.5), None, "not ready before the first build");

            indexes.sync_all(conn);
            let found = indexes.search(EmbeddingKind::Post, spec().id, &query, 10, 0.5).expect("ready after a build");
            assert_eq!(found.first().map(|m| m.0), Some(dog.id), "{:?}", found);
            assert!(!found.iter().any(|m| m.0 == bread.id), "the unrelated post is under the threshold: {:?}", found);
            assert!(found[0].1 > 0.9, "int8 quantization keeps the similarity close to exact: {:?}", found);
            // A query from another model's vectors (or the wrong size) is refused rather than compared.
            assert_eq!(indexes.search(EmbeddingKind::Post, "some-other-model", &query, 10, 0.5), None);
            assert_eq!(indexes.search(EmbeddingKind::Post, spec().id, &query[..10], 10, 0.5), None);

            // New and edited posts are picked up incrementally.
            let puppy2 = title_post(conn, &author, "Canine puppy training");
            update(posts::table.filter(posts::id.eq(bread.id))).set(posts::title.eq("Dog bread: a puppy treat recipe")).execute(conn)?;
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            indexes.sync_all(conn);
            let found = indexes.search(EmbeddingKind::Post, spec().id, &query, 10, 0.5).unwrap();
            let ids: Vec<i64> = found.iter().map(|m| m.0).collect();
            assert!(ids.contains(&puppy2.id), "a new post appears: {:?}", ids);
            assert!(ids.contains(&bread.id), "an edited post moves to its new meaning: {:?}", ids);
            assert_eq!(ids.iter().filter(|id| **id == bread.id).count(), 1, "re-embedding replaces, never duplicates");

            let status = indexes.status();
            let post_status = status.kinds.iter().find(|k| k.kind == "post").unwrap();
            assert!(post_status.ready && post_status.vectors >= 3 && post_status.memory_bytes > 0, "{:?}", post_status);
            Ok(())
        });
    }

    #[test]
    fn the_index_follows_the_cluster_to_a_new_model_without_ever_answering_for_the_wrong_one() {
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let e5 = embeddings::default_model();
            let fake = SwitchableFake::new(e5);
            let author = create_user(conn, "vector_switch_author");
            let dog = title_post(conn, &author, "Adopting a puppy");

            // Embedded and indexed under the first model.
            let mut ctx = SyncContext::unrestricted();
            ctx.spec = e5;
            ctx.embedder = Some(Box::new(fake.clone()));
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            let indexes = VectorIndexes::new(e5);
            indexes.sync_all(conn);
            let query_e5 = FakeEmbedder::vector_dims("canine puppy", e5.dimensions as usize);
            let found = indexes.search(EmbeddingKind::Post, e5.id, &query_e5, 10, 0.5).expect("ready");
            assert_eq!(found.first().map(|m| m.0), Some(dog.id));

            // The cluster moves to another model (different vector size). The index follows: the old model's vectors can
            // no longer be asked for, and nothing answers until the index has been rebuilt for the new model.
            indexes.switch_model(gemma());
            assert_eq!(indexes.spec().id, gemma().id);
            assert_eq!(indexes.search(EmbeddingKind::Post, e5.id, &query_e5, 10, 0.5), None, "old model refused");
            let query_gemma = FakeEmbedder::vector_dims("canine puppy", gemma().dimensions as usize);
            assert_eq!(indexes.search(EmbeddingKind::Post, gemma().id, &query_gemma, 10, 0.5), None, "not built yet");
            assert!(!indexes.status().kinds.iter().any(|k| k.ready), "every kind starts over");

            // Until the embedding job has redone the rows, the new index is built but holds only what the new model embedded.
            indexes.sync_all(conn);
            assert_eq!(indexes.search(EmbeddingKind::Post, gemma().id, &query_gemma, 10, 0.5), Some(vec![]));

            // The job re-embeds with the new model (rows from the old one count as missing); the index picks them up.
            fake.switch_to(gemma());
            let mut ctx = SyncContext::unrestricted();
            ctx.spec = gemma();
            ctx.embedder = Some(Box::new(fake.clone()));
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            indexes.sync_all(conn);
            let found = indexes.search(EmbeddingKind::Post, gemma().id, &query_gemma, 10, 0.5).expect("ready");
            assert_eq!(found.first().map(|m| m.0), Some(dog.id), "{:?}", found);
            Ok(())
        });
    }

    #[test]
    fn the_vector_service_answers_a_remote_index_over_grpc_and_refuses_bad_secrets() {
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let author = create_user(conn, "vector_grpc_author");
            let dog = title_post(conn, &author, "Adopting a puppy");
            let mut ctx = SyncContext::unrestricted();
            ctx.embedder = Some(Box::new(FakeEmbedder));
            embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;
            let indexes = VectorIndexes::new(spec());
            indexes.sync_all(conn);
            let url = start_vector_service(indexes, Some("vector-secret"));

            let vector = FakeEmbedder::vector("canine puppy dog");
            let ask = |conn: &mut PgPooledConnection, remote: &embeddings::RemoteIndex, scope: Option<&[i64]>| {
                embeddings::SemanticIndex::search(
                    remote,
                    conn,
                    &embeddings::IndexQuery { kind: EmbeddingKind::Post, spec: spec(), vector: &vector, scope, limit: 10 },
                )
            };
            let good = embeddings::RemoteIndex::new(&url, Some("vector-secret".to_string()))?;
            assert!(embeddings::SemanticIndex::supports_global(&good));
            let found = ask(conn, &good, None).expect("answers 'anywhere'");
            assert_eq!(found.first().map(|m| m.0), Some(dog.id));
            // A scoped query keeps only the caller's ids.
            assert_eq!(ask(conn, &good, Some(&[dog.id + 999_999])).unwrap(), vec![]);

            // Wrong secret: the service refuses, so the client reports "can't answer" (full-text fallback).
            let wrong = embeddings::RemoteIndex::new(&url, Some("nope".to_string()))?;
            assert_eq!(ask(conn, &wrong, None), None);
            let unreachable = embeddings::RemoteIndex::new("http://127.0.0.1:9", None)?;
            assert_eq!(ask(conn, &unreachable, None), None, "an unreachable service means full-text only, not an error");
            Ok(())
        });
    }

    #[test]
    fn a_kind_still_being_built_says_not_ready_and_the_client_falls_back() {
        let mut conn = test_conn();
        conn.test_transaction::<_, anyhow::Error, _>(|conn| {
            let indexes = VectorIndexes::new(spec()); // never synced: nothing built yet
            let url = start_vector_service(indexes, None);
            let remote = embeddings::RemoteIndex::new(&url, None)?;
            let vector = FakeEmbedder::vector("dog");
            let answer = embeddings::SemanticIndex::search(
                &remote,
                conn,
                &embeddings::IndexQuery { kind: EmbeddingKind::Post, spec: spec(), vector: &vector, scope: None, limit: 10 },
            );
            assert_eq!(answer, None);
            Ok(())
        });
    }
}

#[cfg(feature = "vector-service")]
#[test]
fn indexes_that_cannot_stay_current_stop_answering_until_they_are_rebuilt() {
    use crate::logic::embeddings::vector_service::VectorIndexes;
    let _state = EMBEDDER_STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let spec = embeddings::default_model();
        let author = create_user(conn, "stale_index_author");
        let dog = title_post(conn, &author, "Adopting a puppy");
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(FakeEmbedder));
        embeddings::sync_embeddings(conn, EmbeddingKind::Post, &mut ctx)?;

        let indexes = VectorIndexes::new(spec);
        assert_eq!(indexes.sync_all(conn), 0);
        let query = FakeEmbedder::vector("canine puppy dog");
        assert!(indexes.search(EmbeddingKind::Post, spec.id, &query, 10, 0.5).is_some());

        indexes.mark_unavailable();
        assert_eq!(indexes.search(EmbeddingKind::Post, spec.id, &query, 10, 0.5), None, "servers fall back to the scan");

        // The next successful sync rebuilds and answers again.
        assert_eq!(indexes.sync_all(conn), 0);
        let found = indexes.search(EmbeddingKind::Post, spec.id, &query, 10, 0.5).expect("rebuilt");
        assert_eq!(found.first().map(|m| m.0), Some(dog.id));
        Ok(())
    });
}

/// Embeds like `FakeEmbedder`, but the user is deleted (and that committed) while "the model runs".
struct DeletingEmbedder(i64);

impl TextEmbedder for DeletingEmbedder {
    fn spec(&self) -> &'static embeddings::ModelSpec {
        embeddings::default_model()
    }
    fn embed_documents(&mut self, texts: &[String]) -> anyhow::Result<Vec<Vec<f32>>> {
        delete(crate::schema::users::table.find(self.0)).execute(&mut *test_conn())?;
        FakeEmbedder.embed_documents(texts)
    }
    fn embed_query(&mut self, text: &str) -> anyhow::Result<Vec<f32>> {
        FakeEmbedder.embed_query(text)
    }
}

#[test]
fn a_row_deleted_while_it_is_being_embedded_is_skipped() {
    // Committed, not inside the test transaction, so that another connection can delete it mid-run.
    let doomed = create_user(&mut test_conn(), &format!("doomed_{}", uuid::Uuid::new_v4().simple()));
    let mut conn = test_conn();
    conn.test_transaction::<_, anyhow::Error, _>(|conn| {
        let mut ctx = SyncContext::unrestricted();
        ctx.embedder = Some(Box::new(DeletingEmbedder(doomed.id)));
        embeddings::sync_embeddings(conn, EmbeddingKind::UserProfile, &mut ctx)?;
        Ok(())
    });
}
