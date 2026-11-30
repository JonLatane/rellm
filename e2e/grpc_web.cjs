// Minimal gRPC-web client for the e2e tests: a tiny protobuf codec (just the handful of messages used) and the
// few Rellm RPCs they call. Dependency-free (Node >= 18).
const GRPC_PORT = process.env.GRPC_PORT || "27707";
const PASSWORD = "e2e-password-1234";

// ---- minimal protobuf ------------------------------------------------------------------------------------------
const varint = (n) => {
  const out = [];
  while (n > 0x7f) { out.push((n & 0x7f) | 0x80); n = Math.floor(n / 128); }
  out.push(n);
  return Buffer.from(out);
};
const str = (field, s) => { const b = Buffer.from(s, "utf8"); return Buffer.concat([varint((field << 3) | 2), varint(b.length), b]); };
const enumField = (field, n) => Buffer.concat([varint(field << 3), varint(n)]);
const varintField = (field, n) => Buffer.concat([varint(field << 3), varint(n)]);
const bytesField = (field, buf) => Buffer.concat([varint((field << 3) | 2), varint(buf.length), buf]);

/** Decodes one message level into Map<field, Buffer[] | number[]> (length-delimited -> Buffer, varint -> number). */
function decode(buf) {
  const fields = new Map();
  let i = 0;
  const readVarint = () => { let r = 0, shift = 0, b; do { b = buf[i++]; r += (b & 0x7f) * 2 ** shift; shift += 7; } while (b & 0x80); return r; };
  while (i < buf.length) {
    const tag = readVarint(), field = tag >>> 3, wire = tag & 7;
    let v;
    if (wire === 0) v = readVarint();
    else if (wire === 2) { const len = readVarint(); v = buf.subarray(i, i + len); i += len; }
    else if (wire === 1) { v = buf.subarray(i, i + 8); i += 8; }
    else if (wire === 5) { v = buf.subarray(i, i + 4); i += 4; }
    else throw new Error(`unsupported wire type ${wire}`);
    if (!fields.has(field)) fields.set(field, []);
    fields.get(field).push(v);
  }
  return fields;
}
const text = (fields, n) => (fields.get(n) || [])[0]?.toString("utf8");

// ---- gRPC-web --------------------------------------------------------------------------------------------------
async function call(host, rpc, message = Buffer.alloc(0), accessToken) {
  const frame = Buffer.concat([Buffer.from([0]), (() => { const b = Buffer.alloc(4); b.writeUInt32BE(message.length); return b; })(), message]);
  const headers = { "content-type": "application/grpc-web+proto", "x-grpc-web": "1", accept: "application/grpc-web+proto" };
  if (accessToken) headers.authorization = accessToken;
  const res = await fetch(`http://${host}:${GRPC_PORT}/rellm.Rellm/${rpc}`, { method: "POST", headers, body: frame });
  const body = Buffer.from(await res.arrayBuffer());
  let data = null, status = res.headers.get("grpc-status"), statusMessage = res.headers.get("grpc-message");
  for (let i = 0; i + 5 <= body.length;) {
    const flag = body[i], len = body.readUInt32BE(i + 1), chunk = body.subarray(i + 5, i + 5 + len);
    i += 5 + len;
    if (flag & 0x80) { // trailers: "grpc-status: 0\r\ngrpc-message: ..."
      for (const line of chunk.toString("utf8").split("\r\n")) {
        const [k, ...rest] = line.split(":");
        if (k.toLowerCase() === "grpc-status") status = rest.join(":").trim();
        if (k.toLowerCase() === "grpc-message") statusMessage = rest.join(":").trim();
      }
    } else data = chunk;
  }
  return { ok: (status ?? "0") === "0" && res.ok, status, statusMessage, fields: data ? decode(data) : new Map(), raw: data || Buffer.alloc(0) };
}

// ---- RPC helpers -----------------------------------------------------------------------------------------------
const version = async (host) => text((await call(host, "GetServiceVersion")).fields, 1);
async function createAccount(host, username) {
  const r = await call(host, "CreateAccount", Buffer.concat([str(1, username), str(2, PASSWORD)]));
  if (!r.ok) throw new Error(`CreateAccount ${username}@${host} failed: ${r.status} ${r.statusMessage}`);
  const accessToken = text(decode(r.fields.get(2)[0]), 1); // RefreshTokenResponse.access_token (2) -> ExpirableToken.token (1)
  if (!accessToken) throw new Error(`CreateAccount ${username}@${host} returned no access token`);
  return accessToken;
}
const login = (host, username, password = PASSWORD) =>
  call(host, "Login", bytesField(1, Buffer.concat([str(1, username), str(2, password)]))); // LoginRequest.username_password = 1
async function createPost(host, accessToken, title, content) {
  const GLOBAL_PUBLIC = 4;
  const r = await call(host, "CreatePost", Buffer.concat([str(4, title), str(6, content), enumField(15, GLOBAL_PUBLIC)]), accessToken);
  if (!r.ok) throw new Error(`CreatePost on ${host} failed: ${r.status} ${r.statusMessage}`);
}
async function postTitles(host, accessToken) {
  const r = await call(host, "GetPosts", Buffer.alloc(0), accessToken);
  if (!r.ok) throw new Error(`GetPosts on ${host} failed: ${r.status} ${r.statusMessage}`);
  return (r.fields.get(1) || []).map((p) => text(decode(p), 4)).sort();
}

/**
 * Gives a server a name and colors (ARGB `uint32`s) as its admin. `ConfigureServer` replaces the whole configuration, so
 * this fetches the current one and *appends* a `server_info` (field 1) holding just the new values: protobuf merges a
 * repeated embedded message into the earlier one field by field, so everything else stays as it was.
 */
async function brandServer(host, adminToken, { name, primary, navigation, privacyPolicy }) {
  const current = await call(host, "GetServerConfiguration", Buffer.alloc(0), adminToken);
  if (!current.ok) throw new Error(`GetServerConfiguration on ${host} failed: ${current.status} ${current.statusMessage}`);
  const colors = Buffer.concat([varintField(1, primary), varintField(2, navigation)]);
  const serverInfo = Buffer.concat([str(1, name), ...(privacyPolicy ? [str(4, privacyPolicy)] : []), bytesField(7, colors)]);
  const r = await call(host, "ConfigureServer", Buffer.concat([current.raw, bytesField(1, serverInfo)]), adminToken);
  if (!r.ok) throw new Error(`ConfigureServer on ${host} failed: ${r.status} ${r.statusMessage}`);
}

module.exports = { PASSWORD, GRPC_PORT, call, decode, text, version, createAccount, login, createPost, postTitles, brandServer };
