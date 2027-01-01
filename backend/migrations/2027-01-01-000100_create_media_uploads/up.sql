-- Uploads sent in chunks (`POST /media/uploads`, `web::media_uploads`), each an object storage multipart upload in the making.
-- A row stays a few hours after its upload is finished, so that a client whose connection dropped can ask again and be given the same
-- media; `delete_unowned_media` sweeps finished, abandoned and ownerless ones.
CREATE TABLE media_uploads (
  id VARCHAR PRIMARY KEY,
  -- NULL once the user is deleted: what was uploaded so far still has to be cleared out of object storage.
  user_id BIGINT NULL REFERENCES users(id) ON DELETE SET NULL,
  object_storage_path VARCHAR NOT NULL,
  object_storage_upload_id VARCHAR NOT NULL,
  file_name VARCHAR NOT NULL,
  content_type VARCHAR NOT NULL,
  total_bytes BIGINT NOT NULL,
  chunk_bytes BIGINT NOT NULL,
  -- Set while a request is putting the chunks together (or the sweep is clearing them out), so that only one does.
  claimed_at TIMESTAMP NULL,
  -- The finished upload's media. Not a foreign key: a deleted item must not make its upload look unfinished.
  media_id BIGINT NULL,
  -- The client's own name for the upload, the same each time it asks to start it: one whose first answer was lost isn't started twice.
  start_key VARCHAR NULL,
  created_at TIMESTAMP NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_media_uploads_user ON media_uploads(user_id);
CREATE UNIQUE INDEX idx_media_uploads_start_key ON media_uploads(user_id, start_key);
CREATE INDEX idx_media_uploads_updated_at ON media_uploads(updated_at);

-- The chunks received. The ETag is object storage's, which it wants back when the upload is put together.
CREATE TABLE media_upload_chunks (
  upload_id VARCHAR NOT NULL REFERENCES media_uploads(id) ON DELETE CASCADE,
  chunk_number INTEGER NOT NULL,
  etag VARCHAR NOT NULL,
  PRIMARY KEY (upload_id, chunk_number)
);
