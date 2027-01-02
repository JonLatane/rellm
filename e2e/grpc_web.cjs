// Minimal gRPC-web client for the e2e tests: a tiny protobuf codec (just the handful of messages used) and the
// few Rellm RPCs they call. Dependency-free (Node >= 18).
const GRPC_PORT = process.env.GRPC_PORT || "80";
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
async function call(host, rpc, message = Buffer.alloc(0), accessToken, extraHeaders = {}) {
  const frame = Buffer.concat([Buffer.from([0]), (() => { const b = Buffer.alloc(4); b.writeUInt32BE(message.length); return b; })(), message]);
  const headers = { "content-type": "application/grpc-web+proto", "x-grpc-web": "1", accept: "application/grpc-web+proto" };
  if (accessToken) headers.authorization = accessToken;
  Object.assign(headers, extraHeaders);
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

/** The headers a browser adds to a request: its `User-Agent` and, for a page served from `origin` ("https://rellm.org"), `Origin`. (Node's own aren't a browser's.) */
const browserHeaders = ({ userAgent, origin }) => ({ ...(userAgent ? { "user-agent": userAgent } : {}), ...(origin ? { origin } : {}) });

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

// ---- token helpers (the auth-session test) -----------------------------------------------------------------------
/** An `ExpirableToken` (token = 1, expires_at = 2: a `Timestamp`, seconds = 1) as `{ token, expiresAt }` (epoch seconds, or undefined). */
function expirableToken(buf) {
  if (!buf) return undefined;
  const f = decode(buf);
  const expiresAt = f.get(2) ? decode(f.get(2)[0]).get(1)?.[0] ?? 0 : undefined;
  return { token: text(f, 1), expiresAt };
}
const expiresAtField = (field, epochSeconds) => (epochSeconds === undefined ? Buffer.alloc(0) : bytesField(field, varintField(1, epochSeconds)));
/** `RefreshTokenResponse` / `AccessTokenResponse` (refresh_token = 1, access_token = 2) as `{ ok, status, statusMessage, refresh, access }`. */
const tokensOf = (r) => ({ ...r, refresh: expirableToken(r.fields.get(1)?.[0]), access: expirableToken(r.fields.get(2)?.[0]) });
/**
 * `options.deviceName` names the device being signed in (`device_name` = 6 on `CreateAccountRequest`, 4 on the login requests);
 * `options.userAgent` sets the request's `User-Agent` (Node's own, "node", isn't a browser's, so the server can't describe it); `options.origin` its `Origin` (the frontend a browser page was served from).
 */
async function createAccountTokens(host, username, { deviceName, userAgent, origin } = {}) {
  const request = Buffer.concat([str(1, username), str(2, PASSWORD), ...(deviceName === undefined ? [] : [str(6, deviceName)])]);
  return tokensOf(await call(host, "CreateAccount", request, undefined, browserHeaders({ userAgent, origin })));
}
/** Logs in with a username and password, optionally asking for the refresh token to expire at `expiresAtSecs` (epoch seconds). */
async function loginTokens(host, username, password = PASSWORD, expiresAtSecs, { deviceName, userAgent, origin } = {}) {
  const request = Buffer.concat([
    str(1, username), str(2, password), expiresAtField(3, expiresAtSecs), // UsernamePasswordLoginRequest.expires_at = 3
    ...(deviceName === undefined ? [] : [str(4, deviceName)]),
  ]);
  return tokensOf(await call(host, "Login", bytesField(1, request), undefined, browserHeaders({ userAgent, origin })));
}
/** `Login` for a one-time code instead of a session (`LoginRequest.code_challenge` = 4): `code` is `RefreshTokenResponse.sign_in_code` (5)'s `code` (1). */
async function loginForCode(host, username, codeChallenge, password = PASSWORD) {
  const r = tokensOf(await call(host, "Login", Buffer.concat([bytesField(1, Buffer.concat([str(1, username), str(2, password)])), str(4, codeChallenge)])));
  return { ...r, code: r.fields.has(5) ? text(decode(r.fields.get(5)[0]), 1) : undefined };
}
/** `RedeemSignInCode` (code = 1, code_verifier = 2, device_name = 3). */
const redeemSignInCode = async (host, code, codeVerifier, { deviceName, userAgent, origin } = {}) =>
  tokensOf(await call(host, "RedeemSignInCode", Buffer.concat([str(1, code), str(2, codeVerifier), ...(deviceName === undefined ? [] : [str(3, deviceName)])]), undefined, browserHeaders({ userAgent, origin })));
/** `AccessToken` (refresh_token = 1): `refresh` is set only when the server sent a replacement refresh token. */
const accessTokenRpc = async (host, refreshToken, { deviceName, userAgent, origin } = {}) =>
  tokensOf(await call(host, "AccessToken", Buffer.concat([str(1, refreshToken), ...(deviceName === undefined ? [] : [str(3, deviceName)])]), undefined, browserHeaders({ userAgent, origin }))); // device_name = 3
/** `ResetPassword` (password = 3, current_password = 4; no user_id = the caller's own) with an access token. */
const resetPassword = (host, accessToken, password, currentPassword) =>
  call(host, "ResetPassword", Buffer.concat([str(3, password), ...(currentPassword === undefined ? [] : [str(4, currentPassword)])]), accessToken);
/** `DeleteRefreshTokens` (ids = 1, others = 2): neither = sign out of the session making the call. */
const deleteRefreshTokens = (host, accessToken, { ids = [], others } = {}) =>
  call(host, "DeleteRefreshTokens", Buffer.concat([...ids.map((id) => varintField(1, id)), ...(others ? [varintField(2, 1)] : [])]), accessToken);
/** `UpdateRefreshToken` (id = 1, device_name = 2; no id = the session making the call): renames a session's device. */
const updateRefreshToken = (host, accessToken, { id, deviceName }) =>
  call(host, "UpdateRefreshToken", Buffer.concat([...(id === undefined ? [] : [varintField(1, id)]), str(2, deviceName)]), accessToken);
/** `GetCurrentUserRefreshTokens`: `sessions` is `[{ id, isThisDevice, hasCreatedAt, expires, deviceName }]` (RefreshTokenMetadata: id = 1, expires_at = 2, device_name = 3, is_this_device = 4, created_at = 6). */
async function listSessions(host, accessToken) {
  const r = await call(host, "GetCurrentUserRefreshTokens", Buffer.alloc(0), accessToken);
  const sessions = (r.fields.get(1) || []).map((buf) => {
    const f = decode(buf);
    return { id: f.get(1)?.[0], isThisDevice: !!f.get(4)?.[0], hasCreatedAt: f.has(6), expires: f.has(2), deviceName: text(f, 3), lastActive: f.has(7) ? decode(f.get(7)[0]).get(1)?.[0] ?? 0 : undefined };
  });
  return { ...r, sessions };
}
/**
 * `GetAccountSessions` (admin only; `limit` = 1): `accounts` is `[{ userId, username, lastActive, sessions }]` (`AccountSessions`: user (an `Author`: user_id = 1,
 * username = 2) = 1, last_active_at = 2, sessions = 3, each as in `listSessions`), most recently active first; `hasMore` = field 2.
 */
async function getAccountSessions(host, accessToken, { limit } = {}) {
  const r = await call(host, "GetAccountSessions", limit === undefined ? Buffer.alloc(0) : varintField(1, limit), accessToken);
  const accounts = (r.fields.get(1) || []).map((buf) => {
    const f = decode(buf);
    const author = f.has(1) ? decode(f.get(1)[0]) : new Map();
    return {
      userId: text(author, 1), username: text(author, 2), lastActive: f.has(2) ? decode(f.get(2)[0]).get(1)?.[0] ?? 0 : undefined,
      sessions: (f.get(3) || []).map((s) => { const sf = decode(s); return { id: sf.get(1)?.[0], isThisDevice: !!sf.get(4)?.[0], deviceName: text(sf, 3), lastActive: sf.has(7) ? decode(sf.get(7)[0]).get(1)?.[0] ?? 0 : undefined }; }),
    };
  });
  return { ...r, accounts, hasMore: !!r.fields.get(2)?.[0] };
}
/**
 * `UpdateUser` as the user themself, setting their real name (`User.real_name` = 3): the current user with that one field
 * *appended* -- for a scalar protobuf takes the last value, so everything else (the validated username, visibility) stays as it was.
 */
async function setRealName(host, accessToken, realName) {
  const current = await call(host, "GetCurrentUser", Buffer.alloc(0), accessToken);
  if (!current.ok) return current;
  return call(host, "UpdateUser", Buffer.concat([current.raw, str(3, realName)]), accessToken);
}
/** `GetCurrentUser` with an access token: the cheapest authenticated call. */
const getCurrentUser = (host, accessToken) => call(host, "GetCurrentUser", Buffer.alloc(0), accessToken);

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

/** Makes `username` an Admin straight in the server's database (what `rellm set_permission <user> admin on` does). */
function grantAdmin(databaseUrl, username) {
  require("child_process").execFileSync("psql", [databaseUrl, "-v", "ON_ERROR_STOP=1", "-q", "-c",
    `UPDATE users SET permissions = permissions || '["ADMIN"]'::jsonb WHERE username = '${username.replace(/'/g, "''")}' AND NOT permissions ? 'ADMIN'`], { stdio: "inherit" });
}

/** Makes `username`'s session called `deviceName` look last active `days` days ago, straight in the server's database. */
function ageSession(databaseUrl, username, deviceName, days) {
  const quoted = (s) => `'${s.replace(/'/g, "''")}'`;
  require("child_process").execFileSync("psql", [databaseUrl, "-v", "ON_ERROR_STOP=1", "-q", "-c",
    `UPDATE user_refresh_tokens SET last_active_at = last_active_at - INTERVAL '${Number(days)} days' WHERE device_name = ${quoted(deviceName)} AND user_id = (SELECT id FROM users WHERE username = ${quoted(username)})`], { stdio: "inherit" });
}

/** `SendMessage` (to_user_id = 1, subject = 2, body_text = 3) with an access token; the new message's id is `text(result.fields, 1)`. */
const sendMessage = (host, accessToken, toUserId, subject, body) =>
  call(host, "SendMessage", Buffer.concat([str(1, toUserId), str(2, subject), str(3, body)]), accessToken);

/** Grants `username` one permission (e.g. `READ_PERSONAL_MESSAGES`, which new accounts don't have) straight in the server's database. */
function grantPermission(databaseUrl, username, permission) {
  require("child_process").execFileSync("psql", [databaseUrl, "-v", "ON_ERROR_STOP=1", "-q", "-c",
    `UPDATE users SET permissions = permissions || '["${permission}"]'::jsonb WHERE username = '${username.replace(/'/g, "''")}' AND NOT permissions ? '${permission}'`], { stdio: "inherit" });
}

/** Lets `username` store `gigabytes` of media (new accounts get 15 MB), straight in the server's database. */
function allowMediaStorage(databaseUrl, username, gigabytes) {
  require("child_process").execFileSync("psql", [databaseUrl, "-v", "ON_ERROR_STOP=1", "-q", "-c",
    `UPDATE users SET media_storage_limit_bytes = ${Number(gigabytes) * 1024 ** 3} WHERE username = '${username.replace(/'/g, "''")}'`], { stdio: "inherit" });
}

module.exports = { allowMediaStorage, str, sendMessage, grantPermission, PASSWORD, GRPC_PORT, call, decode, text, version, createAccount, login, createPost, postTitles, brandServer, createAccountTokens, loginTokens, loginForCode, redeemSignInCode, accessTokenRpc, getCurrentUser, resetPassword, deleteRefreshTokens, updateRefreshToken, listSessions, getAccountSessions, setRealName, grantAdmin, ageSession };
