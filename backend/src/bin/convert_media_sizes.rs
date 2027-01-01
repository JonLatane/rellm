use rellm::logic::{FFmpeg, ImageMagick};
use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::convert_media_sizes`.
#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Converting Media sizes...");

    let imagemagick = ImageMagick::detect();
    if imagemagick.is_none() {
        log::error!(
            "ImageMagick not found on $PATH (tried 'magick', and 'convert'+'identify'). \
             Install it to enable automatic image size conversion; skipping images this run."
        );
    }
    let ffmpeg = FFmpeg::detect();
    if ffmpeg.is_none() {
        log::error!(
            "ffmpeg not found on $PATH (tried 'ffmpeg' and 'ffprobe'). \
             Install it to enable automatic video size conversion; skipping videos this run."
        );
    }
    if imagemagick.is_none() && ffmpeg.is_none() {
        log::error!("Neither ImageMagick nor ffmpeg found on $PATH; skipping this run entirely.");
        std::process::exit(1);
    }

    log::info!("Connecting to DB...");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::convert_media_sizes::run(imagemagick.as_ref(), ffmpeg.as_ref(), &mut conn).await;
}
