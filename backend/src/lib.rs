use std::env;

#[macro_use]
extern crate diesel;
extern crate bcrypt;
extern crate bs58;
extern crate diesel_migrations;
extern crate dotenvy;
extern crate futures;
extern crate itertools;
extern crate ring;
extern crate serde;
extern crate serde_json;
extern crate tonic_web;
extern crate uuid;
#[macro_use]
extern crate lazy_static;
extern crate awscreds;
// extern crate awsregion;
extern crate bytes;
extern crate env_logger;
extern crate http;
extern crate log;
extern crate percent_encoding;
extern crate s3;
extern crate tempfile;
extern crate tokio_stream;

pub mod auth;
pub mod critical;
pub mod db_connection;
pub mod failures;
/// Only the `bin` tools use it, so `main.rs` has no copy.
pub mod jobs;
pub mod rellm_service;
pub mod logic;
pub mod marshaling;
pub mod object_storage_connection;
pub mod models;
pub mod internal_protos;
pub mod protos;
pub mod rpcs;
pub mod schema;
pub mod servers;
pub mod web;
pub mod web_push;

pub use marshaling::*;

#[cfg(test)]
mod tests;

pub fn report_error<E: 'static>(err: E)
where
    E: std::error::Error,
    E: Send + Sync,
{
    let mut stack = String::from("\n");
    if let Some(cause) = err.source() {
        for (i, e) in std::iter::successors(Some(cause), |e| e.source()).enumerate() {
            stack.push_str(&format!("   {}: {}\n", i, crate::logic::log_redaction::scrub_text(&e.to_string())));
        }
    }
    log::error!("[ERROR] {}\nCaused by: {}", crate::logic::log_redaction::safe_error(&err), stack);
}

pub fn env_var(name: &str) -> Option<String> {
    env::var(name).ok().filter(|s| !s.is_empty())
}

/// The IP address every listener (tonic gRPC, the public and internal Rocket instances) binds to:
/// `RELLM_BIND_ADDRESS`, default `0.0.0.0`. Setting it lets several servers share the standard ports on one
/// machine by each taking its own loopback address (`127.0.0.1`, `127.0.0.2`, ...) -- how the multi-server
/// end-to-end test (`e2e/`) runs two servers side by side without any client-side port configuration.
pub fn bind_address() -> String {
    env_var("RELLM_BIND_ADDRESS").unwrap_or_else(|| "0.0.0.0".to_string())
}

/// Idempotent: reqwest and tonic both require a process-wide rustls `CryptoProvider` to be
/// installed (they're built with `rustls-no-provider`/`tls-aws-lc` rather than a TLS backend that
/// installs one for us), so every entry point -- `main`s and the test harness alike -- must be
/// able to call this safely, including more than once from the same process.
///
/// The provider is aws-lc-rs for its hybrid post-quantum key exchange (X25519MLKEM768), which `ring` lacks: without it,
/// recorded traffic could be decrypted once a large enough quantum computer exists. The public HTTPS listener
/// (`servers::front`) uses it too.
pub fn init_crypto() {
    static INIT: std::sync::Once = std::sync::Once::new();
    INIT.call_once(|| {
        rustls::crypto::aws_lc_rs::default_provider()
            .install_default()
            .expect("Failed to install rustls crypto provider");
    });
}

/// Designed to be called from the main function of a service.
pub fn init_service_logging() {
    let mut logger = env_logger::builder();
    logger
        .target(env_logger::Target::Stdout)
        .filter_level(log::LevelFilter::Info)
        .parse_env("RUST_LOG");
    failures::RecordingLogger(logger.build()).install();
    failures::start(None);
}

/// Set (by `background_jobs.sh` / `preview_generator_job.sh`) to a job's name to make
/// [`init_bin_logging`] format that bin's logs like the server's, tagged with the job name.
pub const JOB_NAME_ENV_VAR: &str = "RELLM_LOG_JOB_NAME";

/// Designed to be called from the main function of a bin command.
///
/// By default writes to STDOUT with *no* timestamp or level, because several bins are CLI tools
/// whose result is printed through `log::info!` (`to_proto_id`, `to_db_id`, ...), and that output
/// has to stay bare enough to copy or parse.
///
/// When [`JOB_NAME_ENV_VAR`] is set (the periodic job wrappers do this), logs instead look like
/// the server's -- `[2026-10-05T12:00:00Z INFO  delete_expired_tokens] message` -- with the level
/// in color. See [`init_job_logging`].
pub fn init_bin_logging() {
    match env::var(JOB_NAME_ENV_VAR) {
        Ok(job_name) if !job_name.is_empty() => init_job_logging(job_name),
        _ => init_plain_bin_logging(),
    }
    failures::start(Some(&binary_name()));
}

/// This process's binary, without the architecture the Linux release adds to its name (`background_jobs.sh`).
fn binary_name() -> String {
    let path = env::args_os().next().map(std::path::PathBuf::from).unwrap_or_default();
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    name.trim_end_matches("-amd64").trim_end_matches("-arm64").to_string()
}

/// `[<UTC timestamp> <LEVEL, padded to 5> <job_name>] <message>`, with the level colored the way
/// `env_logger`'s own default format colors it. Color is forced on (job output is piped, so
/// `env_logger`'s terminal detection would always turn it off) unless `NO_COLOR` is set.
fn init_job_logging(job_name: String) {
    use std::io::Write;

    let write_style = match env::var_os("NO_COLOR") {
        Some(no_color) if !no_color.is_empty() => env_logger::WriteStyle::Never,
        _ => env_logger::WriteStyle::Always,
    };
    let mut logger = env_logger::builder();
    logger
        .target(env_logger::Target::Stdout)
        .filter_level(log::LevelFilter::Info)
        .write_style(write_style)
        .format(move |buf, record| {
            let timestamp = buf.timestamp_seconds();
            let level_style = buf.default_level_style(record.level());
            writeln!(
                buf,
                "[{timestamp} {level_style}{level:<5}{level_style:#} {job_name}] {args}",
                level = record.level(),
                args = record.args(),
            )
        })
        .parse_env("RUST_LOG");
    failures::RecordingLogger(logger.build()).install();
}

/// Writes to STDOUT without timestamps.
fn init_plain_bin_logging() {
    let mut logger = env_logger::builder();
    logger
        .target(env_logger::Target::Stdout)
        .filter_level(log::LevelFilter::Info)
        .format_level(false)
        .format_target(false)
        .format_module_path(false)
        .format_indent(None)
        .format_timestamp(None)
        .parse_env("RUST_LOG");
    failures::RecordingLogger(logger.build()).install();
}
