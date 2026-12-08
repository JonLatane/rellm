use std::{env, fs, path::PathBuf};

fn main() {
    let proto_file = "../protos/rellm.proto";
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let _ = fs::create_dir("./target");
    let _ = fs::create_dir("./target/compiled_protos");
    tonic_prost_build::configure()
        .build_server(true)
        .type_attribute(".", "#[derive(serde::Serialize, serde::Deserialize)]")
        // `market_subscriptions.details` rows of these types were stored before they carried the
        // fulfillment chat fields (`fulfillment_status`/`fulfillment_notes`/`notes_last_read`), so a missing
        // key must deserialize to its default rather than fail.
        .type_attribute("MediaStorageSubscriptionDetails", "#[serde(default)]")
        // `stalwart_config` JSON stored before sending/management fields existed
        // (`{"stalwart_receiving_enabled": true}`) must still deserialize.
        .type_attribute("StalwartConfig", "#[serde(default)]")
        .type_attribute("AIGrantSubscriptionDetails", "#[serde(default)]")
        .type_attribute("PermissionsAccessSubscriptionDetails", "#[serde(default)]")
        // Subdomain subscription details are stored as JSON and edited piecemeal (`SaveMarketSubscription`),
        // so every key is optional on the way back in.
        .type_attribute("SubdomainSubscriptionDetails", "#[serde(default)]")
        .type_attribute("SubdomainSettings", "#[serde(default)]")
        .type_attribute("SubdomainPurchaseDetails", "#[serde(default)]")
        .type_attribute("CustomCSSConfiguration", "#[serde(default)]")
        // Stored before the App Store existed: `market_settings` (`{"enabled":..,"stripe_configured":..}`) and
        // `market_payments.method` (card fields only) must still deserialize -- a failure would read as "Market is
        // closed" / "no card on file".
        .type_attribute("MarketSettings", "#[serde(default)]")
        .type_attribute("AppleConfig", "#[serde(default)]")
        .type_attribute("MarketPaymentMethod", "#[serde(default)]")
        .type_attribute("MarketRefundMethod", "#[serde(default)]")
        // `users.phone`/`users.email` JSON stored before `use_for_sign_in` existed must still
        // deserialize (it defaults to `false`; the migration that added it turned it on for every
        // already-verified contact method).
        .type_attribute("ContactMethod", "#[serde(default)]")
        // Used for updating servers from 0.5.551 -> 0.5.554+. Can be removed
        // in the distant future.
        // Lets `event_settings` JSON stored before this field existed deserialize
        // instead of erroring, defaulting to CALENDAR_DISPLAY_WEEK (proto enum value 0).
        .field_attribute(
            "EventSettings.default_calendar_display_mode",
            "#[serde(default)]",
        )
        // Same as above, for `show_started_or_long_events_by_default` -- lets `event_settings`
        // JSON stored before this field existed deserialize instead of erroring, defaulting to
        // `false`.
        .field_attribute(
            "EventSettings.show_started_or_long_events_by_default",
            "#[serde(default)]",
        )
        // Same again, for `PostSettings.default_sort` -- `post_settings` JSON stored before this
        // field existed deserializes to `DEFAULT_POSTS_SORT_RECENT` (proto enum value 0).
        .field_attribute("PostSettings.default_sort", "#[serde(default)]")
        // Same idea, for `FederationInfo.mastodon_servers` (added alongside `MastodonServer`) --
        // lets `federation_info` JSON stored before this field existed deserialize instead of
        // erroring, defaulting to an empty list. Unlike the two above, this one's a `repeated`
        // field (`Vec<MastodonServer>`), not an `optional` one -- serde already tolerates a
        // missing `Option` field for free, but a missing `Vec` field is a hard error without this.
        .field_attribute("FederationInfo.mastodon_servers", "#[serde(default)]")
        // Same again, for `FederationInfo.bluesky_servers` (another `repeated` field added later).
        .field_attribute("FederationInfo.bluesky_servers", "#[serde(default)]")
        // Same idea, for `MediaSettings.disable_link_preview_images` -- lets `media_settings` JSON
        // stored before this field existed deserialize instead of erroring (which
        // `normalized_media_settings` would otherwise swallow, resetting the whole blob), defaulting
        // to `false` (link preview generation stays on).
        .field_attribute(
            "MediaSettings.disable_link_preview_images",
            "#[serde(default)]",
        )
        // Same idea, for `MediaSettings.prefer_metadata_for_link_preview_images`, defaulting to
        // `false` (every link goes straight to the browser).
        .field_attribute(
            "MediaSettings.prefer_metadata_for_link_preview_images",
            "#[serde(default)]",
        )
        // Same idea, for `MediaSettings.hls_streaming_enabled`, defaulting to `false` (HLS stays off
        // until an admin turns it on) -- without it, every server's already-saved `media_settings`
        // would fail to deserialize and be reset wholesale by `normalized_media_settings`.
        .field_attribute(
            "MediaSettings.hls_streaming_enabled",
            "#[serde(default)]",
        )
        // Same idea, for `ClusterConductorState.limits` (added alongside `ClusterResourceLimit`,
        // after `cluster_resources.conductor_state` had already accumulated real stored data, e.g.
        // `locks`) -- lets that pre-existing JSON deserialize instead of erroring on the newly
        // missing key, defaulting to an empty list (`ClusterTab.elm`'s `effectiveLimit`, and
        // `lock_cluster_resources.rs`'s own `effective_limit`, already treat an empty/missing
        // `limits` list as every `ClusterResource` defaulting to `1`).
        .field_attribute("ClusterConductorState.limits", "#[serde(default)]")
        // Same idea, for `CustomNavigationTabSet.tab_style` (added alongside `NavigationTabStyle`)
        // -- lets `custom_tabs` JSON stored before this field existed deserialize instead of
        // erroring, defaulting to NAVIGATION_TAB_ICON_ONLY (proto enum value 0, the nav's existing
        // icon-only look). Without this, `configuration_marshaling::deserialize_custom_tabs`'s
        // "current shape" parse would fail on every pre-existing `custom_tabs` blob (none of which
        // have a `tab_style` key), falling through to its legacy-shape attempt and, since that one's
        // `home` type doesn't match either, resetting the admin's whole `custom_tabs` -- tabs and
        // all -- back to unset.
        .field_attribute("CustomNavigationTabSet.tab_style", "#[serde(default)]")
        // `CustomCSSConfiguration` is stored as JSON (`server_configurations.custom_css_configuration`), so
        // rows written before a field existed must still deserialize.
        .field_attribute("CustomCSSConfiguration.media_ids", "#[serde(default)]")
        .field_attribute("CustomCSSConfiguration.force_light_theme", "#[serde(default)]")
        .field_attribute("CustomCSSConfiguration.force_dark_theme", "#[serde(default)]")
        // Same idea, for `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes`
        // (added for `/market/fulfillment` -- see `UpdateMarketSubscription`'s own doc) -- lets a
        // `market_subscriptions`/`market_products` row's `details` JSON, stored before these two
        // fields existed, deserialize instead of erroring: `fulfillment_status` defaults to `0`
        // (`FULFILLMENT_STATUS_AWAITING_HOST_ADMIN` -- correct anyway, since it's always
        // server-recomputed from `fulfillment_notes`' own last entry right after deserializing, same
        // as `MarketSettings.stripe_configured` below), and `fulfillment_notes` (a `repeated` field,
        // same reasoning as `mastodon_servers` above) to an empty list.
        .field_attribute(
            "RellmHostingSubscriptionDetails.fulfillment_status",
            "#[serde(default)]",
        )
        .field_attribute(
            "RellmHostingSubscriptionDetails.fulfillment_notes",
            "#[serde(default)]",
        )
        // Same idea, for `FulfillmentNote.fulfillment_status` -- lets a `fulfillment_notes` entry
        // stored before this field existed (none should exist outside dev/test data, but the
        // pattern's cheap insurance regardless) deserialize instead of erroring, defaulting to
        // `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN`.
        .field_attribute("FulfillmentNote.fulfillment_status", "#[serde(default)]")
        // Same idea, for `MarketSettings.stripe_configured` -- lets `market_settings` JSON stored
        // before this field existed (i.e. every server with Market already turned on) deserialize
        // instead of erroring. Doesn't actually matter for correctness either way --
        // `configuration_marshaling::to_proto` always overwrites this field with a freshly computed
        // value right after deserializing (see that function's own comment) -- but without this, a
        // pre-existing `market_settings` blob missing this key would fail the whole `MarketSettings`
        // deserialize and silently reset `enabled` back to `false` too.
        .field_attribute("MarketSettings.stripe_configured", "#[serde(default)]")
        // Same idea, for the `name`/`description`/`additional_description` fields added to the
        // Market `details` messages after they first shipped -- lets `market_products`/
        // `market_subscriptions`/`market_purchases` JSON stored before these fields existed
        // deserialize instead of erroring, defaulting to `""`.
        .field_attribute(
            "PermissionsAccessSubscriptionDetails.name",
            "#[serde(default)]",
        )
        .field_attribute(
            "PermissionsAccessSubscriptionDetails.description",
            "#[serde(default)]",
        )
        .field_attribute("PermissionsAccessPurchaseDetails.name", "#[serde(default)]")
        .field_attribute(
            "PermissionsAccessPurchaseDetails.description",
            "#[serde(default)]",
        )
        .field_attribute(
            "RellmHostingSubscriptionDetails.additional_description",
            "#[serde(default)]",
        )
        .field_attribute(
            "RellmHostingPurchaseDetails.additional_description",
            "#[serde(default)]",
        )
        // Same idea, for `ContactMethod.consent_state`/`consent_history` (added for SMS/email
        // contact consent tracking) -- lets `users.phone`/`users.email` JSON stored before these
        // fields existed deserialize instead of erroring (`user_marshaling.rs`'s own `to_proto`
        // uses a bare `.unwrap()` here, so this isn't just a graceful-degradation nicety -- without
        // it, loading any pre-existing user with a phone/email panics the whole request).
        // `consent_state` defaults to `0` (`CONTACT_CONSENT_REVOKED`, correct anyway -- a
        // `ContactMethod` predating this feature was never explicitly consented to).
        // `consent_history` (a `repeated` field, same reasoning as `FederationInfo.mastodon_servers`
        // above) defaults to an empty list.
        .field_attribute("ContactMethod.consent_state", "#[serde(default)]")
        .field_attribute("ContactMethod.consent_history", "#[serde(default)]")
        // `TwilioConfig`/`TelnyxConfig`/`BirdConfig`'s `*_webhook_signing_key` fields switched from
        // `optional string` to plain `string` (with the new `use_*_webhook_signing_key` bool below
        // taking over the "is this configured" signal that field's own `Some`/`None` used to carry
        // -- see each field's own doc in `server_configuration.proto`). Some already-stored
        // `twilio_config`/`telnyx_config`/`bird_config` blobs have the old field as literal JSON
        // `null` (`None`'s serde encoding); `#[serde(default)]` alone only covers a *missing* key,
        // so `deserialize_with` is also needed to treat a present-but-`null` value the same way,
        // both falling back to `String::new()` (see `deserialize_string_or_null`'s own doc).
        .field_attribute(
            "TwilioConfig.twilio_webhook_signing_key",
            "#[serde(default, deserialize_with = \"crate::protos::deserialize_string_or_null\")]",
        )
        .field_attribute(
            "TelnyxConfig.telnyx_webhook_signing_key",
            "#[serde(default, deserialize_with = \"crate::protos::deserialize_string_or_null\")]",
        )
        .field_attribute(
            "BirdConfig.bird_webhook_signing_key",
            "#[serde(default, deserialize_with = \"crate::protos::deserialize_string_or_null\")]",
        )
        // Same idea, for the new `use_*_webhook_signing_key` bools themselves -- lets
        // `twilio_config`/`telnyx_config`/`bird_config` JSON stored before these fields existed
        // deserialize instead of erroring, defaulting to `false` (matches the old behavior for any
        // server that never got the chance to opt in yet -- see this field's own doc).
        .field_attribute(
            "TwilioConfig.use_twilio_webhook_signing_key",
            "#[serde(default)]",
        )
        .field_attribute(
            "TelnyxConfig.use_telnyx_webhook_signing_key",
            "#[serde(default)]",
        )
        .field_attribute(
            "BirdConfig.use_bird_webhook_signing_key",
            "#[serde(default)]",
        )
        // This is specifically for rust-analyzer in VSCode
        // .client_attribute(".", "#![allow(non_snake_case)]")
        .extern_path(".google.protobuf.Any", "::prost_wkt_types::Any")
        .extern_path(".google.protobuf.Timestamp", "::prost_wkt_types::Timestamp")
        .extern_path(".google.protobuf.Value", "::prost_wkt_types::Value")
        .file_descriptor_set_path(out_dir.join("greeter_descriptor.bin"))
        .out_dir("./src/protos")
        .compile_protos(&[proto_file], &["../protos"])
        .unwrap_or_else(|e| panic!("protobuf compile error: {}", e));

    // `rellm.proto` imports nearly every other file under `../protos` (sync.proto,
    // permissions.proto, ai_providers.proto, etc), but Cargo only reruns this script for
    // paths explicitly named here -- watching just `proto_file` meant editing an *imported* .proto
    // alone left the generated code stale until something else (e.g. `make rebuild_protos`) forced
    // a full recompile. Watch every .proto file in the directory instead.
    for entry in fs::read_dir("../protos").expect("failed to read ../protos") {
        let path = entry.expect("failed to read ../protos entry").path();
        if path.extension().and_then(|ext| ext.to_str()) == Some("proto") {
            println!("cargo:rerun-if-changed={}", path.display());
        }
    }

    // The internal services (`internal_protos/`) -- deliberately not part of `../protos`, so they never reach
    // the generated docs or the frontend clients. Generated Rust is committed, like `src/protos`.
    let _ = fs::create_dir("./src/internal_protos");
    tonic_prost_build::configure()
        .build_server(true)
        .build_client(true)
        .out_dir("./src/internal_protos")
        .compile_protos(&["internal_protos/rellm_internal.proto"], &["internal_protos"])
        .unwrap_or_else(|e| panic!("internal protobuf compile error: {}", e));
    println!("cargo:rerun-if-changed=internal_protos/rellm_internal.proto");
}
