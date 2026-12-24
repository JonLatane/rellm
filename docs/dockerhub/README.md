# Docker Hub pages

The text of Rellm's Docker Hub pages: one file per image, plus the short descriptions in the table below. **Edit it here, not on Docker Hub:** CI publishes it after each release (the "DockerHub: Descriptions" job), over whatever is there.

| Image | Overview | Short description (100 characters at most) |
| --- | --- | --- |
| [`jonlatane/rellm`](https://hub.docker.com/r/jonlatane/rellm) | [`rellm.md`](./rellm.md) | `Rellm: a federated, open source social network server. Website, gRPC API and background jobs.` |
| [`jonlatane/rellm_preview_generator`](https://hub.docker.com/r/jonlatane/rellm_preview_generator) | [`rellm_preview_generator.md`](./rellm_preview_generator.md) | `Optional Rellm companion: makes preview images for links in posts, using a headless browser.` |
| [`jonlatane/rellm_embeddings`](https://hub.docker.com/r/jonlatane/rellm_embeddings) | [`rellm_embeddings.md`](./rellm_embeddings.md) | `Optional Rellm companion: semantic search (text embedding model and vector index services).` |

When something the pages describe changes (ports, variables, flags, tools in `/opt`), update them in the same pull request. Links must be full URLs, since Docker Hub can't follow relative ones, and an overview is limited to 25,000 bytes. To check that:

```bash
.github/workflows/scripts/update_dockerhub_descriptions.py --check
```

A new image needs a file and a row in the table. The job uses the `DOCKERHUB_TOKEN` secret, whose scope must be "Read, Write, Delete": Docker Hub refuses description changes from a "Read & Write" token.

## The old Jonline images

Rellm used to be called Jonline. CI doesn't touch those pages. To point people at the new images, put this by hand at the top of the overviews of [`jonlatane/jonline`](https://hub.docker.com/r/jonlatane/jonline) and [`jonlatane/jonline_preview_generator`](https://hub.docker.com/r/jonlatane/jonline_preview_generator):

> **Jonline is now Rellm.** This image is no longer updated. Use [`jonlatane/rellm`](https://hub.docker.com/r/jonlatane/rellm) and [`jonlatane/rellm_preview_generator`](https://hub.docker.com/r/jonlatane/rellm_preview_generator) instead.
