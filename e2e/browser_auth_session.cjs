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
//      private-media URLs, which nothing else would renew) -- checked by jumping a fake clock forward;
//   5. removing an account in the app ends its session on the server (the copy of its tokens stops working);
//   6. the profile page lists the owner's devices and signs them out, and changing a password asks for the current one;
//   7. the /sessions page lists each signed-in account's devices by name, marks this one, renames a device (really: on the server)
//      and signs the others out -- those not active for a month by a button of their own.
//   8. "Sign in from <server>": the one-time code a server's own page hands back signs in on another site, and so do the encrypted
//      tokens of the flow from before those codes.
//
// Needs Playwright, like browser_multi_server.cjs.
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2,127.0.0.3 node e2e/browser_auth_session.cjs

const { createAccountTokens, loginTokens, accessTokenRpc, deleteRefreshTokens, listSessions, setRealName, grantAdmin, ageSession, PASSWORD, decode, text, GRPC_PORT } = require("./grpc_web.cjs");

const HOST = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",")[0];
const HOST_B = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",")[1];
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

/** Opens the app (a new browser context) with `account` signed in using `tokens`; returns the page and what it calls. */
async function openApp(browser, account, tokens, { blockAccessToken = false, idleMs = 0, enabled = true, realName = "" } = {}) {
  const state = {
    accounts: [{
      server: HOST, userId: account.userId, username: account.username, enabled, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName, mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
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
  return { context, page, calls };
}

/**
 * Opens the app signed in as `account` (its tokens replaced by `tokens`), waits until it has settled and returns what it
 * did: the stored account afterwards and the `AccessToken` calls it made.
 */
async function openSignedIn(browser, account, tokens, options = {}) {
  const { context, page, calls } = await openApp(browser, account, tokens, options);
  if (options.idleMs) {
    calls.length = 0; // only what the idle app does by itself from here on
    await page.clock.fastForward(options.idleMs);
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

  // 5. Signing out: removing the account in the UI ends its session on the server too, so a copy of its tokens
  //    (a browser profile on a shared computer) stops working.
  {
    const mine = await createAccountTokens(HOST, `browser_signout_${run}`);
    const tokens = { refresh: mine.refresh.token, access: mine.access.token, accessExpiresAtMs: inAnHour };
    const who = { userId: text(decode(mine.fields.get(3)[0]), 1), username: `browser_signout_${run}` };
    const { context, page, calls } = await openApp(browser, who, tokens);
    check("(before signing out) the session works", (await accessTokenRpc(HOST, tokens.refresh)).ok);
    const callsBefore = calls.length;
    await page.locator(".accounts-menu-row button").first().click();
    await page.locator(".remove-btn:not([disabled])").first().click(); // (a server with accounts on it has a disabled one)
    await page.locator(".confirm-delete-button").click();
    // (The request goes out the moment the dialog is confirmed, so watch the list of calls rather than wait for a request.)
    for (let i = 0; i < 30 && !calls.includes("DeleteRefreshTokens"); i++) await sleep(500);
    check("removing an account in the app calls DeleteRefreshTokens", calls.includes("DeleteRefreshTokens"), calls.slice(callsBefore).join(","));
    await sleep(2000);
    const refused = await accessTokenRpc(HOST, tokens.refresh);
    check("...so the removed account's refresh token no longer works on the server", !refused.ok && refused.statusMessage === "not_authorized", `${refused.status} ${refused.statusMessage}`);
    check("...and the app forgot the account", ((await storedState(page)).accounts || []).length === 0);
    await context.close();
  }

  // 6. The profile page: the owner's signed-in devices, and the current-password rule on "Reset Password".
  {
    const name = `browser_profile_${run}`;
    const mine = await createAccountTokens(HOST, name);
    const tokens = { refresh: mine.refresh.token, access: mine.access.token, accessExpiresAtMs: inAnHour };
    const who = { userId: text(decode(mine.fields.get(3)[0]), 1), username: name };
    const otherA = await loginTokens(HOST, name); // two more devices
    const otherB = await loginTokens(HOST, name);
    const { context, page } = await openApp(browser, who, tokens);
    await page.goto(`${ELM_URL}/${name}@${HOST}`);

    // Signed-in devices.
    await page.locator("h2", { hasText: "Signed-In Devices" }).click({ timeout: 30000 });
    const rows = page.locator(".profile-session-row");
    await rows.first().waitFor({ timeout: 15000 }).catch(() => {});
    check("the profile lists each signed-in device", (await rows.count()) === 3, `${await rows.count()} rows`);
    check("...marking this one", (await page.locator(".profile-session-this-device").count()) === 1);
    await page.locator(".profile-session-sign-out").first().click();
    await page.locator(".confirm-delete-button").click(); // (every sign-out asks first)
    await page.waitForFunction(() => document.querySelectorAll(".profile-session-row").length === 2, null, { timeout: 15000 }).catch(() => {});
    check("signing a device out drops it from the list", (await rows.count()) === 2, `${await rows.count()} rows`);
    const aAlive = (await accessTokenRpc(HOST, otherA.refresh.token)).ok;
    const bAlive = (await accessTokenRpc(HOST, otherB.refresh.token)).ok;
    check("...and ends exactly that device's session on the server", aAlive !== bAlive, `a alive: ${aAlive}, b alive: ${bAlive}`);

    // Changing the password needs the current one.
    await page.locator(".profile-account-actions-reset-toggle").click();
    const current = page.locator('input[name="current-password"]');
    const fresh = page.locator('input[name="new-password"]');
    const submit = page.locator('.profile-account-actions button[type="submit"]');
    check("Reset Password asks for the current password", await current.isVisible());
    await fresh.fill(`${PASSWORD}-changed`);
    check("...and won't submit without it", await submit.isDisabled());
    await current.fill(`${PASSWORD}-wrong`);
    await submit.click();
    const wrongShown = await page.getByText("That isn't your current password.").waitFor({ timeout: 15000 }).then(() => true, () => false);
    check("a wrong current password is explained, not silently refused", wrongShown);
    check("...and changed nothing: this session still works", (await accessTokenRpc(HOST, tokens.refresh)).ok);
    await current.fill(PASSWORD);
    await submit.click();
    await page.locator(".profile-account-actions.is-closed").waitFor({ timeout: 20000 }).catch(() => {});
    check("the right current password changes it", (await page.locator(".profile-account-actions.is-closed").count()) === 1);
    check("...and this device stays signed in", (await accessTokenRpc(HOST, tokens.refresh)).ok);
    check("...while the other devices were signed out", !(await accessTokenRpc(HOST, otherA.refresh.token)).ok && !(await accessTokenRpc(HOST, otherB.refresh.token)).ok);
    await context.close();
  }

  // 7. The /sessions page.
  {
    const name = `browser_sessions_${run}`;
    const mine = await createAccountTokens(HOST, name);
    const tokens = { refresh: mine.refresh.token, access: mine.access.token, accessExpiresAtMs: inAnHour };
    const who = { userId: text(decode(mine.fields.get(3)[0]), 1), username: name };
    const phone = await loginTokens(HOST, name, PASSWORD, undefined, { deviceName: "Rellm Flutter App on Android" });
    const laptop = await loginTokens(HOST, name, PASSWORD, undefined, { userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15" });
    const { context, page } = await openApp(browser, who, tokens);
    // The Accounts panel links to the page (centered, at the foot of the account list), and following it opens the page and closes the panel.
    await page.goto(`${ELM_URL}/posts`);
    await page.locator(".accounts-menu-row button").first().click();
    const manage = page.locator(".accounts-manage-sessions-link");
    await manage.waitFor({ timeout: 15000 }).catch(() => {});
    check("the Accounts panel has a 'Manage Sessions...' link while signed in", (await manage.count()) === 1 && (await manage.textContent()) === "Manage Sessions...");
    await manage.click();
    await page.waitForURL(/\/sessions$/, { timeout: 15000 }).catch(() => {});
    check("...which leads to the sessions page", /\/sessions$/.test(page.url()));
    const rows = page.locator(".sessions-row");
    await rows.first().waitFor({ timeout: 30000 }).catch(() => {});
    check("the sessions page lists each signed-in device", (await rows.count()) === 3, `${await rows.count()} rows`);
    const shown = await rows.locator(".sessions-device-name").allTextContents();
    check("...each by the name it signed in with (a client's own, else described from the browser)", shown.includes("Rellm Flutter App on Android") && shown.includes("Safari 17 on macOS"), shown.join(" | "));
    check("...this one first and marked, with no way to sign itself out here", (await rows.first().locator(".sessions-this-device").count()) === 1 && (await rows.first().getByText("Sign Out", { exact: true }).count()) === 0);

    // The account's section is open to start with, and collapses and reopens (animated: the body stays in the page).
    const section = page.locator(".sessions-account .expandable-section-content").first();
    check("the account's sessions section starts open", (await section.getAttribute("class")).includes("is-open"));
    await page.locator(".sessions-account .expandable-section-title").first().click();
    await page.waitForFunction(() => document.querySelector(".sessions-account .expandable-section-content.is-closed"), null, { timeout: 5000 }).catch(() => {});
    check("clicking its header collapses it (the rows stay in the page, for the animation)", (await section.getAttribute("class")).includes("is-closed") && (await rows.count()) === 3);
    await page.locator(".sessions-account .expandable-section-title").first().click();
    await page.waitForFunction(() => document.querySelector(".sessions-account .expandable-section-content.is-open"), null, { timeout: 5000 }).catch(() => {});
    check("...and clicking it again reopens it", (await section.getAttribute("class")).includes("is-open"));

    // Rename this device in the page.
    await rows.first().getByText("Rename", { exact: true }).click();
    await rows.first().locator(".sessions-rename-input").fill("  The kitchen laptop ");
    await rows.first().getByText("Save", { exact: true }).click();
    await rows.first().locator(".sessions-device-name", { hasText: "The kitchen laptop" }).waitFor({ timeout: 15000 }).catch(() => {});
    check("renaming a device shows the new name", (await rows.first().locator(".sessions-device-name").textContent()) === "The kitchen laptop");
    const onServer = await listSessions(HOST, tokens.access);
    check("...and the server has it, tidied", onServer.sessions.find((s) => s.isThisDevice)?.deviceName === "The kitchen laptop");

    // Start renaming another one, then cancel: nothing changes.
    const other = rows.filter({ hasText: "Rellm Flutter App on Android" });
    await other.getByText("Rename", { exact: true }).click();
    await other.locator(".sessions-rename-input").fill("Phone");
    await other.getByText("Cancel", { exact: true }).click();
    await other.locator(".sessions-rename-input").waitFor({ state: "detached", timeout: 15000 }).catch(() => {});
    check("cancelling a rename changes nothing", (await other.locator(".sessions-device-name").textContent()) === "Rellm Flutter App on Android" && (await other.locator(".sessions-rename-input").count()) === 0);

    // Sign one other device out.
    // (Every sign-out asks first; cancelling does nothing.)
    const dialog = page.locator(".confirm-delete-button");
    await other.getByText("Sign Out", { exact: true }).click();
    await dialog.waitFor({ timeout: 15000 });
    await page.locator(".confirm-delete-modal").getByText("Cancel", { exact: true }).click();
    await sleep(1000);
    check("cancelling a sign-out leaves the device signed in", (await rows.count()) === 3 && (await accessTokenRpc(HOST, phone.refresh.token)).ok);
    await other.getByText("Sign Out", { exact: true }).click();
    await dialog.click();
    await page.waitForFunction(() => document.querySelectorAll(".sessions-row").length === 2, null, { timeout: 15000 }).catch(() => {});
    check("signing a device out drops it from the page", (await rows.count()) === 2, `${await rows.count()} rows`);
    check("...and ends that session on the server, not the other", !(await accessTokenRpc(HOST, phone.refresh.token)).ok && (await accessTokenRpc(HOST, laptop.refresh.token)).ok);

    // One not active for a month gets a button above it that signs out just such sessions. (The page polls, so it turns up by itself.)
    const databaseUrl = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
    if (databaseUrl) {
      const inactive = page.getByText("Sign Out Sessions Inactive For A Month", { exact: true });
      check("with every session in use there is no button for inactive ones", (await inactive.count()) === 0);
      const tablet = await loginTokens(HOST, name, PASSWORD, undefined, { deviceName: "Old tablet" });
      ageSession(databaseUrl, name, "Old tablet", 40);
      await inactive.waitFor({ timeout: 25000 }).catch(() => {});
      const listed = await page.locator(".sessions-device-name, .sessions-sign-out-others, .sessions-sign-out-inactive").allTextContents();
      check("a session not active for a month has the button right above it", listed.indexOf("Old tablet") === listed.indexOf("Sign Out Sessions Inactive For A Month") + 1 && listed.length === 5, listed.join(" | "));
      check("...and 'Sign Out Everywhere Else' is right below this device", listed.indexOf("Sign Out Everywhere Else") === 1, listed.join(" | "));
      await inactive.click();
      await dialog.click();
      await page.waitForFunction(() => document.querySelectorAll(".sessions-row").length === 2 && !document.querySelector(".sessions-sign-out-inactive"), null, { timeout: 15000 }).catch(() => {});
      check("...which signs it out and goes away", (await rows.count()) === 2 && (await inactive.count()) === 0, `${await rows.count()} rows`);
      check("...on the server too, leaving the sessions in use", !(await accessTokenRpc(HOST, tablet.refresh.token)).ok && (await accessTokenRpc(HOST, laptop.refresh.token)).ok);
    }

    // ...and all the others.
    await page.getByText("Sign Out Everywhere Else", { exact: true }).click();
    await dialog.click();
    await page.waitForFunction(() => document.querySelectorAll(".sessions-row").length === 1, null, { timeout: 15000 }).catch(() => {});
    check("'Sign Out Everywhere Else' leaves only this one", (await rows.count()) === 1, `${await rows.count()} rows`);
    check("...and the server agrees: the last other session is dead, this one alive", !(await accessTokenRpc(HOST, laptop.refresh.token)).ok && (await accessTokenRpc(HOST, tokens.refresh)).ok);
    check("(and the button is gone with nobody left to sign out)", (await page.getByText("Sign Out Everywhere Else", { exact: true }).count()) === 0);
    await context.close();
  }

  // 8. A *disabled* account still has sessions (it is just not in use): the page lists them, under its avatar, username and real name,
  //    and the Accounts panel's link is there for it (but not at all with no accounts).
  {
    const name = `browser_disabled_${run}`;
    const mine = await createAccountTokens(HOST, name);
    const tokens = { refresh: mine.refresh.token, access: mine.access.token, accessExpiresAtMs: inAnHour };
    const who = { userId: text(decode(mine.fields.get(3)[0]), 1), username: name };
    await loginTokens(HOST, name, PASSWORD, undefined, { deviceName: "Rellm Flutter App (Android)" });
    const named = await setRealName(HOST, mine.access.token, "Disabled Dana");
    check("(the account's real name is set)", named.ok, `${named.status} ${named.statusMessage}`);
    const { context, page } = await openApp(browser, who, tokens, { enabled: false, realName: "Disabled Dana" });
    await page.goto(`${ELM_URL}/sessions`);
    const rows = page.locator(".sessions-row");
    await rows.first().waitFor({ timeout: 30000 }).catch(() => {});
    check("a disabled account's sessions are listed too", (await rows.count()) === 2, `${await rows.count()} rows`);
    check("...under its avatar (here the initial), username and real name, styled as on a profile",
      (await page.locator(".sessions-account-title .profile-avatar").count()) === 1 && (await page.locator(".sessions-account-title .profile-username").textContent()) === name
      && (await page.locator(".sessions-account-title .profile-real-name").textContent()) === "Disabled Dana");
    check("...and says it is disabled", /disabled/.test(await page.locator(".sessions-account-server").textContent()));
    check("a disabled account's session can still be renamed", await (async () => {
      await rows.first().getByText("Rename", { exact: true }).click();
      await rows.first().locator(".sessions-rename-input").fill("Parked laptop");
      await rows.first().getByText("Save", { exact: true }).click();
      await rows.first().locator(".sessions-device-name", { hasText: "Parked laptop" }).waitFor({ timeout: 15000 }).catch(() => {});
      return (await listSessions(HOST, tokens.access)).sessions.some((s) => s.deviceName === "Parked laptop");
    })());
    await page.goto(`${ELM_URL}/posts`);
    await page.locator(".accounts-menu-row button").first().click();
    check("the panel's link shows with only a disabled account", (await page.locator(".accounts-manage-sessions-link").count()) === 1);
    await context.close();

    // No accounts at all: no link (there is nothing to manage), and the page says what to do.
    const bare = await browser.newContext({ viewport: { width: 1200, height: 900 } });
    const barePage = await bare.newPage();
    await barePage.goto(`${ELM_URL}/posts`);
    await barePage.waitForTimeout(3000);
    await barePage.locator(".accounts-menu-row button").first().click();
    await barePage.locator(".accounts-list, .accounts-empty").first().waitFor({ timeout: 15000 }).catch(() => {});
    check("the panel has no 'Manage Sessions...' link with no accounts at all", (await barePage.locator(".accounts-empty").count()) === 1 && (await barePage.locator(".accounts-manage-sessions-link").count()) === 0);
    await barePage.goto(`${ELM_URL}/sessions`);
    check("...and the sessions page says to sign in", await barePage.getByText("Sign in to an account", { exact: false }).waitFor({ timeout: 15000 }).then(() => true, () => false));
    await bare.close();
  }

  // 9. An admin's Admin tab: every account on the server by when it was last active, folded to start with, read-only, and kept current --
  //    when an account becomes the most recently active, the list reorders and the account *slides* to the top.
  {
    const databaseUrl = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
    if (!databaseUrl) {
      console.log("(no database URL: skipping the Admin tab)");
    } else {
      const adminName = `browser_admin_${run}`;
      const admin = await createAccountTokens(HOST, adminName);
      grantAdmin(databaseUrl, adminName);
      const others = [];
      for (const n of ["a", "b"]) {
        others.push({ name: `browser_admin_${n}_${run}`, tokens: await createAccountTokens(HOST, `browser_admin_${n}_${run}`, { deviceName: `Device ${n}` }) });
        await sleep(1100); // distinct last-active seconds
      }
      const who = { userId: text(decode(admin.fields.get(3)[0]), 1), username: adminName };
      const { context, page } = await openApp(browser, who, { refresh: admin.refresh.token, access: admin.access.token, accessExpiresAtMs: inAnHour });
      await page.goto(`${ELM_URL}/sessions`);
      await page.locator(".sessions-tab", { hasText: "Admin" }).waitFor({ timeout: 30000 }).catch(() => {});
      check("an admin gets My Sessions and Admin tabs", (await page.locator(".sessions-tab").allTextContents()).join() === "My Sessions,Admin");
      check("...and the My Sessions tab is the one open", (await page.locator(".sessions-tab.selected").textContent()) === "My Sessions");
      check("...and no \"Sessions\" title (the tabs are the header)", (await page.locator(".sessions-title, .sessions-title-small").count()) === 0 && (await page.getByRole("heading", { name: "Sessions", exact: true }).count()) === 0);
      check("the plain /sessions URL has no query", new URL(page.url()).search === "", page.url());
      // The refresh spinner is always there (it only fades), so the controls beside it never move when a refresh starts.
      const spinner = await page.locator(".sessions-refreshing").boundingBox();
      check("the refresh spinner is always laid out", spinner !== null && spinner.width > 4, JSON.stringify(spinner));
      await page.locator(".sessions-tab", { hasText: "Admin" }).click();
      check("opening the Admin tab puts ?tab=admin in the URL", new URL(page.url()).search === "?tab=admin", page.url());
      await page.locator(".sessions-accounts .sessions-account").nth(2).waitFor({ timeout: 30000 }).catch(() => {});
      const names = () => page.locator(".sessions-accounts > .flip-animated-item .sessions-account-title .profile-username").allTextContents();
      const listed = (await names()).filter((n) => n.startsWith("browser_admin_") && n.endsWith(`_${run}`));
      check("the Admin tab lists every account, most recently active first", listed.join() === [others[1].name, others[0].name, adminName].join(), listed.join());
      check("...folded to start with", (await page.locator(".sessions-account .expandable-section-content.is-open").count()) === 0);
      check("...each saying when it was last active", (await page.locator(".sessions-account-title .sessions-last-active").count()) >= 3);
      await page.locator(".sessions-account-title").first().click();
      await page.waitForTimeout(500);
      check("an opened account lists its sessions, read-only, each with when it was last active", (await page.locator(".sessions-account .sessions-row .sessions-last-active").count()) >= 1 && (await page.locator(".sessions-account .sessions-row button").count()) === 0);
      await page.locator(".sessions-account-title").first().click();

      // The tab is in the URL: it survives a reload, and a link to it opens it; My Sessions is the plain page again.
      await page.reload();
      await page.locator(".sessions-tab.selected").waitFor({ timeout: 30000 }).catch(() => {});
      check("a reload of /sessions?tab=admin keeps the Admin tab", (await page.locator(".sessions-tab.selected").textContent()) === "Admin");
      await page.goto(`${ELM_URL}/sessions?tab=admin&server=not-a-server.example`);
      await page.locator(".sessions-tab.selected").waitFor({ timeout: 30000 }).catch(() => {});
      await page.locator(".sessions-accounts .sessions-account").nth(2).waitFor({ timeout: 30000 }).catch(() => {});
      check("a server this admin isn't an admin on is ignored (the default shows)", (await page.locator(".sessions-tab.selected").textContent()) === "Admin" && (await page.locator(".sessions-accounts .sessions-account").count()) >= 3);
      check("...and with one admin server there is no server selector", (await page.locator(".sessions-admin-server-select").count()) === 0);
      await page.locator(".sessions-tab", { hasText: "My Sessions" }).click();
      check("going back to My Sessions drops the query", new URL(page.url()).search === "", page.url());

      // The list follows the server: the least recently active account becomes the most, and slides to the top.
      await page.locator(".sessions-tab", { hasText: "Admin" }).click();
      await page.locator(".sessions-accounts .sessions-account").nth(2).waitFor({ timeout: 30000 }).catch(() => {});
      await page.selectOption(".sessions-interval", "5");
      // While it polls (every 5 seconds), nothing next to the spinner moves.
      const pauseLeft = await page.evaluate(() => new Promise((resolve) => {
        const lefts = []; const start = performance.now();
        const tick = () => { lefts.push(document.querySelector(".sessions-pause")?.getBoundingClientRect().left); if (performance.now() - start < 6500) requestAnimationFrame(tick); else resolve(lefts); };
        tick();
      }));
      check("the controls beside the spinner don't move as it refreshes", Math.max(...pauseLeft) - Math.min(...pauseLeft) < 0.5, `${Math.min(...pauseLeft)}..${Math.max(...pauseLeft)}`);
      const mover = adminName;
      await page.evaluate((name) => {
        window.__samples = []; window.__t0 = performance.now();
        const tick = () => {
          let top;
          document.querySelectorAll(".sessions-accounts > .flip-animated-item .sessions-account").forEach((el) => { if (el.querySelector(".profile-username")?.textContent === name) top = el.getBoundingClientRect().top; });
          window.__samples.push({ t: performance.now() - window.__t0, top });
          window.__raf = requestAnimationFrame(tick);
        };
        tick();
      }, mover);
      await sleep(300);
      const mark = await page.evaluate(() => performance.now() - window.__t0);
      await sleep(1100);
      await loginTokens(HOST, adminName, PASSWORD, undefined, { deviceName: "Rellm Tamagui App (Firefox 127 on Linux)" });
      const movedToTop = await page.waitForFunction((n) => [...document.querySelectorAll(".sessions-accounts > .flip-animated-item .profile-username")].map((e) => e.textContent).filter((t) => t.startsWith("browser_admin_"))[0] === n, mover, { timeout: 30000 }).then(() => true, () => false);
      await sleep(1200);
      const samples = await page.evaluate(() => { cancelAnimationFrame(window.__raf); return window.__samples; });
      check("when an account becomes the most recently active, the list follows the server", movedToTop);
      const tops = samples.filter((s) => s.top !== undefined);
      const before = tops.filter((s) => s.t <= mark).map((s) => s.top).pop();
      const finalTop = tops[tops.length - 1].top;
      const between = tops.filter((s) => s.t > mark && s.top > Math.min(before, finalTop) + 3 && s.top < Math.max(before, finalTop) - 3);
      check("...and the account slides to its new place rather than jumping", between.length >= 2, `${before} -> ${finalTop}, ${between.length} frames in between`);
      check("...its new session shown on opening it", await (async () => {
        await page.locator(".sessions-account-title", { hasText: adminName }).first().click();
        return await page.getByText("Rellm Tamagui App (Firefox 127 on Linux)").first().waitFor({ timeout: 15000 }).then(() => true, () => false);
      })());
      await context.close();
    }
  }

  // 9b. An admin on two servers picks which one the Admin tab shows; the choice is in the URL.
  {
    const urls = (process.env.E2E_DATABASE_URLS || "").split(",");
    if (!urls[0] || !urls[1] || !HOST_B) {
      console.log("(needs two servers and their database URLs: skipping the Admin server selector)");
    } else {
      const nameA = `browser_pick_a_${run}`, nameB = `browser_pick_b_${run}`;
      const a = await createAccountTokens(HOST, nameA);
      const b = await createAccountTokens(HOST_B, nameB);
      grantAdmin(urls[0], nameA);
      grantAdmin(urls[1], nameB);
      const accountOn = (server, name, tokens, sortOrder) => ({
        server, userId: text(decode(tokens.fields.get(3)[0]), 1), username: name, enabled: true, needsPassword: false, sortOrder,
        avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
        refreshToken: { token: tokens.refresh.token, expiresAt: null }, accessToken: { token: tokens.access.token, expiresAt: inAnHour },
      });
      const state = {
        accounts: [accountOn(HOST, nameA, a, 0), accountOn(HOST_B, nameB, b, 1)],
        servers: [HOST, HOST_B].map((h, i) => ({ frontendHost: h, enabled: true, sortOrder: i, lastConnection: { backendHost: h, port: Number(GRPC_PORT), tls: false } })),
      };
      const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
      await context.addInitScript((st) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(st)); } catch {} }, state);
      const page = await context.newPage();
      const usernames = () => page.locator(".sessions-accounts > .flip-animated-item .sessions-account-title .profile-username").allTextContents();
      const waitFor = (name) => page.waitForFunction((n) => [...document.querySelectorAll(".sessions-account-title .profile-username")].some((e) => e.textContent === n), name, { timeout: 30000 }).then(() => true, () => false);
      await page.goto(`${ELM_URL}/sessions?tab=admin`);
      const select = page.locator(".sessions-admin-server-select");
      await select.waitFor({ timeout: 60000 }).catch(() => {});
      check("an admin on two servers gets a server selector", (await select.locator("option").allTextContents()).join() === [HOST, HOST_B].join());
      check("...showing the first server to start with (this page isn't served from either)", (await select.inputValue()) === HOST && (await waitFor(nameA)));
      check("...and only that server's accounts", !(await usernames()).includes(nameB));
      await select.selectOption(HOST_B);
      check("picking the other server shows its accounts", await waitFor(nameB) && !(await usernames()).includes(nameA));
      check("...and puts it in the URL", new URL(page.url()).search === `?tab=admin&server=${encodeURIComponent(HOST_B)}`, page.url());
      await page.reload();
      await select.waitFor({ timeout: 60000 }).catch(() => {});
      check("a reload keeps the chosen server", (await select.inputValue()) === HOST_B && (await waitFor(nameB)));
      await select.selectOption(HOST);
      check("picking the default server again drops it from the URL", new URL(page.url()).search === "?tab=admin" && (await waitFor(nameA)), page.url());
      await page.goto(`${ELM_URL}/sessions?tab=admin&server=${HOST_B}`);
      await select.waitFor({ timeout: 60000 }).catch(() => {});
      check("a link with ?server= opens that server", (await select.inputValue()) === HOST_B && (await waitFor(nameB)));
      await context.close();
    }
  }

  // 11. Signing in from another server's own page, between two *sites* (each its server's, over https as federated sign-in demands: the
  // browser is told `https://<host>` and Playwright answers from the server, or for pages from the Elm build).
  if (HOST_B) {
    const username = `fed_${Date.now().toString(36)}`;
    const owner = await createAccountTokens(HOST, username);
    const signIn = async ({ legacy }) => {
      const label = legacy ? "encrypted tokens (the older flow)" : "a one-time code";
      const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
      const visited = [], redeemedAt = [];
      for (const host of [HOST, HOST_B]) {
        await context.route((url) => url.hostname === host, async (route) => {
          const request = route.request(), url = new URL(request.url());
          const rpc = url.pathname.startsWith("/rellm.Rellm/");
          if (request.isNavigationRequest()) visited.push(url);
          if (url.pathname === "/rellm.Rellm/RedeemSignInCode") redeemedAt.push(host);
          try {
            const page = url.pathname === "/backend_host" || rpc ? `http://${host}:${GRPC_PORT}` : ELM_URL;
            await route.fulfill({ response: await route.fetch({ url: page + url.pathname + url.search }) });
          } catch { await route.abort().catch(() => {}); }
        });
      }
      const page = await context.newPage();
      const startSignIn = async ({ knownServer }) => { // as far as the other server's page
        await page.goto(`https://${HOST_B}/posts`);
        await page.locator(".accounts-menu-row button").first().click({ timeout: 60000 });
        const form = page.locator(".add-account-server-form-body.is-open");
        await sleep(1000);
        if ((await form.count()) === 0) await page.locator(".show-add-account-form-button").first().click();
        await page.locator("#account-form-server").fill(HOST);
        if (!knownServer) await page.locator(".add-server-button").click();
        const link = page.locator(".sign-in-from-button:not([disabled])"); // offered once the server is known
        const toSignInPage = page.waitForURL((url) => url.hostname === HOST && url.pathname.startsWith("/auth/to/"), { timeout: 30000 });
        await link.click();
        await toSignInPage;
        return new URL(page.url());
      };
      const abandoned = await startSignIn({ knownServer: false });
      const asked = await startSignIn({ knownServer: true });
      check(`${label}: each try offers a challenge and a key of its own`, abandoned.searchParams.get("code_challenge") !== asked.searchParams.get("code_challenge") && abandoned.pathname !== asked.pathname);
      const kept = async () => JSON.parse(await page.evaluate(() => localStorage.getItem("rellmFederatedAuthKeyPair")) || "{}");
      check(`${label}: the link offers a challenge and a key`, (asked.searchParams.get("code_challenge") || "").length === 43 && asked.pathname.split("@")[0].length > 80, page.url());
      if (!legacy) { // a link anyone can write: it passes for HOST's at a glance, but a browser would go to the host after the "@"
        const strayed = [];
        await context.route((url) => url.hostname === "evil.example", (route) => { strayed.push(route.request().url()); return route.abort(); });
        await page.goto(`https://${HOST_B}/auth/from/x.${Buffer.from(`${HOST}:443@evil.example`).toString("base64url")}`);
        const refused = await page.locator(".auth-from-page", { hasText: "This sign-in is from" }).waitFor({ timeout: 30000 }).then(() => true, () => false);
        await sleep(1000);
        check(`${label}: a forged link back can't send the secret elsewhere`, refused && !strayed.length && !redeemedAt.length, strayed.concat(redeemedAt).join());
        await page.goto(asked.href);
      }
      if (legacy) { asked.searchParams.delete("code_challenge"); await page.goto(asked.href); } // what a site from before the codes sends
      await page.locator(".auth-to-page input[type=text]").first().fill(username);
      await page.locator(".auth-to-page input[type=password]").first().fill(PASSWORD);
      await page.locator(".auth-to-signin-button").click();
      const back = await page.waitForURL((url) => url.hostname === HOST_B && !url.pathname.startsWith("/auth/"), { timeout: 30000 }).then(() => true, () => false);
      await sleep(1500);
      const stored = ((await storedState(page)).accounts || []).find((a) => a.server === HOST && a.username === username);
      check(`${label}: the account is signed in on the other site`, back && !!stored && (await accessTokenRpc(HOST, stored.refreshToken.token)).ok, `${page.url()} ${(await page.locator(".auth-error, .auth-from-page").allTextContents()).join()}`);
      const answer = visited.find((url) => url.hostname === HOST_B && url.pathname.startsWith("/auth/from/"));
      const payload = answer ? answer.pathname.slice("/auth/from/".length) : "";
      check(`${label}: ...with that kind of payload`, payload.split(".").length === (legacy ? 3 : 2) && redeemedAt.join() === (legacy ? "" : HOST), `${payload.split(".").length} parts, redeemed at ${redeemedAt.join()}`);
      check(`${label}: ...at the page the sign-in was started from`, new URL(page.url()).pathname === "/posts", page.url());
      const { sessions } = await listSessions(HOST, owner.access.token);
      check(`${label}: the session is named for the site that has it`, sessions.some((s) => (s.deviceName || "").endsWith(`via ${HOST_B}`)), JSON.stringify(sessions.map((s) => s.deviceName)));
      check(`${label}: the secrets are dropped once used`, Object.keys(await kept()).length === 0);
      for (const s of sessions.filter((s) => (s.deviceName || "").endsWith(`via ${HOST_B}`))) await deleteRefreshTokens(HOST, owner.access.token, { ids: [s.id] });
      await context.close();
    };
    await signIn({ legacy: false });
    await signIn({ legacy: true });
  }

  // 10. Everything fine: nothing needs refreshing, nothing is flagged.
  {
    const { stored, calls } = await openSignedIn(browser, account, { ...good, accessExpiresAtMs: inAnHour });
    check("a good session stays signed in", stored && stored.needsPassword === false && stored.enabled === true);
    check("...without a needless token refresh", !calls.includes("AccessToken"), calls.join(","));
  }

  await browser.close();
  console.log(failures ? `\n${failures} browser auth check(s) failed` : "\nall browser auth checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
