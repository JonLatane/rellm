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
  const start = (length, options = {}) =>
    post("", { ...options, headers: { "content-type": "video/mp4", filename: `trip-${run}.mp4`, "upload-length": String(length) } });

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
  check("the file comes back whole", Buffer.from(await served.arrayBuffer()).equals(file), `HTTP ${served.status}`);

  const small = await post("", { token: bob.access.token, headers: { "content-type": "video/mp4", filename: "a.mp4", "upload-length": String(16 * 1024 ** 2) } });
  check("a file over the storage limit is refused before it is sent", small.status === 413 && small.text === "This upload (16 MB) would exceed your storage limit (0 bytes of 15 MB used).", JSON.stringify(small));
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
