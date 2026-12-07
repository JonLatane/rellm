# Rellm Frontends

Rellm has two frontends:

* The **[Elm SPA, in `frontends/elm-spa`](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa)**, the "public Web face" of any Rellm instance, served by the Rellm backend itself. (Rellm previously also had React/Tamagui and Flutter frontends; both were removed.)
* The **[iOS and macOS app, in `frontends/ios`](https://github.com/JonLatane/rellm/tree/main/frontends/ios)**: a native SwiftUI shell with a Liquid Glass tab bar around the same web app, for iPhone, iPad and Mac (Mac Catalyst). It is **white-labelable**: one codebase builds the Rellm app, or an app for a single Rellm server under that server's own name and icon (it currently has Rellm, Bull City Social and Oak City Social), reads the server's name, logo, colors and navigation at launch so branding changes need no rebuild, and is built and sent to TestFlight by CI. The brands' artwork lives in [`docs/branding`](https://github.com/JonLatane/rellm/tree/main/docs/branding).

It is also possible (and welcomed) to build/sell your own closed-source client, and use Rellm as your backend for your own app that you can sell or even charge a subscription fee for. The AGPL license Rellm is released under does not regulate using the APIs Rellm provides (if I'm wrong, please inform me and I'll create a separate `protos/LICENSE.md`!). Note, however, that you *cannot* simply copy-paste the Elm source from the Web UI to another language and keep that code closed source, as it is released under the AGPL.

## Web (Elm) Frontend
The [Elm frontend, in `frontends/elm-spa`](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa), is built with [Elm](https://elm-lang.org) and [elm-spa](https://www.elm-spa.dev). See its README for details.

## iOS and macOS App
The [iOS and macOS app, in `frontends/ios`](https://github.com/JonLatane/rellm/tree/main/frontends/ios), is built with SwiftUI and `WKWebView`; its project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`, then `frontends/ios/scripts/generate.sh [brand]`), and the protocol-decoding core in `Sources/RellmCore` builds and tests anywhere Swift does (`swift test`, Linux included). See its README for how it works, how to add a brand, and the TestFlight setup.
