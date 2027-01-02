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
const [HOST, OTHER] = (process.env.HOSTS || "127.0.0.2").split(",");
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
  const bob = OTHER && (await g.createAccountTokens(OTHER, `browser_upload_b_${run}`));
  const saved = (host, name, made) => ({
    account: {
      server: host, userId: g.text(g.decode(made.fields.get(3)[0]), 1), username: name, enabled: true, needsPassword: false, sortOrder: 0,
      avatarMediaId: null, permissions: [], realName: "", mediaStorageBytesUsed: 0, mediaStorageLimitBytes: null,
      refreshToken: { token: made.refresh.token, expiresAt: null }, accessToken: { token: made.access.token, expiresAt: Date.now() + 3600 * 1000 },
    },
    server: { frontendHost: host, enabled: true, sortOrder: 0, lastConnection: { backendHost: host, port: Number(g.GRPC_PORT), tls: false } },
  });
  const reader = [saved(HOST, `browser_upload_${run}`, ann), ...(bob ? [saved(OTHER, `browser_upload_b_${run}`, bob)] : [])];
  await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, {
    accounts: reader.map((r) => r.account),
    servers: reader.map((r) => r.server),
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
  const waiting = path.join(dir, `waiting-${run}.pdf`);
  fs.writeFileSync(waiting, crypto.randomBytes(2000));
  await choose(large(`canceled-${run}.pdf`));
  await until(async () => posts.at(-1)?.includes("/chunks/"));
  await choose(waiting);
  await status.getByRole("button", { name: "Cancel 1 Waiting" }).waitFor();
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/waiting.png` });
  await status.getByRole("button", { name: "Cancel", exact: true }).click();
  check("canceling tells the server and ends it", await until(async () => posts.includes("/media/uploads/ID/cancel") && (await status.count()) === 0), posts.join());
  check("the file waiting behind it still goes", await listed(`waiting-${run}.pdf`));

  // The server starts it, but its answer is lost; then it is held at its end.
  onChunk = async (route) => route.continue();
  posts.length = 0;
  const keys = [], started = [];
  const startLosingOne = async (route) => {
    if (route.request().method() !== "POST") return route.continue();
    keys.push(route.request().headers()["upload-key"]);
    const response = await route.fetch();
    started.push((await response.json()).upload_id);
    return started.length === 1 ? route.abort("connectionreset") : route.fulfill({ response });
  };
  await page.route("**/media/uploads", startLosingOne);
  let finish;
  const finishing = new Promise((resolve) => { finish = resolve; });
  const holdFinish = async (route) => { if (route.request().method() === "POST") await finishing; return route.continue(); };
  await page.route("**/media/uploads/*/finish", holdFinish);
  await choose(large(`held-${run}.pdf`));
  check("it can be canceled on its way", await until(async () => (await status.getByRole("button", { name: "Cancel", exact: true }).count()) === 1));
  check("a start whose answer was lost is asked for again, not made twice", await until(async () => started.length === 2 && started[0] === started[1] && /^[0-9a-f]{32}-\d+$/.test(keys[0]) && keys[0] === keys[1]), JSON.stringify({ started, keys }));
  check("but not once the server has all of it", await until(async () => posts.at(-1)?.endsWith("/finish") && (await status.count()) === 1 && (await status.getByRole("button", { name: "Cancel" }).count()) === 0), posts.join());

  const dropped = path.join(dir, `dropped-${run}.pdf`);
  fs.writeFileSync(dropped, crypto.randomBytes(2000));
  await choose(dropped);
  const cancelWaiting = status.getByRole("button", { name: "Cancel 1 Waiting" });
  await cancelWaiting.waitFor();
  check("a file waiting behind it has a button of its own", (await status.getByRole("button", { name: "Cancel", exact: true }).count()) === 0);
  await cancelWaiting.click();
  check("which drops only that", await until(async () => (await cancelWaiting.count()) === 0 && (await status.count()) === 1));

  // On another server's My Media, a file waits for that one too.
  if (OTHER) {
    const accounts = page.locator(".my-media-page button, .media-page button").filter({ hasText: `browser_upload_b_${run}` });
    await accounts.first().click();
    await until(async () => (await status.count()) === 0);
    await choose(dropped);
    const text = await status.innerText({ timeout: 10000 }).catch(() => "");
    check("a file waiting for another server's upload says so", text.includes("Waiting for an upload to another server"), text);
    if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/other.png` });
    await cancelWaiting.click();
    check("and can be canceled", await until(async () => (await status.count()) === 0));
    await page.locator(".my-media-page button, .media-page button").filter({ hasText: `browser_upload_${run}` }).first().click();
    await until(async () => (await status.count()) === 1);
  }

  // Meanwhile a post's media chooser is opened, and another file picked there.
  await page.locator(".create-new-button button").first().click();
  await page.getByRole("button", { name: "+ Add Media" }).click();
  const chooser = page.locator(".my-media-panel").filter({ has: page.locator(".my-media-panel-multi-select-actions") });
  const small = path.join(dir, `picked-${run}.pdf`);
  fs.writeFileSync(small, crypto.randomBytes(1000));
  await chooser.locator(".my-media-panel-add input").setInputFiles(small);
  finish();
  check("both arrive", (await listed(`held-${run}.pdf`)) && (await listed(`picked-${run}.pdf`)));
  const selected = chooser.locator(".my-media-panel-selected-item-preview");
  check("the chooser shows both", await until(async () => (await chooser.locator(".my-media-panel-item").count()) >= 3));
  check("and selects only the one picked in it", await until(async () => (await selected.count()) === 1), String(await selected.count()));
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/chooser.png` });
  await page.unroute("**/media/uploads", startLosingOne);
  await page.unroute("**/media/uploads/*/finish", holdFinish);
  await page.goto(`${ELM_URL}/media?tab=my`);
  await page.locator(".my-media-page .my-media-panel-add").waitFor({ timeout: 20000 });
  const beforeOlder = await until(async () => (await tiles.count()) === 4);

  onChunk = async (route) => route.continue();
  posts.length = 0;
  await page.route("**/media/uploads", (route) => (route.request().method() === "POST" ? route.fulfill({ status: 404, headers: { "access-control-allow-origin": "*" }, body: "<html>" }) : route.continue()));
  await choose(large(`older-${run}.pdf`));
  check("an older server gets the file whole", await listed(`older-${run}.pdf`), posts.join());
  check("in one request", posts.join() === "/media/uploads,/media", posts.join());
  check("and it joins the grid", before && beforeOlder && (await until(async () => (await tiles.count()) === 5)), String(await tiles.count()));

  await page.unroute("**/media/uploads");
  await page.route("**/media/uploads", (route) => (route.request().method() === "POST" ? route.fulfill({ status: 413, headers: { "access-control-allow-origin": "*" }, body: "This upload (40 MB) would exceed your storage limit (1 GB of 1 GB used)." }) : route.continue()));
  await choose(large(`full-${run}.pdf`));
  check("a refusal is shown in the server's words", await until(async () => (await page.locator(".my-media-page .my-media-panel-upload-error").innerText()).includes("would exceed your storage limit")));
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/refused.png` });

  // (No conversion job runs here, so its copies never come.)
  await page.unroute("**/media/uploads");
  const clip = path.join(dir, `clip-${run}.mp4`);
  fs.writeFileSync(clip, crypto.randomBytes(2000));
  await choose(clip);
  const note = tiles.filter({ hasText: `clip-${run}.mp4` }).locator(".media-processing-note");
  check("a new video says it is still processing", await until(async () => (await note.innerText()) === "Still processing…"));
  check("and nothing else does", (await page.locator(".media-processing-note").count()) === 1);
  if (process.env.E2E_SHOTS) await page.screenshot({ path: `${process.env.E2E_SHOTS}/processing.png` });

  check("no page errors", errors.length === 0, errors.join("; "));
  await browser.close();
  fs.rmSync(dir, { recursive: true, force: true });
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
