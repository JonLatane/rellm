# Rellm Preview Generator

An optional companion to the [Rellm server](https://hub.docker.com/r/jonlatane/rellm). It makes preview images for the links people post: from the linked page's own metadata where it can, otherwise as a screenshot taken with a headless browser (Brave). It is a separate image because the browser is large.

Without it, everything else in Rellm works; links just have no generated preview image.

## Run it

The [server's Docker Compose quick start](https://hub.docker.com/r/jonlatane/rellm) already includes it, as the `previews` service. On its own:

```bash
docker run -d --name rellm-previews --restart unless-stopped \
  -e DATABASE_URL=postgres://user:password@db-host/rellm \
  -e OBJECT_STORAGE_ENDPOINT=http://storage-host:9000 \
  -e OBJECT_STORAGE_REGION= \
  -e OBJECT_STORAGE_BUCKET=rellm \
  -e OBJECT_STORAGE_ACCESS_KEY=my-access-key \
  -e OBJECT_STORAGE_SECRET_KEY=my-secret-key \
  jonlatane/rellm_preview_generator:0.5.555
```

- **Same settings as the server:** give it the same database and object storage variables, and use the same version. There is no `latest` tag. Start the server first, since it sets up the database.
- **Run one per site.** A second one only repeats the work.
- **It needs internet access** to open the linked pages. It doesn't need any ports published.
- It waits up to two minutes after starting, then looks for new posts every two minutes.
- Images are `linux/amd64` only.

On Kubernetes, `rellm deploy` sets it up: see the [deployment guide](https://github.com/JonLatane/rellm/blob/main/deploys/README.md).

An admin can turn preview generation off in the server's media settings, and the generator then does nothing.

## Environment variables

| Variable | What it is |
| --- | --- |
| `DATABASE_URL`, `OBJECT_STORAGE_*` | Required. The same as the [server's](https://hub.docker.com/r/jonlatane/rellm). |
| `PREVIEW_BROWSER_NO_SANDBOX` | `1` turns off the browser's sandbox, `0` keeps it on. In this image it is off unless you set this. |

## Tools in the image

| Command | What it does |
| --- | --- |
| `docker exec rellm-previews /opt/regenerate_link_preview_images_for_post <post id>` | Makes one post's previews again |
| `docker exec rellm-previews /opt/delete_link_preview_images` | Discards all previews, to be made again on the next runs |

With Docker Compose, use `docker compose exec previews` in place of `docker exec rellm-previews`.

## Source and license

[github.com/JonLatane/rellm](https://github.com/JonLatane/rellm), [AGPL-3.0](https://github.com/JonLatane/rellm/blob/main/LICENSE.md). This image replaces `jonlatane/jonline_preview_generator`, which is no longer updated.
