//! Specs for `logic::media::media_conversion` and the jobs around it, with real files, the real tools and the test bucket.
//! Those that need ImageMagick or FFmpeg are skipped where it isn't installed.

use std::path::PathBuf;
use std::process::Command;

use diesel::prelude::*;
use serde_json::json;
use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::jobs;
use crate::logic::*;
use crate::models::{get_media, Media, MediaSize};
use crate::protos::MediaConversion;
use crate::schema::{media, posts, users};
use crate::tests::factories::*;

use MediaConversion::*;

/// A directory of the test's own, gone when it is over.
struct Scratch(PathBuf);

impl Scratch {
    fn new() -> Self {
        let dir = std::env::temp_dir().join(format!("media-spec-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        Scratch(dir)
    }

    /// The file `name` as `program` makes it (`name` comes last).
    fn make(&self, program: &str, args: &[&str], name: &str) -> Vec<u8> {
        let path = self.0.join(name);
        let made = Command::new(program).current_dir(&self.0).args(args).arg(&path).output().unwrap();
        assert!(made.status.success(), "{}", String::from_utf8_lossy(&made.stderr));
        std::fs::read(path).unwrap()
    }

    fn ffmpeg(&self, args: &[&str], name: &str) -> Vec<u8> {
        self.make("ffmpeg", &[&["-y", "-nostdin", "-v", "error"], args].concat(), name)
    }

    /// What ffprobe says of `entries` in `bytes`, a value a line.
    fn probe(&self, entries: &str, bytes: &[u8]) -> Vec<String> {
        let path = self.0.join("probed");
        std::fs::write(&path, bytes).unwrap();
        let output = Command::new("ffprobe")
            .args(["-v", "error", "-show_entries", entries, "-of", "default=nw=1:nk=1"])
            .arg(path)
            .output()
            .unwrap();
        String::from_utf8(output.stdout).unwrap().lines().map(str::to_string).collect()
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn magick() -> Option<&'static str> {
    ImageMagick::detect()?;
    Some(if Command::new("magick").arg("-version").output().is_ok() { "magick" } else { "convert" })
}

fn upload(conn: &mut PgPooledConnection, username: &str, content_type: &'static str, metadata: serde_json::Value, bytes: &[u8]) -> Media {
    let owner = match users::table.filter(users::username.eq(username)).select(crate::models::USER_COLUMNS).first(conn).optional().unwrap() {
        Some(owner) => owner,
        None => {
            crate::tests::server::configure(conn, |_| {}); // (where the server's total is kept)
            create_user(conn, username)
        }
    };
    let item = create_media_with_opts(conn, Some(&owner), MediaOpts { content_type, metadata, ..Default::default() });
    let mut original = item.original().unwrap();
    original.size_bytes = bytes.len() as i64;
    put(&original.object_storage_path, bytes);
    set_media_sizes(conn, &item, vec![original])
}

fn put(path: &str, bytes: &[u8]) {
    let bucket = test_bucket();
    bucket.block_on(bucket.bucket.put_object(path, bytes)).unwrap();
}

fn stored(size: &MediaSize) -> Vec<u8> {
    let bucket = test_bucket();
    bucket.block_on(bucket.bucket.get_object(&size.object_storage_path)).unwrap().as_slice().to_vec()
}

fn convert(conn: &mut PgPooledConnection, item: &Media, dir: &Scratch) -> anyhow::Result<Media> {
    let bucket = test_bucket();
    let (imagemagick, ffmpeg) = (ImageMagick::detect(), FFmpeg::detect());
    bucket.block_on(convert_media(item, imagemagick.as_ref(), ffmpeg.as_ref(), bucket.bucket, &dir.0, conn))?;
    Ok(get_media(item.id, conn).unwrap())
}

fn kinds(item: &Media) -> Vec<MediaConversion> {
    item.sizes().iter().map(|s| s.conversion()).collect()
}

fn size(item: &Media, kind: MediaConversion) -> MediaSize {
    item.sizes().into_iter().find(|s| s.conversion() == kind).unwrap_or_else(|| panic!("no {kind:?}"))
}

/// What the owner's files are counted as taking up.
fn counted(conn: &mut PgPooledConnection, item: &Media) -> i64 {
    users::table.find(item.user_id.unwrap()).select(users::media_storage_bytes_used).first(conn).unwrap()
}

fn total(item: &Media) -> i64 {
    item.sizes().iter().map(|s| s.size_bytes).sum()
}

#[test]
fn a_photo_gets_the_smaller_copies_it_is_larger_than() {
    let Some(magick) = magick() else { return };
    let (mut conn, dir) = (test_conn(), Scratch::new());
    conn.test_transaction::<_, Status, _>(|conn| {
        // Stored on its side, as a phone does.
        let mut photo = dir.make(magick, &["-size", "900x450", "gradient:red-blue"], "photo.jpg");
        let quarter_turn = b"\xff\xe1\x00\x22Exif\0\0II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0";
        photo.splice(2..2, quarter_turn.iter().copied());
        let item = upload(conn, "mct_photo", "image/jpeg", json!({}), &photo);
        let done = convert(conn, &item, &dir).unwrap();
        assert!(done.processed);
        assert_eq!(kinds(&done), [Original, Small, Medium], "no large copy of a photo that isn't");
        for size in done.sizes() {
            let bytes = stored(&size);
            assert_eq!((size.size_bytes, size.content_type.as_str()), (bytes.len() as i64, "image/jpeg"));
            if size.conversion() != Original {
                let path = dir.0.join("copy.jpg");
                std::fs::write(&path, &bytes).unwrap();
                let shape = Command::new(magick).arg(&path).args(["-format", "%w %h", "info:"]).output().unwrap();
                let shape: Vec<f32> = String::from_utf8(shape.stdout).unwrap().split(' ').map(|n| n.parse().unwrap()).collect();
                assert_eq!(shape[1], if size.conversion() == Small { 320.0 } else { 800.0 });
                assert!((shape[0] / shape[1] - 0.5).abs() < 0.01, "upright: {shape:?}");
            }
            assert!((size.aspect_ratio.unwrap() - 0.5).abs() < 0.01);
        }
        assert_eq!(counted(conn, &done), total(&done));

        // Made again, the new copies take the old ones' place.
        let old = size(&done, Small);
        let again = convert(conn, &done, &dir).unwrap();
        assert_eq!(kinds(&again), kinds(&done));
        assert_ne!(size(&again, Small).object_storage_path, old.object_storage_path, "a new address, for caches' sake");
        assert!(!test_bucket().object_exists(&old.object_storage_path));
        assert_eq!(counted(conn, &again), total(&again));
        Ok(())
    });
}

#[test]
fn what_cannot_be_converted_is_left_to_try_again() {
    let (mut conn, dir, bucket) = (test_conn(), Scratch::new(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        for (content_type, tool) in [("image/png", "ImageMagick"), ("video/mp4", "ffmpeg"), ("audio/mpeg", "ffmpeg")] {
            let item = upload(conn, "mct_broken", content_type, json!({}), b"not really");
            let error = bucket.block_on(convert_media(&item, None, None, bucket.bucket, &dir.0, conn)).unwrap_err();
            assert!(error.to_string().starts_with(tool), "{error}");
            if (ImageMagick::detect().is_some() && tool == "ImageMagick") || (FFmpeg::detect().is_some() && tool == "ffmpeg") {
                assert!(convert(conn, &item, &dir).is_err(), "{content_type}");
            }
            let item = get_media(item.id, conn).unwrap();
            assert_eq!((item.processed, kinds(&item)), (false, vec![Original]));
        }
        Ok(())
    });
}

#[test]
fn only_what_can_be_converted_and_has_not_been_is_pending() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let mut item = |content_type| create_media_with_opts(conn, None, MediaOpts { content_type, ..Default::default() }).id;
        let (first, _pdf, done, second) = (item("image/png"), item("application/pdf"), item("image/jpeg"), item("audio/flac"));
        diesel::update(media::table.find(done)).set(media::processed.eq(true)).execute(conn).unwrap();
        let pending = |conn: &mut PgPooledConnection, limit| media_pending_conversion(conn, limit).unwrap().iter().map(|m| m.id).collect::<Vec<_>>();
        assert_eq!(pending(conn, 10), [first, second]);
        assert_eq!(pending(conn, 1), [first]);
        Ok(())
    });
}

#[test]
fn a_video_gets_copies_posters_and_a_preview() {
    if FFmpeg::detect().is_none() {
        return;
    }
    let (mut conn, dir) = (test_conn(), Scratch::new());
    conn.test_transaction::<_, Status, _>(|conn| {
        let make = ["-f", "lavfi", "-i", "testsrc=size=480x240:rate=10:duration=2", "-f", "lavfi", "-i", "sine=duration=2", "-pix_fmt", "yuv420p", "-metadata", "title=Skate Day", "-metadata", "artist=Ann"];
        let video = dir.ffmpeg(&[&make[..], &["-c:v", "libx264", "-preset", "ultrafast"]].concat(), "made.mov");
        let preview = json!({"unlicensed_preview_start_ms": 500, "unlicensed_preview_end_ms": 1500, "artist": "The Owner"});
        let item = upload(conn, "mct_video", "video/quicktime", preview, &video);
        let done = convert(conn, &item, &dir).unwrap();
        assert_eq!(kinds(&done), [Original, Small, VideoPreviewThumbnailSmall, VideoPreviewThumbnailMedium, VideoPreviewThumbnailLarge, UnlicensedPreviewMedium]);

        let small = size(&done, Small);
        assert_eq!(small.content_type, "video/mp4", "Chrome doesn't play QuickTime in a page");
        let bytes = stored(&small);
        assert_eq!(dir.probe("stream=codec_name,width,height", &bytes), ["h264", "320", "160", "aac"]);
        assert_eq!(dir.probe("format_tags=title,artist", &bytes), ["Skate Day", "The Owner"]);
        let metadata = done.metadata();
        assert_eq!(metadata.artist.as_deref(), Some("The Owner"), "the file's tags only fill what is blank");

        let poster = size(&done, VideoPreviewThumbnailLarge);
        assert_eq!((poster.content_type.as_str(), poster.aspect_ratio), ("image/jpeg", Some(2.0)));
        assert_eq!(dir.probe("stream=width,height", &stored(&poster)), ["480", "240"], "never enlarged");

        let cut = stored(&size(&done, UnlicensedPreviewMedium));
        let length: f64 = dir.probe("format=duration", &cut)[0].parse().unwrap();
        assert!((length - 1.0).abs() < 0.2, "{length}");
        assert!(dir.probe("format_tags=title", &cut)[0].starts_with("[Preview]"));
        assert_eq!(counted(conn, &done), total(&done));

        // WebM stays WebM; a video filmed upright is stored on its side; a preview that would start after the end isn't made.
        let webm = dir.ffmpeg(&["-f", "lavfi", "-i", "testsrc=size=400x200:rate=5:duration=1", "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8"], "made.webm");
        let item = upload(conn, "mct_video", "video/webm", json!({"unlicensed_preview_start_ms": 5000}), &webm);
        let done = convert(conn, &item, &dir).unwrap();
        assert!(!kinds(&done).contains(&UnlicensedPreviewMedium));
        assert_eq!(size(&done, Small).content_type, "video/webm");
        let sideways = dir.ffmpeg(&["-display_rotation", "90", "-i", "made.mov", "-t", "0.5", "-c", "copy"], "turned.mp4");
        let item = upload(conn, "mct_video", "video/mp4", json!({}), &sideways);
        assert_eq!(size(&convert(conn, &item, &dir).unwrap(), Original).aspect_ratio, Some(0.5));
        Ok(())
    });
}

#[test]
fn a_track_gets_compressed_copies_cover_art_and_waveforms() {
    if FFmpeg::detect().is_none() {
        return;
    }
    let (mut conn, dir) = (test_conn(), Scratch::new());
    conn.test_transaction::<_, Status, _>(|conn| {
        dir.ffmpeg(&["-f", "lavfi", "-i", "color=red:size=400x400", "-frames:v", "1"], "cover.jpg");
        let tags = ["-metadata", "title=Night Drive", "-metadata", "artist=Ann", "-metadata", "album=Roads", "-metadata", "TBPM=92", "-metadata", "TKEY=Am"];
        let sound = ["-f", "lavfi", "-i", "sine=duration=3", "-i", "cover.jpg", "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic"];
        let track = dir.ffmpeg(&[&sound[..], &tags, &["-b:a", "128k"]].concat(), "track.mp3");
        let item = upload(conn, "mct_audio", "audio/mpeg", json!({}), &track);
        let filename = item.original().unwrap().object_storage_path.rsplit('/').next().unwrap().to_string();
        let item = diesel::update(media::table.find(item.id)).set(media::name.eq(filename)).get_result::<Media>(conn).unwrap();
        let done = convert(conn, &item, &dir).unwrap();

        let made = kinds(&done);
        assert!(made.contains(&Small) && !made.contains(&Large), "nothing at a higher bitrate than the original: {made:?}");
        for kind in [AudioCoverArtSmall, AudioCoverArtLarge, AudioPreviewThumbnailSmall, AudioPreviewThumbnailLarge, UnlicensedPreviewMedium] {
            assert!(made.contains(&kind), "{kind:?}");
        }
        let small = stored(&size(&done, Small));
        assert_eq!(dir.probe("stream=codec_name", &small), ["aac"]);
        assert_eq!(dir.probe("stream=width,height", &stored(&size(&done, AudioCoverArtSmall))), ["320", "320"]);
        assert_eq!(dir.probe("stream=codec_name,width,height", &stored(&size(&done, AudioPreviewThumbnailSmall))), ["png", "320", "320"]);
        assert_eq!(size(&done, UnlicensedPreviewMedium).content_type, "audio/mpeg");
        let metadata = done.metadata();
        assert_eq!((metadata.artist.as_deref(), metadata.album.as_deref(), metadata.start_bpm), (Some("Ann"), Some("Roads"), Some(92.0)));
        assert_eq!(counted(conn, &done), total(&done));

        // Renamed: the copies' tags are written again, the sound isn't.
        let mut edited = metadata.clone();
        edited.retag_only = true;
        let edited = diesel::update(media::table.find(item.id))
            .set((media::name.eq("Day Drive"), media::processed.eq(false), media::metadata.eq(serde_json::to_value(&edited).unwrap())))
            .get_result::<Media>(conn)
            .unwrap();
        let retagged = convert(conn, &edited, &dir).unwrap();
        assert_eq!((retagged.processed, retagged.metadata().retag_only, kinds(&retagged)), (true, false, kinds(&done)));
        assert_eq!(dir.probe("format_tags=title", &stored(&size(&retagged, Small))), ["Day Drive"]);
        assert!(dir.probe("format_tags=title", &stored(&size(&retagged, UnlicensedPreviewMedium)))[0].contains("Day Drive"));
        assert_eq!(size(&retagged, AudioCoverArtSmall).object_storage_path, size(&done, AudioCoverArtSmall).object_storage_path);
        assert_eq!(size(&retagged, Original).size_bytes, track.len() as i64);
        assert!(!test_bucket().object_exists(&size(&done, Small).object_storage_path));
        assert_eq!(counted(conn, &retagged), total(&retagged));

        // Edited again while that was going on: what was made from the older name is dropped.
        diesel::update(media::table.find(item.id)).set(media::name.eq("Dusk")).execute(conn).unwrap();
        let stale = Media { name: Some("Day Drive".to_string()), metadata: edited.metadata.clone(), ..retagged.clone() };
        let after = convert(conn, &stale, &dir).unwrap();
        assert_eq!((after.name.as_deref(), after.sizes), (Some("Dusk"), retagged.sizes.clone()));

        // A copy that is gone can't be tagged again, so all of them are made again.
        let gone = size(&retagged, Small).object_storage_path;
        let bucket = test_bucket();
        bucket.block_on(bucket.bucket.delete_object(&gone)).unwrap();
        let remade = convert(conn, &Media { metadata: edited.metadata, name: Some("Dusk".to_string()), ..retagged }, &dir).unwrap();
        assert_eq!(kinds(&remade), made);
        assert_eq!(dir.probe("format_tags=title", &stored(&size(&remade, Small))), ["Dusk"]);
        assert!(!remade.metadata().retag_only);
        Ok(())
    });
}

#[test]
fn copies_of_an_older_kind_are_dropped_to_be_made_again() {
    let (mut conn, bucket) = (test_conn(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        let mut with_copies = |content_type: &'static str, original_there: bool| {
            let item = upload(conn, "mct_strip", content_type, json!({}), b"original");
            let original = item.original().unwrap();
            if !original_there {
                bucket.block_on(bucket.bucket.delete_object(&original.object_storage_path)).unwrap();
            }
            let copy = |kind: MediaConversion, content_type: &str| {
                let path = format!("{}-{}", original.object_storage_path, kind as i32);
                put(&path, b"copy");
                MediaSize { conversion: kind as i32, object_storage_path: path, content_type: content_type.to_string(), size_bytes: 4, aspect_ratio: None }
            };
            let sizes = vec![original.clone(), copy(Small, content_type), copy(VideoPreviewThumbnailSmall, "image/jpeg")];
            diesel::update(media::table.find(item.id)).set(media::processed.eq(true)).execute(conn).unwrap();
            set_media_sizes(conn, &item, sizes)
        };
        let (quicktime, lost, mp4) = (with_copies("video/quicktime", true), with_copies("video/quicktime", false), with_copies("video/mp4", true));
        let (track, lost_track) = (with_copies("audio/mpeg", true), with_copies("audio/mpeg", false));
        let state = |conn: &mut PgPooledConnection, item: &Media| {
            let item = get_media(item.id, conn).unwrap();
            (item.processed, kinds(&item))
        };
        let untouched = (true, vec![Original, Small, VideoPreviewThumbnailSmall]);

        assert_eq!(bucket.block_on(jobs::reencode_quicktime_media::run(conn, bucket.bucket)), (1, 1));
        assert_eq!(state(conn, &quicktime), (false, vec![Original, VideoPreviewThumbnailSmall]), "posters are fine as they are");
        assert!(!bucket.object_exists(&size(&quicktime, Small).object_storage_path));
        assert_eq!(state(conn, &lost), untouched, "there is nothing to make new ones from");
        assert_eq!(state(conn, &mp4), untouched);

        let all = MetadataBackfill { stored: false, calculated: false };
        let outcome = bucket.block_on(jobs::reconvert_audio_media::run(all, conn, bucket.bucket));
        assert_eq!((outcome.queued, outcome.updated, outcome.skipped), (1, 0, 1));
        assert_eq!(state(conn, &track), (false, vec![Original]));
        assert_eq!(state(conn, &lost_track), untouched);
        Ok(())
    });
}

#[test]
fn metadata_is_filled_in_without_making_the_copies_again() {
    if FFmpeg::detect().is_none() {
        return;
    }
    let (mut conn, dir, bucket) = (test_conn(), Scratch::new(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        let track = dir.ffmpeg(&["-f", "lavfi", "-i", "sine=duration=1", "-metadata", "artist=Ann"], "track.mp3");
        let tagged = upload(conn, "mct_fill", "audio/mpeg", json!({}), &track);
        upload(conn, "mct_fill", "audio/mpeg", json!({}), b"not a track");
        diesel::update(media::table).set(media::processed.eq(true)).execute(conn).unwrap();
        let mut run = || {
            let stored = MetadataBackfill { stored: true, calculated: false };
            let outcome = bucket.block_on(jobs::reconvert_audio_media::run(stored, conn, bucket.bucket));
            (outcome.queued, outcome.updated, outcome.skipped)
        };
        assert_eq!(run(), (0, 1, 1));
        assert_eq!(run(), (0, 0, 1), "nothing is left to fill in");
        let tagged = get_media(tagged.id, conn).unwrap();
        assert_eq!((tagged.processed, tagged.metadata().artist.as_deref()), (true, Some("Ann")));
        Ok(())
    });
}

#[test]
fn the_conversion_job_converts_what_it_has_the_tools_for() {
    let Some(magick) = magick() else { return };
    let (mut conn, dir, bucket) = (test_conn(), Scratch::new(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        let imagemagick = ImageMagick::detect();
        let mut run = |conn: &mut PgPooledConnection| bucket.block_on(jobs::convert_media_sizes::run(imagemagick.as_ref(), None, conn));
        assert_eq!(run(conn), 0);
        let picture = dir.make(magick, &["-size", "400x400", "xc:red"], "red.png");
        let image = upload(conn, "mct_job", "image/png", json!({}), &picture);
        let video = upload(conn, "mct_job", "video/mp4", json!({}), b"a video");
        assert_eq!(run(conn), 1);
        assert_eq!(kinds(&get_media(image.id, conn).unwrap()), [Original, Small]);
        assert!(!get_media(video.id, conn).unwrap().processed, "until there is ffmpeg");
        Ok(())
    });
}

#[test]
fn media_nobody_owns_is_deleted_everywhere() {
    let (mut conn, bucket) = (test_conn(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        let owned = upload(conn, "mct_owner", "image/png", json!({}), b"mine");
        let orphan = upload(conn, "mct_owner", "image/png", json!({}), b"nobody's");
        diesel::update(media::table.find(orphan.id)).set(media::user_id.eq(None::<i64>)).execute(conn).unwrap();
        let post = create_post(conn, None, PostOpts::default());
        diesel::update(posts::table.find(post.id)).set(posts::media.eq(vec![orphan.id, owned.id])).execute(conn).unwrap();
        bucket.block_on(delete_unowned_media(conn, bucket.bucket)).unwrap();
        assert_eq!(media::table.select(media::id).load::<i64>(conn).unwrap(), [owned.id]);
        assert_eq!(posts::table.find(post.id).select(posts::media).first::<Vec<Option<i64>>>(conn).unwrap(), [Some(owned.id)]);
        let there = |item: &Media| bucket.object_exists(&item.original().unwrap().object_storage_path);
        assert_eq!((there(&owned), there(&orphan)), (true, false));
        Ok(())
    });
}

/// (A missing object once kept this going round for ever.)
#[test]
fn sizes_never_counted_are_counted_once() {
    let bucket = test_bucket();
    let pool = crate::tests::server::rolled_back_pool();
    let mut conn = pool.get().unwrap();
    let there = upload(&mut conn, "mct_sizes", "image/png", json!({}), b"12345");
    let gone = upload(&mut conn, "mct_sizes", "image/png", json!({}), b"gone");
    bucket.block_on(bucket.bucket.delete_object(&gone.original().unwrap().object_storage_path)).unwrap();
    for item in [&gone, &there] {
        let original = MediaSize { size_bytes: 0, ..item.original().unwrap() };
        set_media_sizes(&mut conn, item, vec![original]);
    }
    drop(conn);
    bucket.block_on(run_media_size_backfill((*pool).clone(), std::sync::Arc::new(bucket.bucket.clone())));
    let mut conn = pool.get().unwrap();
    let mut bytes = |item: &Media| get_media(item.id, &mut conn).unwrap().original().unwrap().size_bytes;
    assert_eq!((bytes(&there), bytes(&gone)), (5, 0));
    assert_eq!(counted(&mut conn, &there), 5);
}
