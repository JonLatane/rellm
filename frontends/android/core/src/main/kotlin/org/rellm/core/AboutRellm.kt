package org.rellm.core

/**
 * The "About Rellm" blurb under the server's own description on the About page: the web app's `Pages.About.aboutRellmView` as
 * Markdown. Keep it, the iOS app's `AboutRellm` and the Elm page in step. `/docs` is the app's own server's protocol docs.
 */
object AboutRellm {
    const val TITLE = "About Rellm"

    val markdown: String = listOf(
        """[Rellm](https://rellm.org) is a federated, decentralized social media platform and [protocol](/docs) (built on HTTP and gRPC). Privacy-focused and marketing-hostile, it's AGPLv3 code (meaning people running servers you use have to provide you any changes to the server or app sources), with a [Rust BE](https://github.com/JonLatane/rellm/tree/main/backend), an [Elm web FE](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa), white-labelable [iOS/macOS Swift UI](https://github.com/JonLatane/rellm/tree/main/frontends/ios) and [Android Compose apps](https://github.com/JonLatane/rellm/tree/main/frontends/android) (meaning, if you have either developer account, you can have an app with your branding on the App Store and Play Store with minimal effort), [available on GitHub](https://github.com/JonLatane/rellm), and incredibly easy to run and deploy yourself.""",
        """Think of it as Mastodon or Bluesky, but for people who preferred Digg, Reddit, and pre-Timeline Facebook in the 00s over Twitter. Unlike other protocols, it offers built-in, first class Audio, Video, and Media handling at the same level as Posts and Events, plus custom theming and navigation, effectively allowing for dozens of instances run by a variety of not-necessarily-technical people to obviate things like Spotify/Tidal/YouTube/imgur/Twitter/Meetup/Reddit/etc. as each server admin prefers their setup to work.""",
        """"Rellm" is short for "Rust, Elm, LLMs". This might honestly be the last pair of server and web client languages we ever need (alongside native apps). Rust and Elm are not fun to write as a human (or, perhaps, are a "Type II" fun, and certainly worth learning). But their safety makes them ideal in a world of LLMs: Rust, for systems programming/servers, and Elm, for stateful web applications where styling is handled by generated CSS instead of heavier sets of "components" from the pre-LLM world. Rellm hopes to provide a model example of this newly-possible application architecture.""",
        """Rellm's client is natively interoperable with Mastodon and Bluesky accounts and servers. It also integrates with Facebook, X (Twitter), RSS, Atom, iCal, and much more, in many configurations (sending data to/from all these platforms).""",
        """Its only external requirements are PostgreSQL and an S3-compatible object store. If you have `docker` and Postgres's `createdb` it takes about [2 minutes to set up Rellm on macOS with Homebrew](https://github.com/JonLatane/rellm#2-minute-startup-with-homebrew) or [3 minutes to set up Rellm on Linux](https://github.com/JonLatane/rellm#3-minute-startup-on-linux). The Homebrew and Linux server packages also provide a tiny `make`/`kubectl`-based deployment tool to get its Docker images running on your Kubernetes cluster in seconds.""",
    ).joinToString("\n\n")
}
