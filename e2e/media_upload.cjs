// A file uploaded in chunks (`POST /media/uploads`, see protos/rellm.proto) to a real server: the pieces come back as one file, a
// repeated finish gives the same item, and what isn't right is refused.
const crypto = require("node:crypto");
const g = require("./grpc_web.cjs");

const HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
const BASE = `http://${HOST}:${g.GRPC_PORT}/media`;
let failures = 0;
const check = (name, ok, detail = "") => {
  console.log(`  ${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` ${detail}`}`);
  if (!ok) failures++;
};

async function main() {
  const run = Date.now().toString(36);
  const [ann, bob] = [await g.createAccountTokens(HOST, `upload_a_${run}`), await g.createAccountTokens(HOST, `upload_b_${run}`)];
  g.allowMediaStorage(process.env.E2E_DATABASE_URLS.split(",")[0], `upload_a_${run}`, 2);
  const post = async (path, { token = ann.access.token, body, headers = {} } = {}) => {
    const response = await fetch(`${BASE}/uploads${path}`, { method: "POST", headers: { authorization: token, ...headers }, body });
    return { status: response.status, text: await response.text() };
  };
  const start = (length, { headers, ...options } = {}) =>
    post("", { ...options, headers: { "content-type": "video/mp4", filename: `trip-${run}.mp4`, "upload-length": String(length), ...headers } });

  // Two whole chunks and a bit.
  const file = crypto.randomBytes(2 * 16 * 1024 * 1024 + 12345);
  const started = await start(file.length);
  check("an upload starts", started.status === 200, JSON.stringify(started));
  const { upload_id: id, chunk_bytes: size, chunk_count: count } = JSON.parse(started.text);
  check("the server says how to cut the file", count === Math.ceil(file.length / size), started.text);
  const piece = (n) => file.subarray((n - 1) * size, n * size);

  check("finishing too early is refused", (await post(`/${id}/finish`)).status === 400);
  check("a chunk of the wrong size is refused", (await post(`/${id}/chunks/1`, { body: piece(1).subarray(1) })).status === 400);
  check("a chunk too many is refused", (await post(`/${id}/chunks/${count + 1}`, { body: piece(1) })).status === 400);
  check("nobody else can add to it", (await post(`/${id}/chunks/1`, { body: piece(1), token: bob.access.token })).status === 404);
  const sent = await Promise.all([3, 1, 2].map((n) => post(`/${id}/chunks/${n}`, { body: piece(n) })));
  check("chunks are taken in any order", sent.every((r) => r.status === 200), JSON.stringify(sent));
  check("a chunk may be sent again", (await post(`/${id}/chunks/2`, { body: piece(2) })).status === 200);

  const finished = await post(`/${id}/finish`);
  check("the upload becomes media", finished.status === 200 && finished.text.length > 0, JSON.stringify(finished));
  const again = await post(`/${id}/finish`);
  check("finishing again gives the same media", again.text === finished.text, again.text);
  const served = await fetch(`${BASE}/${finished.text}?size=original`, { headers: { authorization: ann.access.token } });
  // (At this size it is streamed from object storage, `web::media_streaming`.)
  check("its length is known from the start", served.headers.get("content-length") === String(file.length), served.headers.get("content-length"));
  check("the file comes back whole", Buffer.from(await served.arrayBuffer()).equals(file), `HTTP ${served.status}`);
  const part = async (range) => {
    const response = await fetch(`${BASE}/${finished.text}?size=original`, { headers: { authorization: ann.access.token, range } });
    return { status: response.status, range: response.headers.get("content-range"), type: response.headers.get("content-type"), bytes: Buffer.from(await response.arrayBuffer()) };
  };
  const middle = await part("bytes=20000000-");
  const upTo = 20000000 + 4 * 1024 * 1024;
  check("a range is answered with its first 4 MB", middle.status === 206 && middle.type === "video/mp4" && middle.range === `bytes 20000000-${upTo - 1}/${file.length}` && middle.bytes.equals(file.subarray(20000000, upTo)), `HTTP ${middle.status} ${middle.range}`);
  check("a range past the end is refused", (await part(`bytes=${file.length}-`)).status === 416);

  const keyed = { headers: { "upload-key": `k-${run}` } };
  const starts = await Promise.all([1, 2, 3, 4, 5].map(() => start(100, keyed)));
  const ids = new Set(starts.map((r) => r.status === 200 && JSON.parse(r.text).upload_id));
  check("starting again under the same key gives the same upload", ids.size === 1 && !ids.has(false), JSON.stringify(starts));
  check("a key is for one file", (await start(101, keyed)).status === 400);
  await post(`/${[...ids][0]}/cancel`);

  const small = await post("", { token: bob.access.token, headers: { "content-type": "video/mp4", filename: "a.mp4", "upload-length": String(16 * 1024 ** 2) } });
  check("a file over the storage limit is refused before it is sent", small.status === 413 && small.text === "This upload (16 MB) would exceed your storage limit (0 bytes of 15 MB used).", JSON.stringify(small));
  // Both are let in; the limit is then brought down so that only one of them fits.
  g.allowMediaStorage(process.env.E2E_DATABASE_URLS.split(",")[0], `upload_b_${run}`, 1);
  const bobs = { token: bob.access.token };
  const pair = await Promise.all([1, 2].map(async () => JSON.parse((await start(1000, bobs)).text).upload_id));
  await Promise.all(pair.map((each) => post(`/${each}/chunks/1`, { ...bobs, body: Buffer.alloc(1000) })));
  g.allowMediaStorage(process.env.E2E_DATABASE_URLS.split(",")[0], `upload_b_${run}`, 1500 / 1024 ** 3);
  const both = await Promise.all(pair.map((each) => post(`/${each}/finish`, bobs)));
  check("of two finished at once, only what fits is kept", both.map((r) => r.status).sort().join() === "200,413", JSON.stringify(both));
  const over = pair[both.findIndex((r) => r.status === 413)];
  check("the other is cleared away", (await post(`/${over}/finish`, bobs)).status === 404);

  const dropped = JSON.parse((await start(100)).text).upload_id;
  check("an upload can be canceled", (await post(`/${dropped}/cancel`)).status === 200);
  check("a canceled upload is gone", (await post(`/${dropped}/finish`)).status === 404);
  check("an upload needs an account", (await start(100, { token: "nobody" })).status === 401);

  const big = await fetch(BASE, {
    method: "POST",
    headers: { authorization: ann.access.token, "content-type": "video/mp4", filename: "big.mp4" },
    body: Buffer.alloc(250 * 1024 * 1024 + 1),
  });
  check("one request over 250 MB is refused, not cut short", big.status === 413, `HTTP ${big.status}`);
}

main()
  .catch((e) => { console.error(e); failures++; })
  .finally(() => process.exit(failures ? 1 : 0));
