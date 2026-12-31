// What stars.cjs and browser_stars.cjs share: an account on each of two servers, B's having a public post and a public image, and the few
// messages of the star RPCs (protos/posts.proto, protos/media.proto).
const g = require("./grpc_web.cjs");

const [A, B] = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",");
const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAT0lEQVR42u3PQQkAAAgEsAtmOtMZywi+hcEKLNXzWgQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQELgvma2FpM8j2vQAAAABJRU5ErkJggg==", "base64");

const first = (buf, field) => (buf?.get(field) || [])[0];

async function account(host, name) {
  const tokens = await g.createAccountTokens(host, name);
  if (!tokens.ok) throw new Error(`CreateAccount on ${host} failed: ${tokens.statusMessage}`);
  return { name, tokens, token: tokens.access.token, id: g.text(g.decode(tokens.fields.get(3)[0]), 1) };
}

async function setUp(prefix) {
  const run = Date.now().toString(36);
  const ann = await account(A, `${prefix}_a_${run}`);
  const bob = await account(B, `${prefix}_b_${run}`);

  const upload = await fetch(`http://${B}:${g.GRPC_PORT}/media`, { method: "POST", headers: { authorization: bob.token, "content-type": "image/png", filename: `${prefix}-${run}.png` }, body: PNG });
  if (!upload.ok) throw new Error(`upload to ${B} failed: ${upload.status}`);
  const mediaId = (await upload.text()).trim();
  const got = await g.call(B, "GetMedia", g.str(1, mediaId), bob.token);
  const media = first(got.fields, 1);
  // The whole item back with visibility (6) GLOBAL_PUBLIC (4): a repeated scalar's last value counts.
  const published = await g.call(B, "UpdateMedia", Buffer.concat([media, Buffer.from([6 << 3, 4])]), bob.token);
  if (!published.ok) throw new Error(`UpdateMedia failed: ${published.statusMessage}`);

  const title = `Star me ${run}`;
  await g.createPost(B, bob.token, title, "Written on B");
  const posts = await g.call(B, "GetPosts", Buffer.alloc(0), bob.token);
  const post = posts.fields.get(1).map(g.decode).find((p) => g.text(p, 4) === title);
  return { A, B, run, ann, bob, title, postId: g.text(post, 1), mediaId };
}

/** `GetFederatedStars`/`GetMediaStars` for one ID: `{ count, starred, saved, by: [username] }`. */
async function stars(host, rpc, id, token, kind) {
  const r = await g.call(host, rpc, g.str(1, id), token);
  if (!r.ok) throw new Error(`${rpc} failed: ${r.statusMessage}`);
  const s = first(r.fields, 1) && g.decode(first(r.fields, 1));
  // Media have no unauthenticated count (field 3), so what follows is numbered one lower.
  const [starredAt, savedAt] = kind === "media" ? [3, 4] : [4, 5];
  return {
    count: first(s, 2) || 0, starred: !!s?.has(starredAt), saved: !!s?.has(savedAt),
    by: (r.fields.get(2) || []).map((b) => g.text(g.decode(first(g.decode(b), 1)), 2)),
  };
}

/** `GetStarredPosts` and its like: `[{ id, whole }]`. */
async function marked(host, rpc, token) {
  const r = await g.call(host, rpc, Buffer.alloc(0), token);
  if (!r.ok) throw new Error(`${rpc} failed: ${r.statusMessage}`);
  return (r.fields.get(1) || []).map(g.decode).map((m) => ({ id: g.text(m, 1), whole: m.has(2) }));
}

module.exports = { setUp, stars, marked };
