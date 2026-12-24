# Rellm

[Rellm](https://github.com/JonLatane/rellm) is a federated, open source, community-scale social network: posts, events, groups, messages and media, on a server you own. This image is the whole server: the website, the gRPC API and the background jobs. It needs a PostgreSQL database and S3-compatible object storage.

- **Try one:** [jonline.io](https://jonline.io), [bullcity.social](https://bullcity.social), [oakcity.social](https://oakcity.social)
- **Source and issues:** [github.com/JonLatane/rellm](https://github.com/JonLatane/rellm)
- **API:** [protocol documentation](https://github.com/JonLatane/rellm/blob/main/docs/protocol.md)

## Tags

- `latest`: the latest release. Fine for a quick look, but name a version for a server you keep: starting a newer one updates its database for good.
- `0.5.555`: a version. It moves to the newest build of that version.
- `0.5.555-<date>-<commit>`: one exact build, which never changes. Best for production.

See [all tags](https://hub.docker.com/r/jonlatane/rellm/tags). Images are `linux/amd64` only. On an Apple Silicon Mac, Docker runs them under emulation; the [Homebrew package](https://github.com/JonLatane/rellm#macos-install-and-run-via-homebrew) is native and faster.

## Quick start with Docker Compose

This runs everything on one machine: Rellm, PostgreSQL, and [Silo](https://hub.docker.com/r/pgsty/silo) for object storage.

**1. Make a folder, with a settings file and random passwords in it:**

```bash
mkdir rellm && cd rellm
cat > .env <<END
RELLM_VERSION=0.5.555
DB_PASSWORD=$(openssl rand -hex 24)
STORAGE_PASSWORD=$(openssl rand -hex 24)
END
```

Run this only once. The passwords are stored with your data the first time it starts, so replacing `.env` later locks Rellm out of it.

**2. Save this in the same folder as `docker-compose.yml`:**

```yaml
x-rellm: &rellm
  image: jonlatane/rellm:${RELLM_VERSION}
  platform: linux/amd64
  restart: unless-stopped
  depends_on:
    postgres:
      condition: service_healthy
    storage:
      condition: service_started
  environment: &rellm-environment
    DATABASE_URL: postgres://rellm:${DB_PASSWORD}@postgres/rellm
    OBJECT_STORAGE_ENDPOINT: http://storage:9000
    OBJECT_STORAGE_REGION: ""
    OBJECT_STORAGE_BUCKET: rellm
    OBJECT_STORAGE_ACCESS_KEY: rellm
    OBJECT_STORAGE_SECRET_KEY: ${STORAGE_PASSWORD}

services:
  # The website and API
  server:
    <<: *rellm
    ports:
      - "80:80"

  # Background jobs: resizing media, syncing calendars, cleaning up...
  jobs:
    <<: *rellm
    entrypoint: ["bash", "/opt/background_jobs.sh"]

  # Optional: preview images for links in posts. Delete this service to go without.
  previews:
    <<: *rellm
    image: jonlatane/rellm_preview_generator:${RELLM_VERSION}

  postgres:
    image: postgres:17-alpine
    restart: unless-stopped
    environment:
      POSTGRES_USER: rellm
      POSTGRES_PASSWORD: ${DB_PASSWORD}
      POSTGRES_DB: rellm
    volumes:
      - postgres:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U rellm -d rellm"]
      interval: 3s
      retries: 20

  # Photos, videos and other files
  storage:
    image: pgsty/silo:latest
    restart: unless-stopped
    command: server /data
    environment:
      # Silo keeps these variable names for compatibility.
      MINIO_ROOT_USER: rellm
      MINIO_ROOT_PASSWORD: ${STORAGE_PASSWORD}
    volumes:
      - storage:/data

volumes:
  postgres:
  storage:
```

**3. Start it:**

```bash
docker compose up -d
```

**4. Open [http://localhost](http://localhost)** and create an account. Then make yourself an admin, with your own username in place of `my_username`:

```bash
docker compose exec server /opt/set_permission my_username admin on
```

Reload the page. The server's settings are now yours to change.

### Everyday commands

| To | Run |
| --- | --- |
| See the logs | `docker compose logs -f server` |
| Stop, keeping your data | `docker compose down` |
| Start again | `docker compose up -d` |
| Back up the database | `docker compose exec -T postgres pg_dump -U rellm rellm > rellm.sql` |

**`docker compose down -v` deletes all your data**, database and media alike. The database backup doesn't include media, which is in the `storage` volume.

### Upgrading

1. Back up the database (above).
2. Change `RELLM_VERSION` in `.env`.
3. Run:

```bash
docker compose pull && docker compose up -d
```

The server updates the database by itself when it starts. Going back to an older version doesn't undo that, so an older server may not work afterwards.

## Going online with HTTPS

Rellm serves HTTPS itself. Put your certificate (full chain) and key in a `tls` folder next to `docker-compose.yml`, as `tls.crt` and `tls.key`, and replace the `server` service with:

```yaml
  server:
    <<: *rellm
    ports:
      - "80:80"
      - "443:443"
    environment:
      <<: *rellm-environment
      TLS_CERT_FILE: /etc/rellm/tls/tls.crt
      TLS_KEY_FILE: /etc/rellm/tls/tls.key
    volumes:
      - ./tls:/etc/rellm/tls:ro
```

Then run `docker compose up -d`. When you renew the certificate, replace the two files: Rellm picks them up within 30 seconds, without a restart.

## Kubernetes

Rellm's own deployment commands set up the server, database, storage, certificates and a shared Traefik ingress. They come with the [Homebrew and Linux packages](https://github.com/JonLatane/rellm#readme):

```bash
rellm deploy create_backend_data create_external_backend -n my_namespace
```

See the [deployment guide](https://github.com/JonLatane/rellm/blob/main/deploys/README.md).

## Ports

The website and the gRPC API (native gRPC and gRPC-Web, with reflection) share the same ports.

| Port | Without a certificate | With a certificate |
| --- | --- | --- |
| `443` | Closed | Website and API, over HTTPS |
| `80` | Website and API, unencrypted | Redirects to 443 |
| `8000` | Website and API, unencrypted | The same: always unencrypted |
| `27705` | Internal mail delivery | Internal mail delivery |

- **Don't publish `8000` to the internet.** It is there to get in when something is wrong with your certificate. To turn it off, add `command: ["--no-port-8000"]` to the `server` service.
- **Never publish `27705`.** It is only for a mail server on the same private network, and `--no-internal-server` turns it off.
- Don't use `docker run -P`: it publishes every port the image mentions, about a thousand of them. Name the ones you want.

Versions before 0.5.555 served gRPC on a port of its own, `27707`. Nothing listens there now.

## Environment variables

### Required

| Variable | What it is |
| --- | --- |
| `DATABASE_URL` | PostgreSQL address with credentials, such as `postgres://user:password@host/database`. The user must own the database, since Rellm creates and updates its tables. |
| `OBJECT_STORAGE_ENDPOINT` | Address of the S3-compatible storage, such as `http://storage:9000` |
| `OBJECT_STORAGE_REGION` | Its region. Must be set, but can be empty for Silo. |
| `OBJECT_STORAGE_BUCKET` | Bucket name. Created if it doesn't exist. |
| `OBJECT_STORAGE_ACCESS_KEY`, `OBJECT_STORAGE_SECRET_KEY` | Storage credentials |

### HTTPS

| Variable | What it is |
| --- | --- |
| `TLS_CERT_FILE`, `TLS_KEY_FILE` | Paths to PEM files, re-read when they change. Recommended. |
| `TLS_CERT`, `TLS_KEY` | The PEM contents themselves, read once at startup |
| `TLS_RELOAD_INTERVAL_SECS` | How often to look at the files (default `30`) |
| `CA_CERT` | Advanced: a CA certificate (PEM). gRPC calls on 443 then need a client certificate from that CA. The website stays open. |

### Optional

| Variable | What it is |
| --- | --- |
| `RELLM_EMBEDDING_SERVICE_URL`, `RELLM_EMBEDDING_SERVICE_SECRET` | Semantic search, from the [`rellm_embeddings`](https://hub.docker.com/r/jonlatane/rellm_embeddings) image. Without them, search is plain full-text. |
| `RELLM_VECTOR_SERVICE_URL`, `RELLM_VECTOR_SERVICE_SECRET` | An optional vector index for large sites, from the same image |
| `RELLM_BIND_ADDRESS` | Address to listen on (default `0.0.0.0`) |

Push notification and app link variables are described in [`.env-example`](https://github.com/JonLatane/rellm/blob/main/backend/.env-example). An admin can also set push notification keys on the website.

## Tools in the image

Open a shell with `docker compose exec server bash`. The image is Debian, so `apt-get update && apt-get install <package>` works (until the container is replaced). It has `psql`, `curl`, ImageMagick, `ffmpeg` and `grpcurl`.

| Command | What it does |
| --- | --- |
| `/opt/set_permission <username> <permission> on` | Gives a permission, such as `admin` (`off` takes it away). See [the list](https://github.com/JonLatane/rellm/blob/main/docs/protocol.md#rellm-Permission). |
| `/opt/grpcurl -plaintext localhost:8000 list` | Lists the server's gRPC services |
| `/opt/grpcurl jonline.io:443 list` | The same for any other Rellm server, on 0.5.555 or later |
| `psql "$DATABASE_URL"` | Opens the database |
| `/opt/delete_link_preview_images` | Discards all link previews, so the preview generator makes them again |
| `/opt/to_db_id <id>`, `/opt/to_proto_id <id>` | Converts between the IDs in web addresses and in the database |
| `/opt/background_jobs.sh` | Runs all the background jobs on a schedule, as the `jobs` service above does |

## Related images

- [`rellm_preview_generator`](https://hub.docker.com/r/jonlatane/rellm_preview_generator): preview images for links in posts
- [`rellm_embeddings`](https://hub.docker.com/r/jonlatane/rellm_embeddings): semantic search

Use the same version of all three. Rellm was previously called Jonline (`jonlatane/jonline`). That image is no longer updated.

## License

[AGPL-3.0](https://github.com/JonLatane/rellm/blob/main/LICENSE.md)
