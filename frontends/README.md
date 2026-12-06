# Rellm Frontends

Rellm has one frontend: the [Elm SPA, in `frontends/elm-spa`](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa), the "public Web face" of any Rellm instance. (Rellm previously also had React/Tamagui and Flutter frontends; both were removed.)

Native iOS (Swift UI) and/or Android (Jetpack Compose) ports would be quite welcome contributions!

It is also possible (and welcomed) to build/sell your own closed-source client, and use Rellm as your backend for your own app that you can sell or even charge a subscription fee for. The AGPL license Rellm is released under does not regulate using the APIs Rellm provides (if I'm wrong, please inform me and I'll create a separate `protos/LICENSE.md`!). Note, however, that you *cannot* simply copy-paste the Elm source from the Web UI to another language and keep that code closed source, as it is released under the AGPL.

## Web (Elm) Frontend
The [Elm frontend, in `frontends/elm-spa`](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa), is built with [Elm](https://elm-lang.org) and [elm-spa](https://www.elm-spa.dev). See its README for details.
