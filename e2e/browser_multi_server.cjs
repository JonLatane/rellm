#!/usr/bin/env node
// Browser half of the multi-server end-to-end test: the real Elm SPA (served statically) talking to several real
// Rellm servers (started by run.sh). Each server gets one public post written over gRPC-web; the app is told about
// every server (the same persisted state the Accounts panel writes when you add one) and must show all of them on
// the Posts page -- fetched straight from each server, with nothing stubbed.
//
// Needs Playwright (`require("playwright")`; pre-installed in the Claude cloud sandbox, else `npm i playwright`
// and `npx playwright install chromium`).
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2,127.0.0.3 node e2e/browser_multi_server.cjs

const { createAccount, createPost, GRPC_PORT } = require("./grpc_web.cjs");

const HOSTS = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",");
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

(async () => {
  const run = Date.now().toString(36);
  const titles = [];
  for (const [i, host] of HOSTS.entries()) {
    const token = await createAccount(host, `browser_${String.fromCharCode(97 + i)}_${run}`);
    const title = `Browser E2E ${String.fromCharCode(65 + i)} ${run}`;
    await createPost(host, token, title, `Written on ${host}`);
    titles.push(title);
  }

  // What AccountsPanel persists for a connected, plaintext (dev) server: see RellmServers.encodePersistedRellmServer.
  const state = {
    accounts: [],
    servers: HOSTS.map((host, i) => ({
      frontendHost: host, enabled: true, sortOrder: i,
      lastConnection: { backendHost: host, port: Number(GRPC_PORT), tls: false },
    })),
  };

  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
  await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, state);
  const page = await context.newPage();
  const consoleErrors = [];
  page.on("pageerror", (e) => consoleErrors.push(String(e)));

  await page.goto(`${ELM_URL}/posts`);
  for (const [i, title] of titles.entries()) {
    const shown = await page.getByText(title).first().waitFor({ timeout: 20000 }).then(() => true, () => false);
    check(`Posts page shows the post from ${HOSTS[i]}`, shown);
  }
  // Exactly one card per post: a server that is listed twice (e.g. the page's own origin resolving to one of the
  // test servers) would show its posts twice, and `.first()`/`>=` checks would not notice.
  for (const [i, title] of titles.entries()) {
    const cards = await page.locator("[data-post-key]", { hasText: title }).count();
    check(`the post from ${HOSTS[i]} is in exactly one card`, cards === 1, `${cards} cards`);
  }
  // New cards start collapsed and animate open (UI.Flip), which crawls in a software-rendered headless browser: wait
  // for the animation to finish, so "shown" means readable on screen and not merely present in the DOM.
  const opened = await page.waitForFunction(
    (titles) => titles.every((t) => {
      const el = [...document.querySelectorAll("[data-post-key]")].find((c) => c.textContent.includes(t));
      return el && el.getBoundingClientRect().height > 60;
    }), titles, { timeout: 60000 }).then(() => true, () => false);
  check("the post cards finish opening", opened);
  const serverEntries = await page.locator(".countabilibar-server-body").count();
  check("the Countabilibar lists each server exactly once", serverEntries === HOSTS.length, `${serverEntries} server entries for ${HOSTS.length} servers`);
  if (process.env.E2E_SCREENSHOT) await page.screenshot({ path: process.env.E2E_SCREENSHOT });
  check("no uncaught page errors", consoleErrors.length === 0, consoleErrors.join(" | "));

  await browser.close();
  console.log(failures ? `\n${failures} browser check(s) failed` : "\nall browser checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
