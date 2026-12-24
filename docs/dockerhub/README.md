# Docker Hub pages

The text of Rellm's Docker Hub pages, one file per image. Edit it here, then copy it to Docker Hub by hand: nothing publishes it automatically.

For each image, open its page, paste the **short description**, then paste the whole file into the **repository overview** and save.

| Image | Overview | Short description (100 characters at most) |
| --- | --- | --- |
| [`jonlatane/rellm`](https://hub.docker.com/r/jonlatane/rellm) | [`rellm.md`](./rellm.md) | `Rellm: a federated, open source social network server. Website, gRPC API and background jobs.` |
| [`jonlatane/rellm_preview_generator`](https://hub.docker.com/r/jonlatane/rellm_preview_generator) | [`rellm_preview_generator.md`](./rellm_preview_generator.md) | `Optional Rellm companion: makes preview images for links in posts, using a headless browser.` |
| [`jonlatane/rellm_embeddings`](https://hub.docker.com/r/jonlatane/rellm_embeddings) | [`rellm_embeddings.md`](./rellm_embeddings.md) | `Optional Rellm companion: semantic search (text embedding model and vector index services).` |

The pages describe version 0.5.555 and later, so publish them once that version is on Docker Hub. When something they describe changes (ports, variables, flags, tools in `/opt`), update them in the same pull request. Links must be full URLs, since Docker Hub can't follow relative ones, and an overview is limited to 25,000 characters.

## The old Jonline images

Rellm used to be called Jonline. To point people at the new images, put this at the top of the overviews of [`jonlatane/jonline`](https://hub.docker.com/r/jonlatane/jonline) and [`jonlatane/jonline_preview_generator`](https://hub.docker.com/r/jonlatane/jonline_preview_generator):

> **Jonline is now Rellm.** This image is no longer updated. Use [`jonlatane/rellm`](https://hub.docker.com/r/jonlatane/rellm) and [`jonlatane/rellm_preview_generator`](https://hub.docker.com/r/jonlatane/rellm_preview_generator) instead.
