#!/usr/bin/env node
// Stars and saves in the real Elm SPA, signed in on server A and reading posts and media of server B (see stars.cjs for the RPCs alone):
// a star lands on the viewer's own server, B's count is left alone, another server's stars come and go with that server's switch, and the
// Starred panel, the Images page and My Media show what was marked.
//
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2,127.0.0.3 node e2e/browser_stars.cjs   (E2E_SHOTS=dir keeps screenshots)

const { chromium } = require("playwright");
const g = require("./grpc_web.cjs");
const { setUp, stars } = require("./stars_lib.cjs");

const ELM_URL = process.env.ELM_URL || "http://localhost:1234";
let failures = 0;
function check(name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}
/** Waits until `probe` is true: what it was at the end. */
async function until(probe, ms = 15000) {
  for (const end = Date.now() + ms; Date.now() < end;) {
    if (await probe().catch(() => false)) return true;
    await new Promise((r) => setTimeout(r, 150));
  }
  return false;
}

(async () => {
  const { A, B, ann, title, postId, mediaId } = await setUp("browser_stars");
  const server = (host, i) => ({ frontendHost: host, enabled: true, sortOrder: i, lastConnection: { backendHost: host, port: Number(g.GRPC_PORT), tls: false } });
  const signedIn = {
    accounts: [{
      server: A, userId: ann.id, username: ann.name, enabled: true, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
      refreshToken: { token: ann.tokens.refresh.token, expiresAt: null },
      accessToken: { token: ann.token, expiresAt: Date.now() + 3600 * 1000 },
    }],
    servers: [server(A, 0), server(B, 1)],
  };

  const browser = await chromium.launch();
  const errors = [];
  const open = async (state) => {
    const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
    await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, state);
    const page = await context.newPage();
    page.on("pageerror", (e) => errors.push(String(e)));
    return page;
  };
  const shot = async (page, name) => { if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/${name}.png` }); };
  const starOf = (scope) => scope.locator(".post-star-count");
  const saveOf = (scope) => scope.locator(".post-save");
  const shows = (locator, count, on) => until(async () => (await locator.innerText()) === `★ ${count}` && (await locator.getAttribute("aria-pressed")) === String(on));

  const page = await open(signedIn);
  const marks = [];
  page.on("request", (r) => { const m = /Rellm\/((?:Uns|S)(?:tar|ave)\w*)$/.exec(r.url()); if (m && r.method() === "POST") marks.push(`${m[1]}@${new URL(r.url()).hostname}`); });

  // A post.
  await page.goto(`${ELM_URL}/posts`);
  const card = page.locator("[data-post-key]", { hasText: title });
  await card.waitFor({ timeout: 20000 });
  await starOf(card).click();
  check("starring a post of B counts at once", await shows(starOf(card), 1, true));
  await saveOf(card).click();
  check("and saving it shows", await until(async () => (await saveOf(card).getAttribute("aria-pressed")) === "true"));
  check("ann's own server keeps both", await until(async () => { const s = await stars(A, "GetFederatedStars", `${postId}@${B}`, ann.token, "post"); return s.count === 1 && s.starred && s.saved; }));
  check("each was sent once, to it", marks.join() === `StarFederatedPost@${A},SaveFederatedPost@${A}`, marks.join());
  marks.length = 0;
  await starOf(card).evaluate((star) => { star.click(); star.click(); });
  check("a second tap before the answer does nothing", (await shows(starOf(card), 0, false)) && marks.join() === `UnstarFederatedPost@${A}`, marks.join());
  await until(async () => (await stars(A, "GetFederatedStars", `${postId}@${B}`, ann.token, "post")).count === 0);
  await page.waitForTimeout(500);
  await starOf(card).focus();
  await page.keyboard.press("Enter");
  check("the star can be put back from the keyboard", await shows(starOf(card), 1, true));
  check("without opening the post", new URL(page.url()).pathname === "/posts", page.url());
  await until(async () => (await stars(A, "GetFederatedStars", `${postId}@${B}`, ann.token, "post")).count === 1);
  await shot(page, "posts");

  // Media.
  marks.length = 0;
  await page.goto(`${ELM_URL}/images`);
  const tile = page.locator(".image-tile", { has: page.locator(`img[src*="${mediaId}"]`) });
  await tile.waitFor({ timeout: 20000 });
  await tile.hover();
  await starOf(tile).click();
  check("starring an image of B counts at once", await shows(starOf(tile), 1, true));
  await saveOf(tile).click();
  check("ann's own server keeps the image's star and save", await until(async () => { const s = await stars(A, "GetMediaStars", `${mediaId}@${B}`, ann.token, "media"); return s.count === 1 && s.starred && s.saved; }));
  check("each was sent once, to it", marks.join() === `StarMedia@${A},SaveMedia@${A}`, marks.join());
  await shot(page, "images");
  await tile.locator(".media-card-thumb").click();
  check("the viewer has the image's star", await shows(starOf(page.locator(".media-viewer-panel-marks")), 1, true));
  await shot(page, "viewer");

  // The Starred panel, after a reload: what it lists comes from A, which only has the IDs.
  await page.goto(`${ELM_URL}/posts`);
  await card.waitFor({ timeout: 20000 });
  check("the star is there after a reload", await shows(starOf(card), 1, true));
  await page.locator(".starred-menu-toggle, .starred-posts-toggle, .starred-menu > button").first().click();
  const panel = page.locator(".starred-panel");
  const rows = async () => (await panel.locator(".starred-post-entry").allInnerTexts()).map((t) => t.toLowerCase());
  check("the panel lists the image, starred last, above the post", await until(async () => { const r = await rows(); return r.length === 2 && r[0].startsWith("image") && r[1].includes(title.toLowerCase()); }), JSON.stringify(await rows()));
  await shot(page, "panel");
  await panel.locator(".starred-panel-tab", { hasText: "Saved" }).click();
  check("and so does its Saved tab", await until(async () => (await rows()).length === 2), JSON.stringify(await rows()));
  await page.waitForTimeout(800);
  await shot(page, "panel-saved");
  const heights = () => panel.locator(".starred-post-entry").evaluateAll((all) => all.map((row) => {
    let height = Infinity;
    for (let el = row; el && !el.classList.contains("starred-panel"); el = el.parentElement) height = Math.min(height, el.getBoundingClientRect().height);
    return Math.round(height);
  }));
  // (The Server tab's own chip stays in the page, unseen.)
  const chip = panel.locator("xpath=.//*[contains(@class, 'starred-server-account-chip') and not(ancestor::*[contains(@style, 'pointer-events: none')])]");
  await chip.click();
  check("folding the account there hides its rows", await until(async () => (await heights()).every((h) => h < 3), 4000), JSON.stringify(await heights()));
  await chip.click();
  check("and unfolding it shows them", await until(async () => { const h = await heights(); return h.length === 2 && h.every((x) => x > 20); }, 4000), JSON.stringify(await heights()));

  // My Media, whose lists arrive after the tab is opened.
  await page.route(/Rellm\/GetStarredMedia$/, async (route) => { await new Promise((r) => setTimeout(r, 3000)); await route.continue(); });
  await page.goto(`${ELM_URL}/media?tab=my`);
  // (The app-wide panel has the same, hidden.)
  const item = page.locator(".my-media-panel-grid .my-media-panel-item:visible");
  for (const tab of ["Starred", "Saved"]) {
    await page.locator(".my-media-tabs button:visible", { hasText: tab }).click();
    check(`My Media's ${tab} tab shows the image`, await until(async () => (await item.count()) === 1));
  }
  await page.unroute(/Rellm\/GetStarredMedia$/);
  await shot(page, "my-media");
  marks.length = 0;
  await saveOf(item).click();
  check("unsaving it there takes it off", await until(async () => (await item.count()) === 0));
  check("with one request", await until(async () => marks.join() === `UnsaveMedia@${A}`), marks.join());

  // Someone signed out: a star of server A counts while A is switched on.
  const visitor = await open({ accounts: [], servers: [server(A, 0), server(B, 1)] });
  await visitor.goto(`${ELM_URL}/posts`);
  const theirs = visitor.locator("[data-post-key]", { hasText: title });
  await theirs.waitFor({ timeout: 20000 });
  check("a visitor with both servers on sees the star", await until(async () => (await starOf(theirs).innerText()) === "★ 1"));
  const withoutA = await open({ accounts: [], servers: [{ ...server(A, 0), enabled: false }, server(B, 1)] });
  await withoutA.goto(`${ELM_URL}/posts`);
  const alone = withoutA.locator("[data-post-key]", { hasText: title });
  await alone.waitFor({ timeout: 20000 });
  await withoutA.waitForTimeout(1500);
  check("one with A switched off doesn't", (await starOf(alone).innerText()) === "★ 0", await starOf(alone).innerText());

  check("no uncaught page errors", errors.length === 0, errors.join(" | "));
  await browser.close();
  console.log(failures ? `\n${failures} browser star check(s) failed` : "\nall browser star checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
