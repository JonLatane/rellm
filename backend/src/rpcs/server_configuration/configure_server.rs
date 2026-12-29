use crate::schema::server_configurations::dsl::*;
use crate::{db_connection::PgPooledConnection, protos::Permission};
use diesel::*;
use tonic::{Code, Status};

use crate::{
    marshaling::*, models, protos, rpcs::get_server_configuration_model, rpcs::validations::*,
};

pub fn configure_server(
    request: protos::ServerConfiguration,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<protos::ServerConfiguration, Status> {
    // The configuration holds contact details (sender addresses, phone numbers, SMTP usernames, ...),
    // so it is never logged.
    log::info!("ConfigureServer called by user_id={}", user.id);
    validate_permission(&Some(user), Permission::Admin)?;
    validate_configuration(&request)?;

    let mut new_config = request.to_db();
    // `FacebookAuthConfig.app_secret` is write-only -- `to_proto` always blanks it before it
    // reaches a client (see `ToProtoServerConfiguration`), so an empty incoming value means
    // "leave whatever's already stored alone," not "clear it." Setting
    // `federation_info.facebook_auth_config` to `None` entirely is the only way to actually
    // clear a previously-stored secret.
    if let Some(incoming_facebook_auth_config) = request
        .federation_info
        .as_ref()
        .and_then(|f| f.facebook_auth_config.as_ref())
        .filter(|c| c.app_secret.is_empty())
    {
        let existing_secret = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| serde_json::from_value::<protos::FederationInfo>(c.federation_info).ok())
            .and_then(|f| f.facebook_auth_config)
            .map(|c| c.app_secret)
            .unwrap_or_default();
        let mut merged_federation_info: protos::FederationInfo =
            serde_json::from_value(new_config.federation_info.clone()).unwrap();
        merged_federation_info.facebook_auth_config = Some(protos::FacebookAuthConfig {
            app_id: incoming_facebook_auth_config.app_id.clone(),
            app_secret: existing_secret,
        });
        new_config.federation_info = serde_json::to_value(merged_federation_info).unwrap();
    }

    // `MastodonServer.app_secret` is write-only too: a blank incoming value (the client never
    // shows the stored secret, so an untouched field is sent blank) keeps the secret already
    // stored for that same `domain`, rather than wiping it. A non-blank value replaces it.
    if request
        .federation_info
        .as_ref()
        .is_some_and(|f| f.mastodon_servers.iter().any(|m| m.app_secret.is_empty()))
    {
        let existing_servers = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| serde_json::from_value::<protos::FederationInfo>(c.federation_info).ok())
            .map(|f| f.mastodon_servers)
            .unwrap_or_default();
        let mut merged_federation_info: protos::FederationInfo =
            serde_json::from_value(new_config.federation_info.clone()).unwrap();
        for incoming in merged_federation_info.mastodon_servers.iter_mut() {
            if incoming.app_secret.is_empty() {
                if let Some(existing) = existing_servers.iter().find(|e| e.domain == incoming.domain) {
                    incoming.app_secret = existing.app_secret.clone();
                }
            }
        }
        new_config.federation_info = serde_json::to_value(merged_federation_info).unwrap();
    }

    // `XTwitterAuthConfig.client_secret` is write-only, same reasoning (and same merge-on-blank
    // treatment) as `FacebookAuthConfig.app_secret` above.
    if let Some(incoming_x_twitter_auth_config) = request
        .federation_info
        .as_ref()
        .and_then(|f| f.x_twitter_auth_config.as_ref())
        .filter(|c| c.client_secret.is_empty())
    {
        let existing_secret = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| serde_json::from_value::<protos::FederationInfo>(c.federation_info).ok())
            .and_then(|f| f.x_twitter_auth_config)
            .map(|c| c.client_secret)
            .unwrap_or_default();
        let mut merged_federation_info: protos::FederationInfo =
            serde_json::from_value(new_config.federation_info.clone()).unwrap();
        merged_federation_info.x_twitter_auth_config = Some(protos::XTwitterAuthConfig {
            client_id: incoming_x_twitter_auth_config.client_id.clone(),
            client_secret: existing_secret,
        });
        new_config.federation_info = serde_json::to_value(merged_federation_info).unwrap();
    }

    // `WebPushConfig.private_vapid_key` is write-only -- `to_proto` always blanks it before it
    // reaches a client (see `ToProtoServerConfiguration`), so an empty incoming value means
    // "leave whatever's already stored alone," not "clear it." Setting `web_push_config` to
    // `None` entirely is the only way to actually clear a previously-stored config.
    if let Some(incoming_web_push_config) = request
        .web_push_config
        .as_ref()
        .filter(|c| c.private_vapid_key.is_empty())
    {
        let existing_private_key = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.web_push_config)
            .and_then(|c| serde_json::from_value::<protos::WebPushConfig>(c).ok())
            .map(|c| c.private_vapid_key)
            .unwrap_or_default();
        new_config.web_push_config = Some(
            serde_json::to_value(protos::WebPushConfig {
                public_vapid_key: incoming_web_push_config.public_vapid_key.clone(),
                private_vapid_key: existing_private_key,
            })
            .unwrap(),
        );
    }

    // `TwilioConfig.twilio_api_key_secret`/`twilio_webhook_signing_key` are each independently
    // write-only -- `to_proto` always blanks both before reaching a client (see
    // `ToProtoServerConfiguration`), so an empty incoming value for either means "leave whatever's
    // already stored alone," not "clear it." Setting `twilio_config` to `None` entirely is the
    // only way to actually clear a previously-stored config. `twilio_enabled`/`twilio_account_sid`/
    // `twilio_api_key_sid`/`twilio_from_number`/`use_twilio_webhook_signing_key` pass through
    // freely, no scrubbing needed -- an API Key SID is useless without its Secret, same as a
    // username alone, and `use_twilio_webhook_signing_key` isn't a secret at all (it's the
    // "Use Webhook Signing Key" toggle on `SignInAndContactTab`).
    if let Some(incoming_twilio_config) = request.twilio_config.as_ref() {
        let existing_twilio_config = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.twilio_config)
            .and_then(|c| serde_json::from_value::<protos::TwilioConfig>(c).ok());
        let existing_api_key_secret = existing_twilio_config
            .as_ref()
            .map(|c| c.twilio_api_key_secret.clone())
            .unwrap_or_default();
        let existing_webhook_signing_key = existing_twilio_config
            .as_ref()
            .map(|c| c.twilio_webhook_signing_key.clone())
            .unwrap_or_default();
        new_config.twilio_config = Some(
            serde_json::to_value(protos::TwilioConfig {
                twilio_enabled: incoming_twilio_config.twilio_enabled,
                twilio_account_sid: incoming_twilio_config.twilio_account_sid.clone(),
                twilio_api_key_sid: incoming_twilio_config.twilio_api_key_sid.clone(),
                twilio_api_key_secret: if incoming_twilio_config.twilio_api_key_secret.is_empty() {
                    existing_api_key_secret
                } else {
                    incoming_twilio_config.twilio_api_key_secret.clone()
                },
                twilio_from_number: incoming_twilio_config.twilio_from_number.clone(),
                twilio_webhook_signing_key: if incoming_twilio_config
                    .twilio_webhook_signing_key
                    .is_empty()
                {
                    existing_webhook_signing_key
                } else {
                    incoming_twilio_config.twilio_webhook_signing_key.clone()
                },
                use_twilio_webhook_signing_key: incoming_twilio_config
                    .use_twilio_webhook_signing_key,
            })
            .unwrap(),
        );
    }

    // Same merge-on-blank treatment as `twilio_config` above, for `BirdConfig.bird_access_key`/
    // `bird_webhook_signing_key`. `bird_enabled`/`bird_from`/`bird_region`/
    // `use_bird_webhook_signing_key` pass through freely, no scrubbing needed.
    if let Some(incoming_bird_config) = request.bird_config.as_ref() {
        let existing_bird_config = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.bird_config)
            .and_then(|c| serde_json::from_value::<protos::BirdConfig>(c).ok());
        let existing_access_key = existing_bird_config
            .as_ref()
            .map(|c| c.bird_access_key.clone())
            .unwrap_or_default();
        let existing_webhook_signing_key = existing_bird_config
            .as_ref()
            .map(|c| c.bird_webhook_signing_key.clone())
            .unwrap_or_default();
        new_config.bird_config = Some(
            serde_json::to_value(protos::BirdConfig {
                bird_enabled: incoming_bird_config.bird_enabled,
                bird_access_key: if incoming_bird_config.bird_access_key.is_empty() {
                    existing_access_key
                } else {
                    incoming_bird_config.bird_access_key.clone()
                },
                bird_from: incoming_bird_config.bird_from.clone(),
                bird_region: incoming_bird_config.bird_region.clone(),
                bird_webhook_signing_key: if incoming_bird_config.bird_webhook_signing_key.is_empty()
                {
                    existing_webhook_signing_key
                } else {
                    incoming_bird_config.bird_webhook_signing_key.clone()
                },
                use_bird_webhook_signing_key: incoming_bird_config.use_bird_webhook_signing_key,
            })
            .unwrap(),
        );
    }

    // Same merge-on-blank treatment as `twilio_config` above, for `TelnyxConfig.telnyx_api_key`/
    // `telnyx_webhook_signing_key`. `telnyx_enabled`/`telnyx_from_number`/
    // `telnyx_messaging_profile_id`/`use_telnyx_webhook_signing_key` pass through freely, no
    // scrubbing needed.
    if let Some(incoming_telnyx_config) = request.telnyx_config.as_ref() {
        let existing_telnyx_config = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.telnyx_config)
            .and_then(|c| serde_json::from_value::<protos::TelnyxConfig>(c).ok());
        let existing_api_key = existing_telnyx_config
            .as_ref()
            .map(|c| c.telnyx_api_key.clone())
            .unwrap_or_default();
        let existing_webhook_signing_key = existing_telnyx_config
            .as_ref()
            .map(|c| c.telnyx_webhook_signing_key.clone())
            .unwrap_or_default();
        new_config.telnyx_config = Some(
            serde_json::to_value(protos::TelnyxConfig {
                telnyx_enabled: incoming_telnyx_config.telnyx_enabled,
                telnyx_api_key: if incoming_telnyx_config.telnyx_api_key.is_empty() {
                    existing_api_key
                } else {
                    incoming_telnyx_config.telnyx_api_key.clone()
                },
                telnyx_from_number: incoming_telnyx_config.telnyx_from_number.clone(),
                telnyx_messaging_profile_id: incoming_telnyx_config
                    .telnyx_messaging_profile_id
                    .clone(),
                telnyx_webhook_signing_key: if incoming_telnyx_config
                    .telnyx_webhook_signing_key
                    .is_empty()
                {
                    existing_webhook_signing_key
                } else {
                    incoming_telnyx_config.telnyx_webhook_signing_key.clone()
                },
                use_telnyx_webhook_signing_key: incoming_telnyx_config
                    .use_telnyx_webhook_signing_key,
            })
            .unwrap(),
        );
    }

    // Email providers: same merge-on-blank treatment for every write-only secret (an empty
    // incoming secret keeps the stored one). The three HTTP providers share the one
    // `email_providers_config` column; Stalwart has its own. Sending a `None` config clears it.
    {
        let existing_model = get_server_configuration_model(conn).ok();
        let existing_providers = existing_model
            .as_ref()
            .map(|c| c.email_providers())
            .unwrap_or_default();
        let keep = |incoming: &String, existing: &String| {
            if incoming.is_empty() { existing.clone() } else { incoming.clone() }
        };
        let mut providers: models::EmailProvidersJson =
            serde_json::from_value(new_config.email_providers_config.clone().unwrap_or_default())
                .unwrap_or_default();
        if let Some(incoming) = request.postmark_config.as_ref() {
            let existing = existing_providers.postmark_config.clone().unwrap_or_default();
            providers.postmark_config = Some(protos::PostmarkConfig {
                postmark_server_token: keep(
                    &incoming.postmark_server_token,
                    &existing.postmark_server_token,
                ),
                postmark_account_token: keep(
                    &incoming.postmark_account_token,
                    &existing.postmark_account_token,
                ),
                ..incoming.clone()
            });
        }
        if let Some(incoming) = request.sendgrid_config.as_ref() {
            let existing = existing_providers.sendgrid_config.clone().unwrap_or_default();
            providers.sendgrid_config = Some(protos::SendgridConfig {
                sendgrid_api_key: keep(&incoming.sendgrid_api_key, &existing.sendgrid_api_key),
                ..incoming.clone()
            });
        }
        if let Some(incoming) = request.mailgun_config.as_ref() {
            let existing = existing_providers.mailgun_config.clone().unwrap_or_default();
            providers.mailgun_config = Some(protos::MailgunConfig {
                mailgun_api_key: keep(&incoming.mailgun_api_key, &existing.mailgun_api_key),
                ..incoming.clone()
            });
        }
        new_config.email_providers_config = Some(serde_json::to_value(providers).unwrap());

        if let Some(incoming) = request.stalwart_config.as_ref() {
            let existing = existing_model
                .and_then(|c| c.stalwart_config)
                .and_then(|c| serde_json::from_value::<protos::StalwartConfig>(c).ok())
                .unwrap_or_default();
            new_config.stalwart_config = Some(
                serde_json::to_value(protos::StalwartConfig {
                    stalwart_smtp_password: keep(
                        &incoming.stalwart_smtp_password,
                        &existing.stalwart_smtp_password,
                    ),
                    stalwart_management_token: keep(
                        &incoming.stalwart_management_token,
                        &existing.stalwart_management_token,
                    ),
                    ..incoming.clone()
                })
                .unwrap(),
            );
        }
    }

    // Same merge-on-blank treatment as `twilio_config` above, for `StripeConfig.stripe_secret_key`/
    // `stripe_webhook_signing_secret` -- both write-only (`to_proto` always blanks them before
    // reaching a client), so an empty incoming value means "leave whatever's already stored alone."
    // `stripe_enabled`/`stripe_publishable_key` pass through freely, no scrubbing needed.
    if let Some(incoming_stripe_config) = request.stripe_config.as_ref() {
        let existing_stripe_config = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.stripe_config)
            .and_then(|c| serde_json::from_value::<protos::StripeConfig>(c).ok());
        let existing_secret_key = existing_stripe_config
            .as_ref()
            .map(|c| c.stripe_secret_key.clone())
            .unwrap_or_default();
        let existing_webhook_signing_secret = existing_stripe_config
            .as_ref()
            .map(|c| c.stripe_webhook_signing_secret.clone())
            .unwrap_or_default();
        new_config.stripe_config = Some(
            serde_json::to_value(protos::StripeConfig {
                stripe_enabled: incoming_stripe_config.stripe_enabled,
                stripe_publishable_key: incoming_stripe_config.stripe_publishable_key.clone(),
                stripe_secret_key: if incoming_stripe_config.stripe_secret_key.is_empty() {
                    existing_secret_key
                } else {
                    incoming_stripe_config.stripe_secret_key.clone()
                },
                stripe_webhook_signing_secret: if incoming_stripe_config
                    .stripe_webhook_signing_secret
                    .is_empty()
                {
                    existing_webhook_signing_secret
                } else {
                    incoming_stripe_config.stripe_webhook_signing_secret.clone()
                },
            })
            .unwrap(),
        );
    }

    // `market_settings.apple_config` left unset by the client (older ones don't know it) keeps what is stored; set, it
    // replaces it (nothing in it is secret, so there is nothing to merge field by field).
    if request.market_settings.as_ref().is_some_and(|m| m.apple_config.is_none()) {
        let existing_apple_config = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.market_settings)
            .and_then(|m| serde_json::from_value::<protos::MarketSettings>(m).ok())
            .and_then(|m| m.apple_config);
        if let (Some(existing), Some(market)) = (existing_apple_config, new_config.market_settings.as_mut()) {
            market["apple_config"] = serde_json::to_value(existing).unwrap();
        }
    }
    // `apple_app_id` names the app `apple_bundle_id` does (`SetUpAppStore` saves the two together): a client that edits the
    // bundle ID alone sends the old app's ID back with it, which is dropped.
    if let Some(incoming) = request.market_settings.as_ref().and_then(|m| m.apple_config.as_ref()).filter(|a| !a.apple_app_id.is_empty()) {
        let stored = get_server_configuration_model(conn)
            .ok()
            .and_then(|c| c.market_settings)
            .and_then(|m| serde_json::from_value::<protos::MarketSettings>(m).ok())
            .and_then(|m| m.apple_config)
            .unwrap_or_default();
        let left_behind = stored.apple_app_id == incoming.apple_app_id && stored.apple_bundle_id.trim() != incoming.apple_bundle_id.trim();
        if let (true, Some(market)) = (left_behind, new_config.market_settings.as_mut()) {
            market["apple_config"]["apple_app_id"] = "".into();
        }
    }

    // `media_settings.server_media_usage_bytes`/`server_media_usage_calculated_at`/
    // `server_object_storage_usage_bytes`/`server_object_storage_usage_calculated_at` are
    // read-only -- populated only by the `calculate_server_media_usage`/
    // `calculate_server_object_storage_usage` background jobs and by incremental adjustments at
    // Media mutation call sites (see those fields' own docs in server_configuration.proto) -- so
    // they're always carried forward from the currently active config here, regardless of what
    // `request` sent for them (never trusted from a client, same reasoning as
    // `ClusterConductorState.conductor_state.locks` below). `server_media_allocation_bytes`
    // additionally requires `EDIT_SERVER_MEDIA_ALLOCATION` to actually change here -- same
    // `validate_exact_permission` gating as `cluster_resources`/`EDIT_CLUSTER_SETTINGS` below --
    // without it, that one field is *also* carried forward, but the rest of `media_settings`
    // (`visible`/`default_moderation`/`default_visibility`/
    // `default_user_media_allocation_bytes`) still comes from `request` as normal, same as any
    // other plain `ADMIN`-editable setting. A `None` `request.media_settings` leaves the whole
    // thing untouched (carried forward as-is), same "omitting a submessage never clears it"
    // treatment as `cluster_resources` below.
    let existing_media_settings = get_server_configuration_model(conn)
        .ok()
        .and_then(|c| c.media_settings)
        .and_then(|v| serde_json::from_value::<protos::MediaSettings>(v).ok())
        .unwrap_or_default();
    let can_edit_server_media_allocation =
        validate_exact_permission(&Some(user), Permission::EditServerMediaAllocation).is_ok();
    new_config.media_settings = request.media_settings.as_ref().map(|incoming| {
        serde_json::to_value(protos::MediaSettings {
            server_media_allocation_bytes: if can_edit_server_media_allocation {
                incoming.server_media_allocation_bytes
            } else {
                existing_media_settings.server_media_allocation_bytes
            },
            server_media_usage_bytes: existing_media_settings.server_media_usage_bytes,
            server_media_usage_calculated_at: existing_media_settings
                .server_media_usage_calculated_at,
            server_object_storage_usage_bytes: existing_media_settings
                .server_object_storage_usage_bytes,
            server_object_storage_usage_calculated_at: existing_media_settings
                .server_object_storage_usage_calculated_at,
            ..*incoming
        })
        .unwrap()
    });

    // `cluster_resources` is admin-visible but only *editable* with `EDIT_CLUSTER_SETTINGS` (see
    // that permission's own doc). `conductor_state` as a whole is never *settable* via
    // `ConfigureServer` at all regardless of permission -- only `LockClusterResources`/
    // `FreeClusterResources` ever populate/mutate it (in place, outside this function's own
    // versioned insert), and only on an instance actually acting as a conductor -- but
    // `conductor_state.limits` *is* editable here, once that state already exists, same gating as
    // the rest of `cluster_resources` (see `ClusterConductorState.limits`'s own doc). So this
    // always overwrites whatever `to_db()` naively produced: without `EDIT_CLUSTER_SETTINGS`, the
    // whole field is carried forward unchanged from the currently active config (ignoring the
    // incoming request's copy of it entirely); with it, `namespace_id`/`conductor_host`/`limits`
    // come from the request (blank `cluster_shared_secret` preserving the existing one, same
    // write-only treatment as `FacebookAuthConfig.app_secret` above), but `conductor_state` itself
    // is still always carried forward from the active config as a whole (`None` stays `None` --
    // pointing `conductor_host` at some other instance doesn't make *this* one a conductor -- and
    // `locks` is never touched even when `Some`).
    let existing_cluster_resources = get_server_configuration_model(conn)
        .ok()
        .and_then(|c| c.cluster_resources)
        .and_then(|v| serde_json::from_value::<protos::ClusterResources>(v).ok());
    // `validate_exact_permission`, not `validate_permission` -- `EDIT_CLUSTER_SETTINGS` is
    // deliberately admin-insufficient (see that permission's own doc); `validate_permission`
    // would let any `ADMIN` through regardless, defeating the point.
    let can_edit_cluster_settings =
        validate_exact_permission(&Some(user), Permission::EditClusterSettings).is_ok();
    new_config.cluster_resources = if can_edit_cluster_settings {
        request.cluster_resources.as_ref().map(|incoming| {
            let existing_secret = existing_cluster_resources
                .as_ref()
                .map(|c| c.cluster_shared_secret.clone())
                .unwrap_or_default();
            let existing_conductor_state = existing_cluster_resources
                .as_ref()
                .and_then(|c| c.conductor_state.clone());
            serde_json::to_value(protos::ClusterResources {
                namespace_id: incoming.namespace_id.clone(),
                conductor_host: incoming.conductor_host.clone(),
                cluster_shared_secret: if incoming.cluster_shared_secret.is_empty() {
                    existing_secret
                } else {
                    incoming.cluster_shared_secret.clone()
                },
                // `None` (not `Some(_::default())`) whenever this instance was never itself a
                // conductor (`existing_conductor_state` unset) -- forcing `Some` here regardless,
                // as this used to, populated `conductor_state` on every satellite the moment an
                // admin merely pointed it *at* a conductor and saved, which `ClusterTab.elm`'s
                // "Held Locks"/"Limits" sections take as "this instance IS the conductor" (see
                // `ClusterResources.conductor_state`'s own doc: only `LockClusterResources`/
                // `FreeClusterResources` -- i.e. actually being asked to broker a lock -- may
                // populate it). `.limits` is still editable here, but only once this instance
                // already has conductor state to edit.
                conductor_state: existing_conductor_state.as_ref().map(|existing| {
                    protos::ClusterConductorState {
                        locks: existing.locks.clone(),
                        limits: incoming
                            .conductor_state
                            .as_ref()
                            .map(|s| s.limits.clone())
                            .unwrap_or_else(|| existing.limits.clone()),
                    }
                }),
            })
            .unwrap()
        })
    } else {
        existing_cluster_resources.map(|c| serde_json::to_value(c).unwrap())
    };

    // The custom CSS (`custom_css_configuration`'s media/forced theme, and the separate `custom_css` text
    // column) is managed only by `ConfigureCustomCSS`: whatever `request.custom_css_configuration` carries
    // is ignored, and a `ConfigureServer` save always carries the active row's values forward rather than
    // blanking or replacing them. They're read inside the transaction, from the active row locked
    // `FOR UPDATE`, so a `ConfigureCustomCSS` racing this save is either fully before it (and carried
    // forward) or waits for it -- never lost.
    // The App Store Connect API key lives in its own table (`server_configurations` is at the column limit). It is saved
    // inside the same transaction, so a bad key refuses the whole save -- and a save that fails afterwards leaves the stored
    // key as it was; an unset message leaves it alone.
    let mut connect_refusal: Option<Status> = None;
    // The APNs push keys do the same (their own table, saved in this transaction, a bad one refusing the save).
    let mut apns_refusal: Option<Status> = None;
    // ...and so does the FCM service account.
    let mut fcm_refusal: Option<Status> = None;
    let mut fcm_changed = false;
    // What the push keys read as *inside* this transaction, right after this save wrote them (under its advisory lock): the answer
    // describes exactly what this request left behind, so a client comparing it with what it sent -- the editors keep a typed
    // private key for a retry when the IDs differ -- never sees another admin's rotation that committed a moment later.
    let mut apns_answer: Option<Option<crate::protos::ApnsConfig>> = None;
    let mut fcm_answer: Option<Option<crate::protos::FcmConfig>> = None;
    let result =
        conn.transaction::<models::ServerConfiguration, diesel::result::Error, _>(|conn| {
            // One save at a time: each must see the one before it to give a changed policy a version of its own. (Locking
            // the active row isn't enough -- a save that waited on it wouldn't see the row that replaced it.)
            diesel::sql_query("SELECT pg_advisory_xact_lock(hashtext('server_configuration'))").execute(conn)?;
            // The policies' update times are the server's to set, and only move when a policy's text does (users are
            // asked to accept each new version -- see `logic::policies`).
            if let Some(mut info) = request.server_info.clone() {
                let existing_info = server_configurations
                    .filter(active.eq(true))
                    .select(server_info)
                    .first::<serde_json::Value>(conn)
                    .optional()?
                    .and_then(|v| serde_json::from_value::<protos::ServerInfo>(v).ok());
                crate::logic::policies::stamp_policy_updates(existing_info.as_ref(), &mut info, std::time::SystemTime::now());
                new_config.server_info = serde_json::to_value(info).unwrap();
            }
            if let Some(apns) = request.apns_config.as_ref() {
                if let Err(refusal) = crate::web_push::apns_config::save(apns, conn) {
                    apns_refusal = Some(refusal);
                    return Err(diesel::result::Error::RollbackTransaction);
                }
                apns_answer = Some(crate::web_push::apns_config::config_proto(conn));
            }
            if let Some(fcm) = request.fcm_config.as_ref() {
                match crate::web_push::fcm_config::save(fcm, conn) {
                    Ok(changed) => {
                        fcm_changed = changed;
                        fcm_answer = Some(crate::web_push::fcm_config::config_proto(conn));
                    }
                    Err(refusal) => {
                        fcm_refusal = Some(refusal);
                        return Err(diesel::result::Error::RollbackTransaction);
                    }
                }
            }
            if let Some(connect) = request.app_store_connect_config.as_ref() {
                if let Err(refusal) = crate::logic::app_store_connect::save_connect_config(connect, conn) {
                    connect_refusal = Some(refusal);
                    return Err(diesel::result::Error::RollbackTransaction);
                }
            }
            let (carried_css_configuration, carried_css, carried_search_settings) =
                server_configurations
                    .filter(active.eq(true))
                    .select((custom_css_configuration, custom_css, search_settings))
                    .for_update()
                    .first::<(Option<serde_json::Value>, Option<String>, Option<serde_json::Value>)>(conn)
                    .optional()?
                    .unwrap_or_default();
            new_config.custom_css_configuration = carried_css_configuration;
            new_config.custom_css = carried_css;
            // A client that predates `search_settings` doesn't send it. Keep what's saved rather than
            // clearing it, which would read as the default (semantic search ON) and quietly turn back
            // on the model downloads and memory use an admin had switched off.
            if new_config.search_settings.is_none() {
                new_config.search_settings = carried_search_settings;
            }
            update(server_configurations)
                .set(active.eq(false))
                .execute(conn)?;
            let configuration = insert_into(server_configurations)
                .values(&new_config)
                .returning(models::SERVER_CONFIGURATION_COLUMNS)
                .get_result::<models::ServerConfiguration>(conn)?;
            Ok(configuration)
        });
    match result {
        Ok(configuration) => {
            // Apply a changed `search_settings.semantic_search_enabled` right away: start loading the
            // query model when turned on, free its memory when turned off.
            crate::logic::embeddings::apply_semantic_search_setting(conn);
            log::info!("ConfigureServer: configuration updated");
            let mut proto = configuration.to_proto();
            proto.app_store_connect_config = crate::logic::app_store_connect::connect_config_proto(conn);
            // (A save that carried the keys answers with what it read in its own transaction; one that didn't, with the current ones.)
            proto.apns_config = apns_answer.unwrap_or_else(|| crate::web_push::apns_config::config_proto(conn));
            proto.fcm_config = fcm_answer.unwrap_or_else(|| crate::web_push::fcm_config::config_proto(conn));
            // (Now that the keys are committed: a send that read the old ones is not cached over them.)
            if request.apns_config.is_some() {
                crate::web_push::apns::ApnsSender::invalidate();
            }
            // (Only when the stored key changed: a save that echoes the configuration keeps the warm access token.)
            if fcm_changed {
                crate::web_push::fcm::FcmSender::invalidate();
            }
            Ok(proto)
        }
        Err(_) if connect_refusal.is_some() => Err(connect_refusal.take().unwrap()),
        Err(_) if apns_refusal.is_some() => Err(apns_refusal.take().unwrap()),
        Err(_) if fcm_refusal.is_some() => Err(fcm_refusal.take().unwrap()),
        Err(e) => {
            log::error!("ConfigureServer failed. Error: {:?}", crate::logic::log_redaction::safe_error(&e));
            Err(Status::new(Code::Internal, "error_updating"))
        }
    }
}
