---
name: elm-add-public-script
description: Add a new top-level script (or other root-level file) that the Elm SPA's public/index.html loads -- like rellm-media.js, rellm-video.js, rellm-inbox-stream.js -- to frontends/elm-spa. Use whenever you add a `rellmBasePath + '/x.js'` tag to index.html or a new top-level file to frontends/elm-spa/public/, so the SPA doesn't go blank at a server's root.
---

A Rellm server can serve the Elm SPA at its **root** (`/`, e.g. rellm.org, oakcity.social) as well as under `/elm`. `public/index.html` builds its asset URLs from `rellmBasePath` (`""` at the root, `"/elm"` otherwise), so a script tag for `rellmBasePath + '/x.js'` requests `/x.js` at the root -- and **nothing serves that path unless `backend/src/web/elm_web.rs` has a route for it**. Without one the request falls through to the SPA catch-all, gets the app's HTML back, the browser refuses it as a script (MIME type `text/html`), and whatever the page expects from it is undefined. For a script the app needs at startup (a port subscribing to `window.attachX`) that is a **blank page on every root-served site** -- this took down rellm.org, oakcity.social and their backends after the inbox-stream PR (#254).

Everything that makes it pass locally hides this: `elm-spa server` and the sandbox's static server (`elm-sandbox/serve.cjs`) serve every file in `public/`, `/elm/...` goes through `elm_file`'s asset fallback, and the e2e suite runs the SPA on port 1234, not through the Rust root. Only the Rust server's *root* misses it.

## Steps

1. Put the file in `frontends/elm-spa/public/` and add its tag to `index.html`'s base-path bootstrap (`document.write('<script src="' + rellmBasePath + '/x.js"><\/script>')`, next to the others).
2. In `backend/src/web/elm_web.rs`, add a route beside `elm_root_rellm_media_js`:
   ```rust
   #[rocket::get("/x.js")]
   async fn elm_root_x_js(_gate: ElmSpaAtRoot) -> CacheResponse<Result<NamedFile, Status>> {
       let result = elm_asset(Path::new("x.js")).await;
       CacheResponse::public(result, 60)
   }
   ```
   and register it in the `ELM_PAGES` `routes![...]` list at the top of the file. Mention it in the doc comment above `elm_root_style` too.
   - Files under a directory (`/style/*`, `/dist/*`, `/vendor/*`) are already covered by `elm_root_style`/`elm_root_dist`/`elm_root_vendor`: put a new stylesheet or vendored library there and no route is needed.
   - A new top-level non-script file (HTML, JSON, ...) needs the same kind of route, as `elm_root_oauth_callback` has.
3. Run `cargo test every_top_level_script` (in `backend/`): it reads `index.html`, finds every top-level `rellmBasePath + '/x.js'`, and fails naming any that `ELM_PAGES` has no GET route for (so a route that is declared but not registered fails too). (It does not cover non-`.js` top-level files: check those by hand.)
4. Deploys need nothing extra: the Docker image and release packages copy all of `frontends/elm-spa/public/` into `opt/elm_web/`, which `elm_asset` reads.

## Verifying for real

The unit test checks the route exists; to see the root actually serve it, run the backend with the SPA at root (`run-backend` skill, the main index set to the Elm SPA) and `curl -I http://localhost/x.js` -- it must be `200` with a JavaScript content type, not `text/html`. In a browser, a root-served page with a missing script logs `Refused to execute script from '.../x.js' because its MIME type ('text/html') is not executable`.
