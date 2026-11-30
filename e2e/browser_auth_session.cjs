#!/usr/bin/env node
// Browser half of the auth-session end-to-end test: the real Elm SPA, signed in as an account whose stored tokens are in
// various states, against a real Rellm server (nothing stubbed; started by run.sh). What matters is when the app decides
// the account "needs its password again" -- it must do that only when the server rejects the *refresh* token:
//
//   1. an access token the server doesn't accept although the app thinks it is fresh (clock skew, swept early): the app
//      refreshes it with the refresh token and carries on -- it used to flag the account, i.e. ask for the password;
//   2. a refresh token the server doesn't know (revoked, expired): the account is flagged and disabled;
//   3. an expired access token while the server can't be reached: the account is left alone, to retry later;
//   4. a session left open and idle: the app renews the access token before it runs out (it's embedded in avatar and
//      private-media URLs, which nothing else would renew) -- checked by jumping a fake clock forward.
//
// Needs Playwright, like browser_multi_server.cjs.
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2,127.0.0.3 node e2e/browser_auth_session.cjs

const { createAccountTokens, decode, text, GRPC_PORT } = require("./grpc_web.cjs");

const HOST = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",")[0];
const ELM_URL = process.env.ELM_URL || "http://localhost:1234";

let chromium;
try {
  ({ chromium } = require("playwright"));
} catch {
  console.error('Playwright is not installed: run `npm i playwright && npx playwright install chromium`, or set E2E_SKIP_BROWSER=1');
  process.exit(2);
}

let failures = 0;
function check(name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** The persisted `rellmState` (what AccountsPanel writes on every change), as the page currently has it. */
const storedState = (page) => page.evaluate(() => JSON.parse(localStorage.getItem("rellmState") || "{}"));

/**
 * Opens the app signed in as `account` (its tokens replaced by `tokens`), waits until it has settled and returns what it
 * did: the stored account afterwards and the `AccessToken` calls it made.
 */
async function openSignedIn(browser, account, tokens, { blockAccessToken = false, idleMs = 0 } = {}) {
  const state = {
    accounts: [{
      server: HOST, userId: account.userId, username: account.username, enabled: true, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
      refreshToken: { token: tokens.refresh, expiresAt: null },
      accessToken: { token: tokens.access, expiresAt: tokens.accessExpiresAtMs },
    }],
    servers: [{ frontendHost: HOST, enabled: true, sortOrder: 0, lastConnection: { backendHost: HOST, port: Number(GRPC_PORT), tls: false } }],
  };
  const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
  await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, state);
  const page = await context.newPage();
  const calls = [];
  page.on("request", (r) => { const m = r.url().match(/\/rellm\.Rellm\/(\w+)$/); if (m) calls.push(m[1]); });
  if (blockAccessToken) await page.route("**/rellm.Rellm/AccessToken", (route) => route.abort());
  if (idleMs) await page.clock.install(); // the page's timers can now be jumped forward (real time keeps flowing too)
  await page.goto(`${ELM_URL}/posts`);
  // Startup re-checks every account (GetCurrentUser, refreshing the access token first if needed); give it time to finish.
  await page.waitForResponse((r) => r.url().endsWith("/rellm.Rellm/GetCurrentUser") || r.url().endsWith("/rellm.Rellm/AccessToken"), { timeout: 30000 }).catch(() => {});
  await sleep(4000);
  if (idleMs) {
    calls.length = 0; // only what the idle app does by itself from here on
    await page.clock.fastForward(idleMs);
    await sleep(4000);
  }
  const stored = (await storedState(page)).accounts?.[0];
  await context.close();
  return { stored, calls };
}

(async () => {
  const run = Date.now().toString(36);
  const created = await createAccountTokens(HOST, `browser_auth_${run}`);
  const account = { userId: text(decode(created.fields.get(3)[0]), 1), username: `browser_auth_${run}` };
  const good = { refresh: created.refresh.token, access: created.access.token };
  const inAnHour = Date.now() + 3600 * 1000;
  const browser = await chromium.launch();

  // 1. The app believes its access token is good for an hour; the server doesn't know it.
  {
    const bogus = "f".repeat(256);
    const { stored, calls } = await openSignedIn(browser, account, { ...good, access: bogus, accessExpiresAtMs: inAnHour });
    check("a rejected access token is replaced using the refresh token (AccessToken was called)", calls.includes("AccessToken"), calls.join(","));
    check("...and the account is NOT asked for its password", stored && stored.needsPassword === false && stored.enabled === true, JSON.stringify(stored && { needsPassword: stored.needsPassword, enabled: stored.enabled }));
    check("...with the new access token stored", stored && stored.accessToken.token !== bogus && stored.accessToken.token !== good.access);
    check("...and the refresh token untouched", stored && stored.refreshToken.token === good.refresh);
  }

  // 2. The server doesn't know the refresh token: that, and only that, ends the session.
  {
    const { stored } = await openSignedIn(browser, account, { refresh: "e".repeat(1024), access: "f".repeat(256), accessExpiresAtMs: inAnHour });
    check("a rejected refresh token flags the account as needing its password", stored && stored.needsPassword === true, JSON.stringify(stored && { needsPassword: stored.needsPassword }));
    check("...and disables it", stored && stored.enabled === false);
  }

  // 3. An expired access token, and the server can't be asked for a new one right now.
  {
    const { stored, calls } = await openSignedIn(browser, account, { ...good, accessExpiresAtMs: Date.now() - 60 * 1000 }, { blockAccessToken: true });
    check("(the AccessToken call was attempted)", calls.includes("AccessToken"), calls.join(","));
    check("a network failure while refreshing does not ask for the password", stored && stored.needsPassword === false && stored.enabled === true, JSON.stringify(stored && { needsPassword: stored.needsPassword, enabled: stored.enabled }));
  }

  // 4. Idle: the access token is fine for now (8 minutes left) but won't be by the time the app next looks.
  {
    const soon = Date.now() + 8 * 60 * 1000;
    const { stored, calls } = await openSignedIn(browser, account, { ...good, accessExpiresAtMs: soon }, { idleMs: 5 * 60 * 1000 + 5000 });
    check("an idle app renews an access token that is about to run out", calls.includes("AccessToken"), calls.join(","));
    check("...storing the new one, and staying signed in", stored && stored.accessToken.token !== good.access && stored.accessToken.expiresAt > soon && stored.needsPassword === false, JSON.stringify(stored && stored.accessToken && { expiresAt: stored.accessToken.expiresAt, soon }));
  }

  // 5. Everything fine: nothing needs refreshing, nothing is flagged.
  {
    const { stored, calls } = await openSignedIn(browser, account, { ...good, accessExpiresAtMs: inAnHour });
    check("a good session stays signed in", stored && stored.needsPassword === false && stored.enabled === true);
    check("...without a needless token refresh", !calls.includes("AccessToken"), calls.join(","));
  }

  await browser.close();
  console.log(failures ? `\n${failures} browser auth check(s) failed` : "\nall browser auth checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
