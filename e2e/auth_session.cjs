#!/usr/bin/env node
// Auth-session end-to-end test: real gRPC-web against already-running Rellm servers (started by run.sh), checking the
// access/refresh token lifecycle the way a client lives it -- the flow behind "my session timed out and I had to type my
// password again". Covers:
//   * a non-expiring refresh token (what every normal login gets) keeps minting working access tokens and is never
//     rotated or shortened, however many times it is used;
//   * a refresh token that was given an expiry works until then (it used to be rejected outright), is renewed in place
//     (same token, expiry pushed out) when used near its end, and once expired is refused for good -- along with the
//     access tokens minted from it;
//   * changing a password signs out every other session (so a leaked refresh token, which never expires on its own, can
//     be cut off) while the session that made the change stays signed in;
//   * changing your own password needs the current one (an access token alone isn't proof of the owner);
//   * the sessions list shows each device, and signing out -- one session, every other, or this one -- really ends them, access
//     tokens included, and only ever the caller's own;
//   * every session is named for the device it signed in on -- what the client says, else described from the request's
//     `User-Agent` ("Firefox 127 on Android 14") -- and can be renamed (the current one by default, another by id, but only your own);
//     until it is, `AccessToken` keeps the name current (a browser or OS update), and once it has been, it doesn't;
//   * every session says when it was last active (the last time an access token was minted for it), and an admin can list every account's
//     sessions, most recently active first (`GetAccountSessions`) -- nobody else can; needs E2E_DATABASE_URLS (run.sh sets it) to make an admin;
//   * a federated sign-in's one-time code (`Login` with a `code_challenge`) comes without tokens, makes a session named for whoever
//     redeems it, only with the right verifier, and only once;
//   * five wrong passwords lock password login for that account -- even against the right one -- and a name nobody has is answered
//     and limited exactly the same way;
//   * a bad access token fails `invalid_auth_token` (the client's cue to refresh and retry) while a bad refresh token
//     fails `not_authorized` (the only cue that the session is over).
//
// Usage: HOSTS=127.0.0.2,127.0.0.3 node e2e/auth_session.cjs   (HOSTS defaults to those two)

const { PASSWORD, GRPC_PORT, call, decode, text, createAccountTokens, loginTokens, loginForCode, redeemSignInCode, accessTokenRpc, getCurrentUser, resetPassword, deleteRefreshTokens, updateRefreshToken, listSessions, getAccountSessions, grantAdmin } = require("./grpc_web.cjs");

const HOSTS = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",");
const UNAUTHENTICATED = "16";
const SHORT_LIFETIME_SECS = 4;

let failures = 0;
function check(host, name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${host}: ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const describe = (r) => `${r.status} ${r.statusMessage}`;

async function nonExpiringSession(host, run) {
  const username = `auth_session_${run}`;
  const created = await createAccountTokens(host, username);
  check(host, "a new account's refresh token has no expiry", created.refresh.expiresAt === undefined);
  check(host, "a new account's access token expires", created.access.expiresAt !== undefined);
  check(host, "the access token from CreateAccount works", (await getCurrentUser(host, created.access.token)).ok);

  // The old server rotated a non-expiring token on ~1 call in 21 and cut the old one's life to six minutes: a few dozen
  // calls would have caught it.
  const refreshToken = created.refresh.token;
  let allOk = true, noRotation = true, allWork = true;
  for (let i = 0; i < 40; i++) {
    const r = await accessTokenRpc(host, refreshToken);
    if (!r.ok) { allOk = false; console.log(`  AccessToken #${i} failed: ${describe(r)}`); break; }
    if (r.refresh) noRotation = false;
    if (!(await getCurrentUser(host, r.access.token)).ok) allWork = false;
  }
  check(host, "40 AccessToken calls all succeed", allOk);
  check(host, "a non-expiring refresh token is never rotated", noRotation);
  check(host, "every minted access token authenticates", allWork);

  const again = await loginTokens(host, username);
  check(host, "the original refresh token still works afterwards", (await accessTokenRpc(host, refreshToken)).ok);
  check(host, "a second login is an independent session", again.ok && again.refresh.token !== refreshToken);
  check(host, "logging in again didn't end the first session", (await accessTokenRpc(host, refreshToken)).ok);
  return again;
}

async function expiringSession(host, run) {
  const username = `auth_session_${run}`;
  const account = await createAccountTokens(host, username);
  if (!account.ok) { check(host, "the account for the expiring session can be created", false, describe(account)); return; }
  const expiresAtSecs = Math.floor(Date.now() / 1000) + SHORT_LIFETIME_SECS;
  // Two devices with the same short lifetime: one keeps being used (and so renewed), the other is left alone to lapse.
  const renewing = await loginTokens(host, username, PASSWORD, expiresAtSecs);
  const lapsing = await loginTokens(host, username, PASSWORD, expiresAtSecs);
  check(host, "login honors a requested refresh-token expiry", renewing.ok && renewing.refresh.expiresAt !== undefined, renewing.ok ? "" : describe(renewing));
  if (!renewing.ok || !lapsing.ok) return;

  // Used to be rejected with not_authorized (the expiry check was inverted).
  const renewed = await accessTokenRpc(host, renewing.refresh.token);
  check(host, "an unexpired expiring refresh token is accepted", renewed.ok, describe(renewed));
  if (!renewed.ok) return;
  check(host, "one near its end is renewed: the server sends it back with a new expiration", !!renewed.refresh);
  check(host, "...it is the same token, not a replacement (one token per device)", !!renewed.refresh && renewed.refresh.token === renewing.refresh.token);
  check(host, "...with a fresh, long lifetime", !!renewed.refresh && renewed.refresh.expiresAt > Date.now() / 1000 + 13 * 24 * 3600);
  // (Not refreshed here: using the lapsing token would renew it too -- its access token proves it is fine for now.)
  check(host, "the other device's access token works for now", (await getCurrentUser(host, lapsing.access.token)).ok);
  check(host, "the session still lists as one device (no second token left behind)", (await listSessions(host, renewed.access.token)).sessions.length === 3);

  await sleep((SHORT_LIFETIME_SECS + 1.5) * 1000);

  const expired = await accessTokenRpc(host, lapsing.refresh.token);
  check(host, "an expired refresh token is refused (and not revived)", !expired.ok && expired.status === UNAUTHENTICATED && expired.statusMessage === "not_authorized", describe(expired));
  const again = await accessTokenRpc(host, lapsing.refresh.token);
  check(host, "...still refused on a second try", !again.ok, describe(again));
  const orphan = await getCurrentUser(host, lapsing.access.token);
  check(host, "an access token of an expired refresh token is refused", !orphan.ok && orphan.status === UNAUTHENTICATED && orphan.statusMessage === "invalid_auth_token", describe(orphan));
  check(host, "the renewed session outlived its original expiry", (await accessTokenRpc(host, renewing.refresh.token)).ok);
  check(host, "...and so do its access tokens", (await getCurrentUser(host, renewed.access.token)).ok && (await getCurrentUser(host, renewing.access.token)).ok);
}

async function passwordChange(host, run) {
  const username = `auth_session_${run}`;
  const created = await createAccountTokens(host, username);
  const here = await loginTokens(host, username);
  const elsewhere = await loginTokens(host, username); // e.g. another device -- or someone holding a copy of a session
  const newPassword = `${PASSWORD}-changed`;

  // Proving it's the owner: an access token alone (they leak in media URLs) must not be enough to take the account over.
  const missing = await resetPassword(host, here.access.token, newPassword);
  check(host, "changing your own password without the current one is refused", !missing.ok && missing.statusMessage === "current_password_required", describe(missing));
  const wrong = await resetPassword(host, here.access.token, newPassword, `${PASSWORD}-wrong`);
  check(host, "...and so is the wrong current password", !wrong.ok && wrong.statusMessage === "incorrect_current_password", describe(wrong));
  check(host, "a refused change signs nobody out and keeps the old password", (await accessTokenRpc(host, elsewhere.refresh.token)).ok && (await loginTokens(host, username)).ok);

  const r = await resetPassword(host, here.access.token, newPassword, PASSWORD);
  check(host, "a user can change their own password (given the current one)", r.ok, describe(r));

  // The device the change was made on stays signed in...
  check(host, "the session that changed the password stays signed in", (await accessTokenRpc(host, here.refresh.token)).ok);
  check(host, "...and its access token keeps working", (await getCurrentUser(host, here.access.token)).ok);
  // ...every other session is signed out, however it got its tokens.
  for (const [name, session] of [["another login", elsewhere], ["the account's first session", created]]) {
    const refresh = await accessTokenRpc(host, session.refresh.token);
    check(host, `${name} is signed out: its refresh token is refused`, !refresh.ok && refresh.statusMessage === "not_authorized", describe(refresh));
    const access = await getCurrentUser(host, session.access.token);
    check(host, `${name} is signed out: its access token is refused`, !access.ok && access.statusMessage === "invalid_auth_token", describe(access));
  }
  check(host, "the old password no longer logs in", !(await loginTokens(host, username)).ok);
  check(host, "the new password does", (await loginTokens(host, username, newPassword)).ok);
}

async function sessionManagement(host, run) {
  const username = `auth_session_${run}`;
  const created = await createAccountTokens(host, username);
  const second = await loginTokens(host, username);
  const third = await loginTokens(host, username);

  const listed = await listSessions(host, second.access.token);
  check(host, "the sessions list shows each signed-in device", listed.ok && listed.sessions.length === 3, listed.ok ? `${listed.sessions.length} sessions` : describe(listed));
  check(host, "...marking exactly the one making the request as this device", listed.sessions.filter((s) => s.isThisDevice).length === 1);
  check(host, "...with when each signed in", listed.sessions.every((s) => s.hasCreatedAt));
  const others = listed.sessions.filter((s) => !s.isThisDevice);

  // Another account can't sign this one's devices out, or even tell they exist.
  const stranger = await createAccountTokens(host, `${username}_stranger`);
  const strangerSees = await listSessions(host, stranger.access.token);
  check(host, "another account's sessions are not listed", strangerSees.sessions.length === 1 && !strangerSees.sessions.some((s) => others.some((o) => o.id === s.id)));
  const foreign = await deleteRefreshTokens(host, stranger.access.token, { ids: [others[0].id] });
  check(host, "another account can't sign this one's session out", !foreign.ok && foreign.statusMessage === "refresh_token_not_found", describe(foreign));
  check(host, "...it is still signed in", (await accessTokenRpc(host, created.refresh.token)).ok && (await accessTokenRpc(host, third.refresh.token)).ok);

  const both = await deleteRefreshTokens(host, second.access.token, { ids: [others[0].id], others: true });
  check(host, "IDs together with 'others' are refused", !both.ok && both.statusMessage === "ids_and_others_are_mutually_exclusive", describe(both));

  // Sign one device out by id.
  const byId = await deleteRefreshTokens(host, second.access.token, { ids: [others[0].id] });
  check(host, "a session can be signed out by id", byId.ok, describe(byId));
  const after = await listSessions(host, second.access.token);
  check(host, "...and drops off the list", after.sessions.length === 2 && !after.sessions.some((s) => s.id === others[0].id));
  const aliveAfterById = [created, third].filter((t) => t.ok);
  let stillSignedIn = 0;
  for (const t of aliveAfterById) if ((await accessTokenRpc(host, t.refresh.token)).ok) stillSignedIn++;
  check(host, "...exactly one of the other two devices was signed out", stillSignedIn === 1, `${stillSignedIn} still signed in`);

  // Every other device at once.
  const rest = await deleteRefreshTokens(host, second.access.token, { others: true });
  check(host, "'sign out other devices' succeeds", rest.ok, describe(rest));
  check(host, "...leaving only this device", (await listSessions(host, second.access.token)).sessions.length === 1);
  check(host, "...whose session still works", (await accessTokenRpc(host, second.refresh.token)).ok);
  check(host, "...while the others' tokens are refused", !(await accessTokenRpc(host, created.refresh.token)).ok && !(await accessTokenRpc(host, third.refresh.token)).ok);

  // Signing out: the copy of the tokens a client had stops working, access token included.
  const out = await deleteRefreshTokens(host, second.access.token);
  check(host, "signing out succeeds", out.ok, describe(out));
  const refused = await accessTokenRpc(host, second.refresh.token);
  check(host, "...and the refresh token is dead", !refused.ok && refused.statusMessage === "not_authorized", describe(refused));
  const dead = await getCurrentUser(host, second.access.token);
  check(host, "...and so is its access token", !dead.ok && dead.statusMessage === "invalid_auth_token", describe(dead));
  check(host, "the account itself is untouched: it can log in again", (await loginTokens(host, username)).ok);
}

const FIREFOX_ON_ANDROID = "Mozilla/5.0 (Android 14; Mobile; rv:127.0) Gecko/127.0 Firefox/127.0";
const CHROME_ON_WINDOWS = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

async function deviceNames(host, run) {
  const username = `auth_session_${run}`;
  // A client that names its device (the Tamagui and Flutter apps do) is believed -- tidied up -- even when it also sends a browser's User-Agent.
  const named = await createAccountTokens(host, username, { deviceName: "  Rellm Tamagui App on Chrome\u0000 ", userAgent: CHROME_ON_WINDOWS });
  check(host, "an account created with a device name signs in", named.ok, describe(named));
  // One that doesn't (the Elm SPA) is described from its User-Agent.
  const described = await loginTokens(host, username, PASSWORD, undefined, { userAgent: FIREFOX_ON_ANDROID });
  // ...and one that is neither a browser nor named has no name at all, which is fine.
  const unnamed = await loginTokens(host, username, PASSWORD, undefined, { userAgent: "curl/8.5.0" });
  const overlong = await loginTokens(host, username, PASSWORD, undefined, { deviceName: "x".repeat(500) });

  const listed = await listSessions(host, described.access.token);
  const nameOf = (tokens) => {
    // (A session is told apart by being the one whose own access token lists it as this device.)
    return listSessions(host, tokens.access.token).then((l) => l.sessions.find((s) => s.isThisDevice)?.deviceName);
  };
  check(host, "a device name sent at sign-up is recorded, tidied", (await nameOf(named)) === "Rellm Tamagui App on Chrome", String(await nameOf(named)));
  check(host, "an unnamed browser sign-in is described from its User-Agent", (await nameOf(described)) === "Firefox 127 on Android 14", String(await nameOf(described)));
  check(host, "a sign-in that is neither named nor a browser has no name", (await nameOf(unnamed)) === undefined, String(await nameOf(unnamed)));
  check(host, "an overlong name is cut to 100 characters, not refused", overlong.ok && (await nameOf(overlong))?.length === 100);
  check(host, "the list says each device's name", listed.ok && listed.sessions.length === 4 && listed.sessions.filter((s) => s.deviceName).length === 3, describe(listed));

  // Rename: this session by default...
  const renamedSelf = await updateRefreshToken(host, described.access.token, { deviceName: "  Pixel in my pocket " });
  check(host, "the current session can be renamed", renamedSelf.ok, describe(renamedSelf));
  check(host, "...and the name is tidied and shown", (await nameOf(described)) === "Pixel in my pocket");
  // ...or another of your own by id.
  const others = (await listSessions(host, described.access.token)).sessions.filter((s) => !s.isThisDevice);
  const target = others.find((s) => s.deviceName === undefined);
  const renamedOther = await updateRefreshToken(host, described.access.token, { id: target.id, deviceName: "The old tablet" });
  check(host, "another of your sessions can be renamed by id", renamedOther.ok && (await nameOf(unnamed)) === "The old tablet", describe(renamedOther));

  // Not someone else's, not too long, and an empty name clears it.
  const stranger = await createAccountTokens(host, `${username}_stranger`);
  const foreign = await updateRefreshToken(host, stranger.access.token, { id: target.id, deviceName: "Mine now" });
  check(host, "another account can't rename this one's session", !foreign.ok && foreign.statusMessage === "refresh_token_not_found", describe(foreign));
  check(host, "...and it kept its name", (await nameOf(unnamed)) === "The old tablet");
  const tooLong = await updateRefreshToken(host, described.access.token, { deviceName: "x".repeat(101) });
  check(host, "a name over 100 characters is refused", !tooLong.ok && tooLong.statusMessage === "device_name_too_long_max_100", describe(tooLong));
  check(host, "...and changed nothing", (await nameOf(described)) === "Pixel in my pocket");
  const cleared = await updateRefreshToken(host, described.access.token, { deviceName: "   " });
  check(host, "an empty name clears it", cleared.ok && (await nameOf(described)) === undefined, describe(cleared));
  // Until renamed by the user, the name follows the device: the next AccessToken says what it is now.
  const updated = await loginTokens(host, username, PASSWORD, undefined, { userAgent: FIREFOX_ON_ANDROID });
  const FIREFOX_128 = FIREFOX_ON_ANDROID.replaceAll("127", "128");
  check(host, "(a fresh session is named from its browser)", (await nameOf(updated)) === "Firefox 127 on Android 14");
  const refreshed = await accessTokenRpc(host, updated.refresh.token, { userAgent: FIREFOX_128 });
  check(host, "an AccessToken request from an updated browser renames the session", refreshed.ok && (await nameOf({ access: refreshed.access })) === "Firefox 128 on Android 14", describe(refreshed));
  const sentName = await accessTokenRpc(host, updated.refresh.token, { deviceName: " Rellm Tamagui App (Firefox 129 on Android 14) ", userAgent: FIREFOX_128 });
  check(host, "...and a name the client sends wins over its User-Agent, tidied", sentName.ok && (await nameOf({ access: sentName.access })) === "Rellm Tamagui App (Firefox 129 on Android 14)");
  const silent = await accessTokenRpc(host, updated.refresh.token, { userAgent: "curl/8.5.0" });
  check(host, "...but one that says nothing doesn't un-name it", silent.ok && (await nameOf({ access: silent.access })) === "Rellm Tamagui App (Firefox 129 on Android 14)");
  await updateRefreshToken(host, updated.access.token, { deviceName: "Jon's phone" });
  const afterRename = await accessTokenRpc(host, updated.refresh.token, { userAgent: FIREFOX_ON_ANDROID.replaceAll("127", "130") });
  check(host, "once the user renames the session, a refresh no longer changes its name", afterRename.ok && (await nameOf({ access: afterRename.access })) === "Jon's phone");

  // Through another site's frontend: the browser's `Origin` says which, and the name says "via" it -- unless it is this server's own frontend.
  // As a browser writes it: without the port when that is http's own.
  const ownOrigin = new URL(`http://${host}:${GRPC_PORT}`).origin;
  const viaOther = await loginTokens(host, username, PASSWORD, undefined, { userAgent: FIREFOX_ON_ANDROID, origin: "https://rellm.org" });
  check(host, "a sign-in through another frontend is named via it", (await nameOf(viaOther)) === "Firefox 127 on Android 14 via rellm.org", String(await nameOf(viaOther)));
  const viaOwn = await loginTokens(host, username, PASSWORD, undefined, { userAgent: FIREFOX_ON_ANDROID, origin: ownOrigin });
  check(host, "...but one through this server's own frontend is not", (await nameOf(viaOwn)) === "Firefox 127 on Android 14", String(await nameOf(viaOwn)));
  const viaBackend = await loginTokens(host, username, PASSWORD, undefined, { userAgent: FIREFOX_ON_ANDROID, origin: "https://not a host" });
  check(host, "an Origin that isn't a plain host is ignored", (await nameOf(viaBackend)) === "Firefox 127 on Android 14", String(await nameOf(viaBackend)));
  // `/auth/from` on the receiving frontend refreshes the token the other frontend's page made, so the name follows where it is used.
  const moved = await accessTokenRpc(host, viaOwn.refresh.token, { userAgent: FIREFOX_ON_ANDROID, origin: "https://jonline.io" });
  check(host, "an AccessToken request from another frontend renames the session to be via it", moved.ok && (await nameOf({ access: moved.access })) === "Firefox 127 on Android 14 via jonline.io", describe(moved));
  const sentViaName = await loginTokens(host, username, PASSWORD, undefined, { deviceName: "Rellm Flutter App", userAgent: FIREFOX_ON_ANDROID, origin: "https://rellm.org" });
  check(host, "a name the client sends gets no via", (await nameOf(sentViaName)) === "Rellm Flutter App");

  const signedOut = await updateRefreshToken(host, "f".repeat(128), { deviceName: "Nope" });
  check(host, "renaming needs a signed-in session", !signedOut.ok && signedOut.status === UNAUTHENTICATED, describe(signedOut));
}

async function lastActive(host, hostIndex, run) {
  const username = `auth_session_${run}`;
  const first = await createAccountTokens(host, username);
  const sessionOf = async (tokens) => (await listSessions(host, tokens.access.token)).sessions.find((s) => s.isThisDevice);
  const before = await sessionOf(first);
  check(host, "a session has a last active time from the moment it signs in", before.lastActive !== undefined && before.lastActive > 0);
  await sleep(1300);
  const refreshed = await accessTokenRpc(host, first.refresh.token);
  const after = await sessionOf(refreshed);
  check(host, "minting an access token for it makes it more recently active", after.lastActive > before.lastActive, `${before.lastActive} -> ${after.lastActive}`);
  const second = await loginTokens(host, username);
  const sessions = (await listSessions(host, second.access.token)).sessions;
  check(host, "the list has the most recently active session first", sessions[0].lastActive >= sessions[1].lastActive && sessions[0].isThisDevice);

  // Admin view: every account with sessions.
  const stranger = await createAccountTokens(host, `${username}_stranger`);
  const refused = await getAccountSessions(host, stranger.access.token);
  check(host, "an account that isn't an admin can't list everyone's sessions", !refused.ok && refused.statusMessage === "permission_ADMIN_required", describe(refused));
  const anonymous = await getAccountSessions(host, undefined);
  check(host, "nor can an anonymous caller", !anonymous.ok && anonymous.status === UNAUTHENTICATED, describe(anonymous));
  const databaseUrl = (process.env.E2E_DATABASE_URLS || "").split(",")[hostIndex];
  if (!databaseUrl) { console.log(`(no database URL for ${host}: skipping the admin checks)`); return; }
  const adminName = `${username}_admin`;
  const admin = await createAccountTokens(host, adminName);
  grantAdmin(databaseUrl, adminName);
  await sleep(1200);
  const bump = await accessTokenRpc(host, first.refresh.token); // the first account is the most recently active of ours
  const listed = await getAccountSessions(host, admin.access.token);
  check(host, "an admin can list every account's sessions", listed.ok && listed.accounts.length >= 3, describe(listed));
  const names = listed.accounts.map((a) => a.username);
  check(host, "...most recently active account first", names.indexOf(username) < names.indexOf(adminName) && names.indexOf(adminName) < names.indexOf(`${username}_stranger`), names.slice(0, 6).join());
  const mine = listed.accounts.find((a) => a.username === username);
  check(host, "...each with its sessions", mine.sessions.length === 2 && mine.lastActive >= Math.max(...mine.sessions.map((s) => s.lastActive)), JSON.stringify(mine.sessions));
  const ownAccount = listed.accounts.find((a) => a.username === adminName);
  check(host, "...marking only the admin's own session as this device", ownAccount.sessions.filter((s) => s.isThisDevice).length === 1 && listed.accounts.flatMap((a) => a.sessions).filter((s) => s.isThisDevice).length === 1);
  const capped = await getAccountSessions(host, admin.access.token, { limit: 2 });
  check(host, "a limit caps the list and says there is more", capped.ok && capped.accounts.length === 2 && capped.hasMore, `${capped.accounts.length} accounts, hasMore=${capped.hasMore}`);
  check(host, "(the bump)", bump.ok);
}

async function loginThrottling(host, run) {
  const username = `auth_session_${run}`;
  await createAccountTokens(host, username);
  const bystander = `auth_session_${run}_bystander`;
  await createAccountTokens(host, bystander);
  const ghost = `auth_session_${run}_nobody`;
  const THROTTLED = "8"; // gRPC RESOURCE_EXHAUSTED

  // Wrong passwords are answered as such five times...
  for (let i = 0; i < 5; i++) {
    const r = await loginTokens(host, username, `${PASSWORD}-wrong-${i}`);
    if (r.ok || r.statusMessage !== "invalid_username_or_password") { check(host, "a wrong password is refused as one", false, describe(r)); return; }
  }
  // ...then the account stops answering -- even to the right password.
  const locked = await loginTokens(host, username, PASSWORD);
  check(host, "five wrong passwords lock password login, even against the right one", !locked.ok && locked.status === THROTTLED && locked.statusMessage === "too_many_attempts", describe(locked));
  check(host, "...but only for that account", (await loginTokens(host, bystander, PASSWORD)).ok);

  // A name nobody has is limited just the same, and answered the same until then (so the limit tells nothing about who exists).
  const answers = [];
  for (let i = 0; i < 5; i++) answers.push((await loginTokens(host, ghost, `${PASSWORD}-wrong-${i}`)).statusMessage);
  check(host, "a name nobody has is answered exactly like a wrong password", answers.every((m) => m === "invalid_username_or_password"), answers.join(","));
  const ghostLocked = await loginTokens(host, ghost, `${PASSWORD}-wrong-again`);
  check(host, "...and locked out after the same five", !ghostLocked.ok && ghostLocked.statusMessage === "too_many_attempts", describe(ghostLocked));
}

async function badTokens(host) {
  const bogusAccess = await getCurrentUser(host, "0".repeat(256));
  check(host, "an unknown access token fails invalid_auth_token", !bogusAccess.ok && bogusAccess.status === UNAUTHENTICATED && bogusAccess.statusMessage === "invalid_auth_token", describe(bogusAccess));
  const bogusRefresh = await accessTokenRpc(host, "0".repeat(1024));
  check(host, "an unknown refresh token fails not_authorized", !bogusRefresh.ok && bogusRefresh.status === UNAUTHENTICATED && bogusRefresh.statusMessage === "not_authorized", describe(bogusRefresh));
  const anonymous = await call(host, "GetServiceVersion");
  check(host, "anonymous calls still work", anonymous.ok);
}

async function signInCodes(host, run) {
  const { createHash, randomBytes } = require("crypto");
  const username = `auth_session_${run}`;
  const account = await createAccountTokens(host, username);
  const verifier = randomBytes(32).toString("base64url");
  const challenge = createHash("sha256").update(verifier).digest("base64url");
  const signedIn = await loginForCode(host, username, challenge);
  check(host, "a login with a code challenge answers a code and no tokens", signedIn.ok && !!signedIn.code && !signedIn.refresh && !signedIn.access, describe(signedIn));
  check(host, "...and makes no session yet", (await listSessions(host, account.access.token)).sessions.length === 1);
  const refused = (r) => !r.ok && r.statusMessage === "sign_in_code_invalid";
  check(host, "the code is no good without the verifier", refused(await redeemSignInCode(host, signedIn.code, challenge)));
  const redeemed = await redeemSignInCode(host, signedIn.code, verifier, { deviceName: "Another Site" });
  check(host, "with it, the code is good for a session", redeemed.ok && (await getCurrentUser(host, redeemed.access.token)).ok, describe(redeemed));
  check(host, "...named for whoever redeemed it", (await listSessions(host, account.access.token)).sessions.some((s) => s.deviceName === "Another Site"));
  check(host, "a code works only once", refused(await redeemSignInCode(host, signedIn.code, verifier)));
  const malformed = await loginForCode(host, username, "abc");
  check(host, "a malformed challenge is refused", !malformed.ok && malformed.statusMessage === "code_challenge_invalid", describe(malformed));
}

(async () => {
  const run = Date.now().toString(36); // unique names, so a rerun against un-reset databases still passes
  await Promise.all(HOSTS.map(async (host, i) => {
    await nonExpiringSession(host, `${run}_${i}_a`);
    await badTokens(host);
    await passwordChange(host, `${run}_${i}_c`);
    await sessionManagement(host, `${run}_${i}_d`);
    await deviceNames(host, `${run}_${i}_f`);
    await lastActive(host, i, `${run}_${i}_g`);
    await signInCodes(host, `${run}_${i}_h`);
    await loginThrottling(host, `${run}_${i}_e`);
  }));
  // Separately (they sleep for the refresh token's short lifetime), and in parallel across servers.
  await Promise.all(HOSTS.map((host, i) => expiringSession(host, `${run}_${i}_b`)));

  console.log(failures ? `\n${failures} check(s) failed` : "\nall auth-session checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
