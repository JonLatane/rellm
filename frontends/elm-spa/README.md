# Rellm's Elm Frontend

[![Server CI/CD](https://github.com/JonLatane/rellm/actions/workflows/server_ci_cd.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/server_ci_cd.yml) [![CodeQL](https://github.com/JonLatane/rellm/actions/workflows/codeql.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/codeql.yml) [![Server E2E Videos](https://github.com/JonLatane/rellm/actions/workflows/server_e2e_videos.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/server_e2e_videos.yml)

Rellm's web frontend, built in Elm. It's the only one: it replaced the React/Tamagui
and Flutter clients, which were removed. The Rust backend serves it at `/`;
old `/elm/...` and `/tamagui/...` links redirect to the same path at `/`, and `/flutter/...` to `/`.

It was built to put Rellm's auth model — accounts, servers, tokens, permissions — on
solid, boring, statically-typed ground, with a much smaller surface area than the React
app it replaced.

> 🌳  built with [elm-spa](https://elm-spa.dev)

## What's here

**Auth, from the ground up.** Login and Create Account forms, shared across every page
via elm-spa's `Shared` module, backed by gRPC-Web calls into the same Rust backend and
`.proto` definitions every other Rellm frontend uses (via
[`protoc-gen-elm`](https://www.npmjs.com/package/protoc-gen-elm) and
[`anmolitor/elm-grpc`](https://package.elm-lang.org/packages/anmolitor/elm-grpc/latest/)).

**Multi-account, multi-server, for real.** You can be signed into several accounts
across several servers at once, switch which one's "active," and the app tracks each
account's own tokens, permissions, and server independently. Adding a server runs it
through the same connectivity negotiation every Rellm client needs: discover the
real backend host behind a CDN (`GET /backend_host`), then try TLS/plaintext and
443/80/8000 candidates in turn until one actually answers.

**An Accounts Panel that looks like the servers it's showing.** Each server's card,
badge, and buttons are tinted with that server's own primary/nav colors — computed
with the same shading/luma math as the retired Tamagui app's theme hooks, ported byte-for-byte
(including one deliberately "buggy" color formula, kept faithful to the original
rather than silently fixed). Since Elm's `Html.Attributes.style` can't set CSS custom
properties, the per-server color classes are emitted as a real `<style>` tag instead
(`UI.EmittedStylesheet`), regenerated on every render from current app state.

**Dark / Light / Auto theming**, following the OS preference live or overridden by
hand, persisted across reloads.

**Token expiry, tracked and acted on, not just stored.** Access and refresh tokens
carry their real expiration now (`Shared.MaybeAccountRequest`), and any authenticated
request checks the clock first: still valid, go ahead; expiring soon, hit the
`AccessToken` RPC for a new one *first*, then make the original call with whatever
token comes back. It's the same request-wrapping pattern regardless of which RPC is
being made, and it doesn't know or care about the concrete `Account` type — it works
on anything with the right two token fields, avoiding a module import cycle.

**Permissions that refresh themselves.** Every enabled account gets a `GetCurrentUser`
call the moment its server reconnects — which includes app startup and page reload,
not just fresh logins — so permission changes made elsewhere (or on another device)
show up without the user doing anything.

**Settings and Admin tabs on the Accounts Panel**, shown to anyone signed into an
account with `ADMIN` on its server. Today they hold a Settings tab with a "tap a
server chip to make it the main server" toggle, and an Admin tab.

**A full-width, sticky, on-brand nav.** The top nav spans the page (unlike the
narrower, centered body content below it), stays pinned via `position: sticky`
rather than `fixed` — it needs no compensating padding on the content below it, since
sticky content still reserves its own space in the page flow — and is tinted with the
current server's primary color, with the active page's link picking up the nav color
instead. All of it reuses the same per-server utility classes the Accounts Panel
already emits; no new color logic needed.

**A Home feed and Post page that read across every connected server at once.**
Home fetches each connected server's recent posts independently — authenticated
if you're signed into that server, anonymous otherwise — and merges them into
one recency-sorted feed, with each post's card tinted in *its own* server's
colors (not the browsing server's) so a mixed feed still reads as "which
server is this from" at a glance. The Post page (`/post/:id`, or
`/post/:id@host` for a post that's from some other, federated server) will
connect to that other server on the fly if it isn't already.

**Stars and saves.** A star is public and counted, a save private; both are kept by the
reader's accounts, on posts, events and media of any network (`Shared.StarredPanel`,
`Shared.Federation.PostId`/`MediaId`). A mark goes to the account on the item's own server
or network, else to the first signed-in Rellm account, whose server keeps it under the
item's federated ID; without any account a post's star stays in this browser
(`localStorage`) and is counted anonymously by its server. Star counts add up every server
that is switched on. The **Starred panel**, opened from the nav, has a tab for this
browser's stars, one for the accounts' and one for what they saved.

## Why Elm

Elm is a serious, production-grade choice here, battle-tested well beyond this
project. It's also, I'd argue, one of the most promising frontend languages
for AI-assisted development specifically — precisely *because* of how
strictly it enforces The Elm Architecture: a codebase where an LLM can't
quietly corrupt state with a stray mutation or a skipped null check is one it
can be turned loose on with real confidence in the result. A few things that
fell out of building a non-trivial multi-account/multi-server/permissions app
this way:

- No `null`/`undefined` crashes — expired tokens, missing servers, and absent
  permissions are all just values the compiler makes you handle.
- The Elm Architecture's strict `Model`/`Msg`/`update` split scales by composition:
  `Shared.elm` is a thin dispatcher over `Shared.AccountsPanel` and `Shared.AdminPanel`,
  each independently testable and each owning exactly the state and RPCs it needs.
- Nothing here reaches for a state management library, an effects framework, or a
  routing library beyond elm-spa itself — the type system and `Cmd`/`Task` plumbing
  carry the whole thing.

Make no mistake: Elm going from 0.19.1 six years ago to 0.19.2 today — with
zero security holes, zero app code breaking for six years,
a 2.4kb runtime, and industry-leading performance the
whole time (with 20%+ more performance coming in the next release) — is a
*feature*, not "stagnation" of any sort. While "has lots of updates" is certainly a
metric you could choose for success, at least for a tool, "doesn't need updates"
should make a different sort of sense.

The only "creative" thing Rellm's Elm FE does is Emitted Styles. This is simply a matter of emitting CSS classes, say, `.rellm-io.background-color-primary` for a div with `background-color` and `color` set to the `jonline.io` host's primary color and a contrasting text color for it. See below for details.

## Architecture, briefly

- `Shared.elm` — top-level state: composes `AccountsPanel` + `AdminPanel`, plus
  dark/light/auto theming.
- `Shared/AccountsPanel.elm` — servers, accounts, login/add-server forms, connectivity
  negotiation, persistence (`localStorage`, via ports).
- `Shared/AdminPanel.elm` — Server Admin Panel UI state (open/closed, expanded
  per-account panels, the main-server-switch flag).
- `Shared/MaybeAccountRequest.elm` — token-expiry-aware request wrapper, decoupled
  from the concrete `Account` type via an extensible record.
- `Shared/StarredPanel.elm` — what is starred and saved, in this browser and by
  each account, the star counts of every switched-on server, and the nav's
  Starred panel.
- `Components/Posts.elm` — shared Post rendering (`postCard`/`postDetail`) and
  fetch helpers, used by the Home feed, the Post page, and the Starred
  panel alike.
- `Pages/Home_.elm` / `Pages/Post/PostId_.elm` — the recency-sorted,
  multi-server Home feed and the single-post Post page.
- `UI.elm` / `UI/EmittedStylesheet.elm` / `UI/ServerTheme.elm` — shared layout/nav/panel
  rendering, the emitted per-server CSS, and the color math behind it.
- `Proto/` — generated gRPC/protobuf bindings (`protoc --elm_out=./src -I../../protos
  ../../protos/*.proto`, via `make protos`) — never hand-edited.

## File organization

Every module's top-level declarations follow the same order, so the shape of
a file tells you where to look before you've read a line of it:

1. `main`/`page`: only relevant in `Main.elm` & the `Pages` module; not in most files.
2. `Model` is really at the top of the vast majority of files (since they won't have a `main` or `page`)
3. `Msg` should *always be immediately after `Model`*.
4. Every other type/type alias declared in the file (in whatever order makes
   sense together — see `Shared.elm`'s `Flags`/`Theme`/`ThemePreference`/
   `DeleteConfirmation`/`Panels`/`NavAnimationState` block)
5. `init` method
6. `subscriptions` method
7. `update` method
8. Methods returning and/or touching *another module's* `Model`
    - The intent here is that these are generally methods used in `update` logic.
9. Methods returning a `Model` (or a tuple/wrapper containing one, like
   `Shared.elm`'s `sharedUpdate`).
    - The intent here is that these are generally methods used in `update` logic.
10. Methods returning or touching a `Cmd`
    - The intent here is that these are generally methods used in `update` logic.
11. Methods returning or touching an `Effect`
    - The intent here is that these are generally methods used in `update` logic.
12. Any other methods that are related to `update`'s logic.
13. `view`  methods, if present
14. Methods returning `Html`
    - The intent here is that these are generally methods used in `view` logic. Expose "top-level" views first.
15. Methods returning `String`
    - The intent here is that these are generally methods used in `view` logic. Expose "top-level" these first, then anything else returning `Strings`
16. Everything else, with anything relevant to `view` logic first.

Within a bucket, keep functions next to the other functions they're most
related to (a helper stays near its one caller) rather than alphabetizing.
`Shared.elm` is the reference example for a large file that follows this
shape end to end.

## Emitted Styles

Since Elm's `Html.Attributes.style` can't set CSS custom properties, per-server
theming is done via a `<style>` tag computed fresh from `Shared.Model` on every
render (see
[`UI/EmittedStylesheet.elm`](https://github.com/JonLatane/rellm/blob/master/frontends/elm-spa/src/UI/EmittedStylesheet.elm))
rather than inline styles. For each known server it emits a handful of
"utility class" pairs — a class for that server's host plus a class for the
color you want — so any element can be given that server's colors just by
adding two classes (e.g. `class="jonline.io background-color-primary"`)
instead of threading a `ServerTheme` through as a view-function argument:

- `<host> background-color-primary` — `primaryColor` / `primaryTextColor`
- `<host> background-color-nav` — `navColor` / `navTextColor`
- `<host> background-color-primary-background` — `primaryBgColor` / `textColor`
- `<host> border-color-primary` — `primaryColor` (border-color only)
- `<host> border-color-primary-anchor` — `primaryAnchorColor` (border-color only)
- `<host> border-color-primary-anchor-50` — `primaryAnchorColor` at 50% opacity (border-color only)
- `<host> hover-border-color-primary-anchor` — `primaryAnchorColor` (border-color only), applied only on `:hover`

This is cheap to regenerate (it's just string-building); the actual expensive
color math is already cached in `Shared.Branding`/`UI.ServerTheme`.

Posts reuse these same classes, keyed to *the server the post itself is from*
rather than the server you're currently browsing — a post card in the Home
feed or Starred Posts panel is tinted with its own server's colors even when
that's not the "main" server, and its ★ star button fills with that server's
`primaryAnchorColor` (`.post-star.starred`) when starred, animated via a CSS
`transition` on toggle.

## Running locally

This project requires the latest LTS version of [Node.js](https://nodejs.org/).

```bash
npm install -g elm elm-spa
elm-spa server  # starts this app at http://localhost:1234
```

### other commands

```bash
elm-spa add    # add a new page to the application
elm-spa build  # production build
elm-spa watch  # runs build as you code (without the server)
make protos    # regenerate Proto/ from ../../protos/*.proto
```

## learn more

You can learn more at [elm-spa.dev](https://elm-spa.dev)
