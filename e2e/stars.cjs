#!/usr/bin/env node
// Stars and saves over gRPC-web, across servers: an account of server A stars and saves a post and a media item of server B, and each
// server counts only the stars given on it.
//
// Usage: HOSTS=127.0.0.2,127.0.0.3 node e2e/stars.cjs

const g = require("./grpc_web.cjs");
const { setUp, stars, marked } = require("./stars_lib.cjs");

let failures = 0;
function check(name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}

(async () => {
  const { A, B, run, ann, bob, postId, mediaId } = await setUp("stars");
  const kinds = [
    { kind: "post", id: postId, own: { star: "StarPost", unstar: "UnstarPost", save: "SavePost" }, there: { star: "StarFederatedPost", unstar: "UnstarFederatedPost", save: "SaveFederatedPost", unsave: "UnsaveFederatedPost" }, get: "GetFederatedStars", starred: "GetStarredPosts", saved: "GetSavedPosts" },
    { kind: "media", id: mediaId, own: { star: "StarMedia", unstar: "UnstarMedia", save: "SaveMedia" }, there: { star: "StarMedia", unstar: "UnstarMedia", save: "SaveMedia", unsave: "UnsaveMedia" }, get: "GetMediaStars", starred: "GetStarredMedia", saved: "GetSavedMedia" },
  ];

  for (const { kind, id, own, there, get, starred, saved } of kinds) {
    const federated = `${id}@${B}`;
    const send = (host, rpc, itemId, token) => g.call(host, rpc, g.str(1, itemId), token);

    check(`${kind}: ann of A stars B's on A`, (await send(A, there.star, federated, ann.token)).ok);
    check(`${kind}: and saves it there`, (await send(A, there.save, federated, ann.token)).ok);
    const onA = await stars(A, get, federated, ann.token, kind);
    check(`${kind}: A counts one star, ann's`, onA.count === 1 && onA.starred && onA.saved && onA.by.join() === ann.name, JSON.stringify(onA));
    const signedOut = await stars(A, get, federated, undefined, kind);
    check(`${kind}: signed out, the count without the marks`, signedOut.count === 1 && !signedOut.starred && !signedOut.saved, JSON.stringify(signedOut));
    const onB = await stars(B, get, federated, bob.token, kind);
    check(`${kind}: B counts none of it`, onB.count === 0 && !onB.starred, JSON.stringify(onB));

    if (kind === "media") {
      check("media: bob stars it on its own server by its plain ID", (await send(B, own.star, id, bob.token)).ok);
      const both = await stars(B, get, federated, undefined, kind);
      check("media: and B says so under the full ID too", both.count === 1, JSON.stringify(both));
    } else {
      // StarPost takes a Post (id = 1).
      const post = await send(B, own.star, id, bob.token);
      check("post: bob's star on its own server is his account's", post.ok && (post.fields.get(30) || [])[0] === 1 && post.fields.has(31), JSON.stringify([...post.fields.keys()]));
    }

    for (const [rpc, label] of [[starred, "stars"], [saved, "saves"]]) {
      const list = await marked(A, rpc, ann.token);
      check(`${kind}: ann's ${label} name it`, list.length === 1 && list[0].id === federated && !list[0].whole, JSON.stringify(list));
    }
    const bobs = await marked(B, starred, bob.token);
    check(`${kind}: bob's stars hold it whole`, bobs.length === 1 && bobs[0].id === id && bobs[0].whole, JSON.stringify(bobs));

    check(`${kind}: ann takes both back`, (await send(A, there.unstar, federated, ann.token)).ok && (await send(A, there.unsave, federated, ann.token)).ok);
    const after = await stars(A, get, federated, ann.token, kind);
    check(`${kind}: and A counts none`, after.count === 0 && !after.starred && !after.saved && (await marked(A, saved, ann.token)).length === 0, JSON.stringify(after));

    check(`${kind}: nobody saves without an account`, !(await send(A, there.save, federated)).ok);
    check(`${kind}: an ID of no network is refused`, (await send(A, there.star, "nonsense@", ann.token)).statusMessage?.startsWith("invalid_federated"));
  }

  // (An ID of this run's own: the databases keep earlier runs' stars.)
  for (const id of [`at://did:plc:abc123/app.bsky.feed.post/3k${run}`, `${Date.now()}@mastodon:mastodon.social`]) {
    check(`ann stars ${id.split("/")[0]}... on A`, (await g.call(A, "StarFederatedPost", g.str(1, id), ann.token)).ok);
  }
  check("and A counts them", (await stars(A, "GetFederatedStars", `did:plc:abc123~3k${run}@bluesky`, undefined, "post")).count === 1);

  console.log(failures ? `\n${failures} star check(s) failed` : "\nall star checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
