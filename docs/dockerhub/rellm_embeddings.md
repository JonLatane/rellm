# Rellm Embeddings

An optional companion to the [Rellm server](https://hub.docker.com/r/jonlatane/rellm) that adds **semantic search**: finding posts, events, media and people by meaning, not just by matching words. Without it, Rellm uses plain full-text search.

It runs a small text embedding model on the CPU. No GPU or outside AI service is needed. It stores and logs none of the text sent to it.

The image holds two services:

| Service | Command | Port | Needed? |
| --- | --- | --- | --- |
| Embedding service | `/opt/embedding_service` (the default) | `8090` | Yes. One can serve any number of your Rellm sites. |
| Vector search service | `/opt/vector_search_service` | `8091` | No. It speeds up search on large sites, one per site. |

## Add it to the Docker Compose quick start

Start from the [server's quick start](https://hub.docker.com/r/jonlatane/rellm).

**1. Add a secret to `.env`** (run this once):

```bash
echo "EMBEDDING_SECRET=$(openssl rand -hex 24)" >> .env
```

**2. In `docker-compose.yml`, add these two lines to the end of the `environment: &rellm-environment` list**, so the server and the jobs both get them:

```yaml
    RELLM_EMBEDDING_SERVICE_URL: http://embeddings:8090
    RELLM_EMBEDDING_SERVICE_SECRET: ${EMBEDDING_SECRET}
```

**3. Add this under `services:`**

```yaml
  embeddings:
    image: jonlatane/rellm_embeddings:${RELLM_VERSION}
    platform: linux/amd64
    restart: unless-stopped
    environment:
      RELLM_EMBEDDING_SERVICE_SECRET: ${EMBEDDING_SECRET}
    volumes:
      - models:/models
```

**4. Add `models:` under the `volumes:` at the bottom of the file:**

```yaml
volumes:
  postgres:
  storage:
  models:
```

**5. Start it:**

```bash
docker compose up -d
```

The first start downloads the model (about 360 MB) into the `models` volume. Watch for `Embedding service listening` in its log:

```bash
docker compose logs -f embeddings
```

**6. Once you see that, restart the server**, so it connects right away. Otherwise it can take up to ten minutes to try again.

```bash
docker compose restart server
```

Existing content is indexed in the background, every five minutes, so results improve over the first few runs. To check it, search for something by meaning: "bakery" should find a post about fresh sourdough.

On Kubernetes, use `rellm deploy create_central_embedding`, then `rellm deploy create_backend_embedding -n my_namespace`. See the [semantic search guide](https://github.com/JonLatane/rellm/blob/main/deploys/k8s/SEMANTIC_SEARCH.md).

## Good to know

- **Never publish these ports to the internet.** They are for your own Rellm servers, on a private network. Private posts are sent to them, so only connect sites you run.
- **Memory:** allow 1 GB for the embedding service with the default model.
- **Use the same version as your server.** There is no `latest` tag. Images are `linux/amd64` only.
- If a service is down, search falls back to what still works, and to full-text search at worst.

## Environment variables

### Embedding service

| Variable | What it is |
| --- | --- |
| `RELLM_EMBEDDING_SERVICE_SECRET` | Required. A shared secret; the Rellm server needs the same one. |
| `RELLM_EMBEDDING_SERVICE_ADDR` | Where to listen (default `0.0.0.0:8090`) |
| `RELLM_EMBEDDING_SERVICE_MODEL` | Which model to run (default `harrier-oss-v1-270m-384`). Changing it re-indexes everything in the background. |
| `RELLM_EMBEDDING_THREADS` | CPU threads for indexing (default `2`) |
| `RELLM_EMBEDDING_QUERY_THREADS` | CPU threads for searches, on a second copy of the model (default `2`). `0` shares one copy and saves about 270 MB of memory. |
| `RELLM_EMBEDDING_CACHE_DIR` | Where the downloaded model is kept (default `/models`). Mount a volume there. |

### Vector search service

Set `entrypoint: ["/opt/vector_search_service"]` to run this one.

| Variable | What it is |
| --- | --- |
| `DATABASE_URL` | Required. The same database as the Rellm server. |
| `RELLM_VECTOR_SERVICE_SECRET` | Required. Another shared secret; the Rellm server needs the same one, along with `RELLM_VECTOR_SERVICE_URL`. |
| `RELLM_EMBEDDING_SERVICE_URL`, `RELLM_EMBEDDING_SERVICE_SECRET` | The embedding service, so the index follows its model |
| `RELLM_VECTOR_SERVICE_ADDR` | Where to listen (default `0.0.0.0:8091`) |

## Source and license

[github.com/JonLatane/rellm](https://github.com/JonLatane/rellm), [AGPL-3.0](https://github.com/JonLatane/rellm/blob/main/LICENSE.md)
