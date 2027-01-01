#!/usr/bin/env node
// Uploading a large file in the real Elm SPA (see media_upload.cjs for the requests alone): it goes in chunks, a chunk whose connection
// drops is sent again, leaving the page doesn't stop it, and canceling does; a server from before chunks gets the file whole.
//
// Usage: ELM_URL=http://localhost:1234 HOSTS=127.0.0.2 node e2e/browser_media_upload.cjs   (E2E_SHOTS=dir keeps screenshots)

const { chromium } = require("playwright");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const g = require("./grpc_web.cjs");

const ELM_URL = process.env.ELM_URL || "http://localhost:1234";
const HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
let failures = 0;
function check(name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}
async function until(probe, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end;) {
    if (await probe().catch(() => false)) return true;
    await new Promise((r) => setTimeout(r, 100));
  }
  return false;
}

(async () => {
  const run = Date.now().toString(36);
  const ann = await g.createAccountTokens(HOST, `browser_upload_${run}`);
  g.allowMediaStorage(process.env.E2E_DATABASE_URLS.split(",")[0], `browser_upload_${run}`, 1);
  const annId = g.text(g.decode(ann.fields.get(3)[0]), 1);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rellm-upload-"));
  // (Random bytes called a PDF: a listing then shows a plain tile, and nothing tries to play it.)
  const large = (name) => {
    const file = path.join(dir, name);
    fs.writeFileSync(file, crypto.randomBytes(40 * 1024 * 1024));
    return file;
  };

  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
  await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, {
    accounts: [{
      server: HOST, userId: annId, username: `browser_upload_${run}`, enabled: true, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
      refreshToken: { token: ann.refresh.token, expiresAt: null }, accessToken: { token: ann.access.token, expiresAt: Date.now() + 3600 * 1000 },
    }],
    servers: [{ frontendHost: HOST, enabled: true, sortOrder: 0, lastConnection: { backendHost: HOST, port: Number(g.GRPC_PORT), tls: false } }],
  });
  const page = await context.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  const posts = [];
  page.on("request", (r) => { if (r.method() === "POST" && new URL(r.url()).pathname.startsWith("/media")) posts.push(new URL(r.url()).pathname.replace(/uploads\/[^/]+/, "uploads/ID")); });
  let onChunk = async (route) => route.continue();
  await page.route("**/media/uploads/*/chunks/*", (route) => (route.request().method() === "POST" ? onChunk(route) : route.continue()));

  const status = page.locator(".my-media-page .my-media-panel-uploading");
  const choose = (file) => page.locator(".my-media-page .my-media-panel-add input").setInputFiles(file);
  const listed = (name) => until(async () => {
    const media = await g.call(HOST, "GetMedia", g.str(2, annId), ann.access.token);
    return (media.fields.get(1) || []).some((m) => g.text(g.decode(m), 4) === name);
  });

  await page.goto(`${ELM_URL}/media?tab=my`);
  await page.locator(".my-media-page .my-media-panel-add").waitFor({ timeout: 20000 });

  let lost = false, release;
  const held = new Promise((resolve) => { release = resolve; });
  onChunk = async (route) => {
    const number = route.request().url().split("/").pop();
    if (number === "2" && !lost) { lost = true; return route.abort("connectionreset"); }
    if (number === "3") await held;
    return route.continue();
  };
  await choose(large(`trip-${run}.pdf`));
  check("the upload shows how far it is", await until(async () => /Uploading trip-.*% ?/.test(await status.innerText())));
  check("it reaches the last chunk, sending a lost one again", await until(async () => posts.at(-1)?.endsWith("/chunks/3")), posts.join());
  check("the meter counts the chunks before", await until(async () => /([8-9]\d)%/.test(await status.innerText())), await status.innerText());
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/uploading.png` });
  await page.locator('.navbar a[href="/posts"]').first().click();
  const left = await until(async () => new URL(page.url()).pathname === "/posts" && (await page.locator(".my-media-page").count()) === 0);
  release();
  check("the upload goes on after leaving the page", left && (await listed(`trip-${run}.pdf`)), page.url());
  check("each step was sent once, but for the lost chunk", posts.join() === ["/media/uploads", ...[1, 2, 2, 3].map((n) => `/media/uploads/ID/chunks/${n}`), "/media/uploads/ID/finish"].join(), posts.join());

  await page.goto(`${ELM_URL}/media?tab=my`);
  await page.locator(".my-media-page .my-media-panel-add").waitFor({ timeout: 20000 });
  const tiles = page.locator(".my-media-page .my-media-panel-item");
  const before = await until(async () => (await tiles.count()) === 1);
  posts.length = 0;
  onChunk = async (route) => { await new Promise((r) => setTimeout(r, 1500)); return route.continue().catch(() => {}); };
  await choose(large(`canceled-${run}.pdf`));
  await until(async () => posts.at(-1)?.includes("/chunks/"));
  await status.getByRole("button", { name: "Cancel" }).click();
  check("canceling tells the server and ends it", (await until(async () => posts.at(-1) === "/media/uploads/ID/cancel" && (await status.count()) === 0)), posts.join());

  onChunk = async (route) => route.continue();
  posts.length = 0;
  await page.route("**/media/uploads", (route) => (route.request().method() === "POST" ? route.fulfill({ status: 404, headers: { "access-control-allow-origin": "*" }, body: "<html>" }) : route.continue()));
  await choose(large(`older-${run}.pdf`));
  check("an older server gets the file whole", await listed(`older-${run}.pdf`), posts.join());
  check("in one request", posts.join() === "/media/uploads,/media", posts.join());
  check("and it joins the grid", before && (await until(async () => (await tiles.count()) === 2)), String(await tiles.count()));

  await page.unroute("**/media/uploads");
  await page.route("**/media/uploads", (route) => (route.request().method() === "POST" ? route.fulfill({ status: 413, headers: { "access-control-allow-origin": "*" }, body: "This upload (40 MB) would exceed your storage limit (1 GB of 1 GB used)." }) : route.continue()));
  await choose(large(`full-${run}.pdf`));
  check("a refusal is shown in the server's words", await until(async () => (await page.locator(".my-media-page .my-media-panel-upload-error").innerText()).includes("would exceed your storage limit")));
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/refused.png` });

  check("no page errors", errors.length === 0, errors.join("; "));
  await browser.close();
  fs.rmSync(dir, { recursive: true, force: true });
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
