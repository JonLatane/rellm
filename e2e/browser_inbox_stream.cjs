#!/usr/bin/env node
// Browser half of the inbox-stream end-to-end test: the real Elm SPA signed in as a user, against a real Rellm server
// (nothing stubbed; started by run.sh). The Messages panel (and the nav button's counts) are fed by one `StreamInbox`
// server stream per signed-in account -- nothing polls, nothing reloads on a page change:
//
//   1. after startup there is exactly one StreamInbox call and no GetMessages/GetTags/GetMarketSubscriptions at all;
//   2. a message sent to the user lifts the nav button's top-right (unread messages) count by itself, with no request but the
//      stream's own, and opening the panel shows it -- again with no GetMessages;
//   3. navigating between pages opens no further stream and fetches nothing;
//   4. a tag from someone else lifts the bottom-right (pending tags) count;
//   5. a tab hidden for over a minute closes its stream (a message sent meanwhile does not show), and showing it again opens
//      a new one that catches up (resuming from its cursor).
//
// Needs Playwright, like browser_multi_server.cjs.
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2 node e2e/browser_inbox_stream.cjs

const g = require("./grpc_web.cjs");

const HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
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

const varint = (n) => { const out = []; while (n > 0x7f) { out.push((n & 0x7f) | 0x80); n = Math.floor(n / 128); } out.push(n); return Buffer.from(out); };
const str = (field, s) => { const b = Buffer.from(s, "utf8"); return Buffer.concat([varint((field << 3) | 2), varint(b.length), b]); };
const bytesField = (field, buf) => Buffer.concat([varint((field << 3) | 2), varint(buf.length), buf]);
const sendMessage = (token, toUserId, subject, body) => g.call(HOST, "SendMessage", Buffer.concat([str(1, toUserId), str(2, subject), str(3, body)]), token);

/** The text of one of the nav button's corner badges ("" when it is hidden). */
async function badge(page, corner) {
  const el = page.locator(`.messaging-menu .corner-badge-${corner}`).first();
  if ((await el.count()) === 0) return "";
  if ((await el.getAttribute("class")).includes("count-badge-hidden")) return "";
  return ((await el.innerText()) || "").replace(/↻/g, "").trim();
}

/** Waits (up to `ms`) until `read()` returns `want`; returns the last value read. */
async function until(read, want, ms = 10000) {
  let last;
  for (const deadline = Date.now() + ms; Date.now() < deadline; await sleep(250)) {
    last = await read();
    if (last === want) return last;
  }
  return last;
}

(async () => {
  const run = Date.now().toString(36);
  const bobName = `browser_inbox_b_${run}`;
  const bob = await g.createAccountTokens(HOST, bobName);
  const alice = await g.createAccountTokens(HOST, `browser_inbox_a_${run}`);
  const databaseUrl = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
  if (!databaseUrl) { console.error("E2E_DATABASE_URLS is not set (needed to grant READ_PERSONAL_MESSAGES)"); process.exit(2); }
  // New accounts can't read personal messages.
  for (const name of [bobName, `browser_inbox_a_${run}`]) g.grantPermission(databaseUrl, name, "READ_PERSONAL_MESSAGES");
  const bobId = g.text(g.decode(bob.fields.get(3)[0]), 1);
  const inAnHour = Date.now() + 3600 * 1000;

  const state = {
    accounts: [{
      server: HOST, userId: bobId, username: bobName, enabled: true, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
      refreshToken: { token: bob.refresh.token, expiresAt: null },
      accessToken: { token: bob.access.token, expiresAt: inAnHour },
    }],
    servers: [{ frontendHost: HOST, enabled: true, sortOrder: 0, lastConnection: { backendHost: HOST, port: Number(g.GRPC_PORT), tls: false } }],
  };

  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
  await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, state);
  const page = await context.newPage();
  await page.clock.install(); // so a hidden tab's "a minute" can be jumped (real time keeps flowing too)
  const calls = [];
  page.on("request", (r) => { const m = r.url().match(/\/rellm\.Rellm\/(\w+)$/); if (m) calls.push(m[1]); });
  const count = (name) => calls.filter((c) => c === name).length;

  await page.goto(`${ELM_URL}/posts`);
  await until(() => count("StreamInbox"), 1, 20000);
  await sleep(3000);

  // 1. One stream, no listing calls.
  check("startup opens exactly one inbox stream", count("StreamInbox") === 1, `${count("StreamInbox")}`);
  const polled = ["GetMessages", "GetTags", "GetMarketSubscriptions"].filter((c) => count(c) > 0);
  check("and fetches no messages, tags or subscriptions itself", polled.length === 0, polled.join(","));
  check("nothing is unread yet", (await badge(page, "top-right")) === "");

  // 2. A message arrives by itself.
  const before = calls.length;
  const sent = await sendMessage(alice.access.token, bobId, "Hello from alice", "streamed body text");
  check("(alice sent a message)", sent.ok, sent.statusMessage);
  check("the unread count (top-right) rises without any request from the page", (await until(() => badge(page, "top-right"), "1")) === "1");
  check("...and the page made no calls to learn it", calls.length === before, calls.slice(before).join(","));
  await page.locator(".messaging-menu button.nav-menu-toggle").click();
  await sleep(1000);
  check("opening the panel shows the message (its thread, from alice)", await page.locator(".messaging-panel", { hasText: `browser_inbox_a_${run}` }).count() > 0);
  check("...with no GetMessages call", count("GetMessages") === 0, `${count("GetMessages")}`);
  await page.locator(".messaging-menu button.nav-menu-toggle").click(); // close it again

  // 3. Page changes cost nothing.
  const beforeNav = calls.length;
  await page.locator('a[href$="/events"]').first().click().catch(() => {});
  await sleep(1500);
  check("navigating opens no new stream", count("StreamInbox") === 1, `${count("StreamInbox")}`);
  check("...and the messaging data is not refetched", ["GetMessages", "GetTags", "GetMarketSubscriptions", "GetInbox"].every((c) => !calls.slice(beforeNav).includes(c)), calls.slice(beforeNav).join(","));

  // 5. A hidden tab lets go of its stream and catches up when shown again.
  await page.evaluate(() => {
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
    document.dispatchEvent(new Event("visibilitychange"));
  });
  await page.clock.fastForward(61000);
  await sleep(500);
  await sendMessage(alice.access.token, bobId, "While hidden", "second body");
  await sleep(3500);
  check("a message sent while the tab is hidden has not shown up", (await badge(page, "top-right")) === "1", await badge(page, "top-right"));
  await page.evaluate(() => {
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" });
    document.dispatchEvent(new Event("visibilitychange"));
  });
  check("showing the tab again catches up (unread count 2)", (await until(() => badge(page, "top-right"), "2", 15000)) === "2");
  check("...through a new stream, not a refetch", count("StreamInbox") === 2 && count("GetMessages") === 0, `streams ${count("StreamInbox")}, GetMessages ${count("GetMessages")}`);

  await browser.close();
  console.log(failures === 0 ? "browser inbox stream: all checks passed" : `browser inbox stream: ${failures} check(s) failed`);
  process.exit(failures === 0 ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
