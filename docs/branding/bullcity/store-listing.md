# Bull City Social: store listing (draft)

Draft text for **Bull City Social** (bullcity.social) on the **Google Play Store** and the **App Store**. It is meant to be pasted into Play Console and App Store
Connect; check it over first (the facts it states about the app are in the "Check before publishing" list at the end). The lengths are the stores'
limits; `store-listing.md` files are not read by any build.

## Google Play (Main store listing)

**App name** (30 max): `Bull City Social`

**Short description** (80 max):

```
Durham, NC's community social network: posts, events, media and messages.
```

**Full description** (4000 max): the [shared description](#description) below.

**What's new** (500 max, per release): CI sends one with every bundle; see `frontends/android/README.md` ("Release notes"). For the first release:

```
First release of the Bull City Social app: posts, events, media and messages, with Mastodon and Bluesky accounts alongside your bullcity.social account.
```

**Category**: Social. **Tags**: Social networking, Events.

## App Store (App Information and the version's page)

**Name** (30 max): `Bull City Social`

**Subtitle** (30 max): `Durham, NC community`

**Promotional text** (170 max; can change without a new build):

```
Posts, events, media and messages for Durham, NC -- plus Mastodon and Bluesky side by side. Part of the open-source, federated Rellm network.
```

**Keywords** (100 max, comma-separated, no spaces after commas):

```
durham,nc,bull city,community,events,calendar,social,posts,local,federated,mastodon,bluesky
```

**Description** (4000 max): the [shared description](#description) below.

**What's New in This Version**:

```
First release of the Bull City Social app: posts, events, media and messages, with Mastodon and Bluesky accounts alongside your bullcity.social account.
```

**Primary category**: Social Networking. **Support URL** and **Marketing URL**: `https://bullcity.social`.

**Age rating**: the app shows what people post on its servers (user-generated content, which can include links, photos, video and audio). Answer
the questionnaire's user-generated-content question "yes"; the server's own reporting and moderation tools are on its web app (https://bullcity.social).

## Description

```
Bull City Social is the official app for bullcity.social, Durham, NC's community page. It is built on Rellm, an open-source, community-scale social network that federates with other Rellm servers, Mastodon and Bluesky.

WHAT YOU CAN DO
• Read and write posts. See what's recent, what's popular and what the people you follow are posting, with Markdown, photos, video and audio.
• Find things to do. Browse events as a list or as a month, week or day calendar, and RSVP.
• Meet your community. Browse people, follow them, and see which profiles on other servers belong to the same person.
• Watch and listen. Photos, video and audio play right in your feed, and keep playing in a mini player or in Picture in Picture while you do something else.
• Stay in touch. Send and read private messages.
• Keep it all in one place. Sign in to more than one Rellm server, plus your Mastodon and Bluesky accounts, and read them side by side. Star posts to find them again.
• See each community's own look. Every server brings its own colors, logo and tabs, and the app follows.

SIGNING IN AND CONTROL
• Sign in with a password, or with a code sent by text message or email where the server offers it.
• See every device you're signed in on, and sign any of them out.

Bull City Social is free and open source: github.com/JonLatane/rellm
```

## Check before publishing

- The text claims only what both apps do today: posts (recent, popular, following), events with RSVP and a calendar, people and following, inline
  photo/video/audio that carry on in a mini player or Picture in Picture (Android's system Picture in Picture starts when you leave the app, the
  mini player while you browse inside it), private messages, several Rellm servers plus Mastodon and Bluesky accounts at once, starring posts,
  per-server colors and tabs, code sign-in, and a list of signed-in devices.
- It does not promise **notifications**: the Android brands have no Firebase values yet (`brand.properties`, `firebase*`), so their builds have no push
  (the iOS apps need the server's APNs key). Once push works for a brand, add "and get a notification when one arrives" to the messages line and
  "notifications" to the what's new.
- It does not mention the Market: purchases are in the iOS app only (Android's Market is browse-only).
- "Durham, NC's community page" is how the repository's README describes bullcity.social; change it if the site is positioned differently.
- Screenshots and the privacy policy URL are not drafted here (Play Console and App Store Connect both ask for them).
