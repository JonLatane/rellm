// Shared plumbing for the end-to-end *videos* (e2e/README.md, "Videos"): launches Chromium with video recording on,
// draws a caption bar and a visible cursor into the page (headless video shows neither), and offers paced helpers
// (`h.click`, `h.type`, `h.say`, ...) so a viewer can follow what the script does. Scenarios live next to this file.
//
// Needs Playwright (`require("playwright")`), like e2e/browser_multi_server.cjs.
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

let chromium;
try {
  ({ chromium } = require("playwright"));
} catch {
  console.error('Playwright is not installed: run `npm i playwright && npx playwright install chromium`');
  process.exit(2);
}

// What "phone" and "desktop" mean. The video is recorded at exactly the viewport's size in CSS pixels (Playwright
// captures frames at that size whatever the device scale factor, and would leave the rest of a bigger frame blank).
const VIEWPORTS = {
  phone: { width: 390, height: 844, isMobile: true, hasTouch: true },
  desktop: { width: 1024, height: 640, isMobile: false, hasTouch: false },
  // Wide enough for the Rellm.org custom CSS theme's side navigation (the "Standard Side Navigation" template, 1000px and up
  // -- the desktop size already gets it too; this one has room to show it off).
  wide: { width: 1440, height: 810, isMobile: false, hasTouch: false },
};
const THEMES = ["light", "dark"];

const ELM_URL = process.env.ELM_URL || "http://127.0.0.2:1234";
/** Multiplies every deliberate pause; `E2E_VIDEO_PACE=0.2` makes a quick local run. */
const PACE = Number(process.env.E2E_VIDEO_PACE || 1);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---- in-page overlay: caption bar + cursor ---------------------------------------------------------------------
// Injected before the app loads and attached to <html> (Elm replaces the node it mounts on inside <body>).
const OVERLAY = `(() => {
  if (window.__videoOverlay) return;
  window.__videoOverlay = true;
  const css = document.createElement("style");
  css.textContent = \`
    #video-caption { position: fixed; left: 8px; right: 8px; bottom: 10px; transition: opacity .4s; z-index: 2147483647; pointer-events: none;
      display: flex; justify-content: center; }
    #video-caption span { background: rgba(15,15,20,0.86); color: #fff; font: 600 14px/1.35 system-ui, sans-serif;
      padding: 7px 13px; border-radius: 999px; text-align: center; max-width: 100%; box-shadow: 0 2px 10px rgba(0,0,0,.35); }
    #video-caption:empty { display: none; }
    #video-caption.faded { opacity: 0; }
    #video-cursor { position: fixed; z-index: 2147483647; pointer-events: none; width: 20px; height: 20px; margin: -10px 0 0 -10px;
      border-radius: 50%; border: 2px solid #fff; background: rgba(230,40,60,0.7); box-shadow: 0 0 0 1px rgba(0,0,0,.5);
      transition: transform .1s ease-out; left: -50px; top: -50px; }
    #video-cursor.down { transform: scale(1.8); background: rgba(250,200,20,0.85); }
  \`;
  const mount = () => {
    document.documentElement.appendChild(css);
    const cap = document.createElement("div"); cap.id = "video-caption"; document.documentElement.appendChild(cap);
    const cur = document.createElement("div"); cur.id = "video-cursor"; document.documentElement.appendChild(cur);
    // The caption is shown for a few seconds, then fades: panels keep their Save/Cancel buttons along the bottom edge, which
    // a caption left up all step would cover. (persist keeps it, for the closing message.)
    let fadeTimer;
    window.__videoCaption = (t, persist, ms) => {
      clearTimeout(fadeTimer); cap.classList.remove("faded"); cap.innerHTML = "";
      if (!t) return;
      const s = document.createElement("span"); s.textContent = t; cap.appendChild(s);
      if (!persist) fadeTimer = setTimeout(() => cap.classList.add("faded"), ms);
    };
    addEventListener("mousemove", (e) => { cur.style.left = e.clientX + "px"; cur.style.top = e.clientY + "px"; }, true);
    addEventListener("mousedown", () => cur.classList.add("down"), true);
    addEventListener("mouseup", () => cur.classList.remove("down"), true);
  };
  if (document.documentElement) mount(); else addEventListener("DOMContentLoaded", mount);
})();`;

/**
 * Starts a recording session (`theme` is "light" or "dark", for the app and the browser). Returns `{ page, context, h, finish }`:
 *  - `h` is the paced helper kit (below);
 *  - `finish()` closes the browser (which finalizes the video) and moves it to `<outDir>/<name>.webm`.
 * `seed` is the persisted app state written to localStorage before the app starts (see browser_multi_server.cjs).
 */
async function startRecording({ name, viewport: viewportName, theme = "light", outDir, seed }) {
  if (!THEMES.includes(theme)) throw new Error(`unknown theme "${theme}" (use ${THEMES.join(" or ")})`);
  const vp = VIEWPORTS[viewportName];
  if (!vp) throw new Error(`unknown viewport "${viewportName}" (use ${Object.keys(VIEWPORTS).join(" or ")})`);
  fs.mkdirSync(outDir, { recursive: true });
  const rawDir = fs.mkdtempSync(path.join(outDir, ".raw-"));

  const browser = await chromium.launch();
  const context = await browser.newContext({
    viewport: { width: vp.width, height: vp.height },
    isMobile: vp.isMobile,
    hasTouch: vp.hasTouch,
    colorScheme: theme,
    locale: "en-US",
    timezoneId: "America/New_York",
    recordVideo: { dir: rawDir, size: { width: vp.width, height: vp.height } },
  });
  await context.addInitScript(OVERLAY);
  // The app's own light/dark preference (what the Accounts panel's appearance button stores), not just the browser's.
  await context.addInitScript((t) => { try { localStorage.setItem("rellmThemePreference", t); } catch {} }, theme);
  if (seed) {
    await context.addInitScript((s) => { try { if (!localStorage.getItem("rellmState")) localStorage.setItem("rellmState", JSON.stringify(s)); } catch {} }, seed);
  }
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(String(e)));
  // Failed / error responses from *other* servers (host + path + status only: no query strings, no bodies), so a step that
  // fails against a live server can say why in the log (blocked by CORS, 404 on the gRPC-web path, TLS, ...).
  const netProblems = [];
  const where = (u) => { try { const x = new URL(u); return /^(127\.|localhost)/.test(x.hostname) ? null : `${x.host}${x.pathname}`; } catch { return null; } };
  page.on("requestfailed", (r) => { const w = where(r.url()); if (w) netProblems.push(`${r.method()} ${w} failed: ${r.failure() && r.failure().errorText}`); });
  page.on("response", (r) => { const w = where(r.url()); if (w && r.status() >= 400) netProblems.push(`${r.request().method()} ${w} -> ${r.status()}`); });
  const h = makeHelpers(page, { viewport: viewportName, outDir });
  h.netProblems = netProblems;

  /**
   * Closes the browser (which finalizes the video) and moves the video to `<outDir>/<name>.webm`; returns that path. If the video
   * can't be saved this throws -- a run without its video has failed -- and the raw recording is kept (`.raw-*` in `outDir`).
   */
  const finish = async () => {
    const video = page.video();
    await context.close(); // the video is only complete once the page/context is closed...
    let saveError = null;
    const saved = path.join(outDir, `${name}.webm`);
    if (video) {
      await video.saveAs(saved).catch((e) => { saveError = e; }); // ...and before the browser is
    } else {
      saveError = new Error("the page had no video (recording was not on)");
    }
    await browser.close();
    if (saveError) throw new Error(`could not save the video (the raw recording is kept in ${rawDir}): ${saveError.message}`);
    fs.rmSync(rawDir, { recursive: true, force: true });
    return saved;
  };
  return { page, context, h, finish, pageErrors };
}

// ---- paced helpers ---------------------------------------------------------------------------------------------
function makeHelpers(page, { viewport, outDir }) {
  const isPhone = viewport === "phone";
  const pause = (ms = 800) => sleep(ms * PACE);

  /** Shows `text` in the caption bar (and keeps it there until the next `say`). */
  const say = async (text, { persist = false } = {}) => {
    h.caption = text;
    h.persist = persist;
    await page.evaluate(([t, p, ms]) => window.__videoCaption && window.__videoCaption(t, p, ms), [text, persist, 5000 * PACE]).catch(() => {});
    await pause(500);
  };

  const first = (target) => (typeof target === "string" ? page.locator(target) : target).first();

  /** Moves the visible cursor onto `target` (its middle, or `position`), then clicks it. */
  const click = async (target, { after = 900, timeout = 20000, position } = {}) => {
    const loc = first(target);
    await loc.waitFor({ state: "visible", timeout });
    await loc.scrollIntoViewIfNeeded();
    const box = await loc.boundingBox();
    // `position` (relative to the element) is for stretched overlay links, whose middle is covered by the card's contents.
    if (box) await page.mouse.move(box.x + (position ? position.x : box.width / 2), box.y + (position ? position.y : box.height / 2), { steps: 14 });
    await pause(250);
    await loc.click({ timeout, position });
    await pause(after);
  };

  /** Clicks into a field and types `text` one key at a time (replacing whatever was there). */
  const type = async (target, text, { after = 600 } = {}) => {
    const loc = first(target);
    await click(loc, { after: 150 });
    await loc.fill("");
    await loc.pressSequentially(text, { delay: isPhone ? 45 : 35 });
    await pause(after);
  };

  const waitText = async (text, { timeout = 20000 } = {}) => {
    // (`visible` filter: a closed panel can hold the same text, and `.first()` alone would wait on that hidden copy.)
    await page.getByText(text, { exact: false }).filter({ visible: true }).first().waitFor({ timeout });
  };

  /** Polls `fn` (async, truthy when done) every half second until it is, or throws after `timeout` ms. */
  const waitUntil = async (fn, { timeout = 20000, what = "the condition" } = {}) => {
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
      if (await fn()) return;
      await sleep(500);
    }
    throw new Error(`timed out waiting for ${what}`);
  };

  const goto = async (urlPath) => {
    await page.goto(`${ELM_URL}${urlPath}`, { waitUntil: "load" });
    await page.evaluate(([t, p, ms]) => window.__videoCaption && window.__videoCaption(t, p, ms), [h.caption || "", h.persist, 5000 * PACE]).catch(() => {});
    await pause(1200);
  };

  const shot = async (name) => { await page.screenshot({ path: path.join(outDir, `${name}.png`) }).catch(() => {}); };

  const h = { page, viewport, isPhone, pause, say, click, type, waitText, waitUntil, goto, shot, caption: "", persist: false };
  return h;
}

// ---- steps -----------------------------------------------------------------------------------------------------
/**
 * Runs a scenario's steps in order, announcing each in the caption bar and in the log.
 * A failing step ends the run (`soft: false`, the default: a real test) or is logged and skipped (`soft: true`: the
 * Jonline.io simulation, which talks to a server we don't control) -- unless the step is `critical`, i.e. everything
 * after it needs it (such as adding the remote server), which ends the run either way. An `always` step (clean-up) runs even
 * after the run ended. Returns the list of failures.
 */
function stepRunner(h, { soft }) {
  const failures = [];
  let aborted = false;
  const step = async (title, fn, { critical = false, always = false } = {}) => {
    if (aborted && !always) { console.log(`skip ${title} (an earlier step failed)`); return; }
    console.log(`step ${title}`);
    await h.say(title);
    try {
      await fn();
      console.log(`ok   ${title}`);
    } catch (e) {
      const detail = String(e && e.message || e).split("\n").slice(0, 10).join(" / ");
      console.log(`FAIL ${title} -- ${detail}`);
      failures.push(`${title}: ${detail}`);
      const net = (h.netProblems || []).slice(-8);
      if (net.length) console.log(`     recent network problems with other servers:\n       ${net.join("\n       ")}`);
      const panel = await h.page.locator(".accounts-panel").first().innerText({ timeout: 2000 }).catch(() => "");
      if (panel) console.log(`     Accounts panel says: ${panel.replace(/\s+/g, " ").slice(0, 400)}`);
      await h.shot(`failed-${failures.length}`);
      await h.say(`⚠️ Step failed: ${title}`);
      await h.pause(1500);
      if (!soft || critical) aborted = true;
    }
  };
  return { step, failures };
}

// ---- server set-up (not recorded) ------------------------------------------------------------------------------
/** Makes `username` an Admin directly in the server's database (what `rellm set_permission <user> admin on` does). */
function grantAdmin(databaseUrl, username) {
  execFileSync("psql", [databaseUrl, "-v", "ON_ERROR_STOP=1", "-c",
    `UPDATE users SET permissions = permissions || '["ADMIN"]'::jsonb WHERE username = '${username.replace(/'/g, "''")}' AND NOT permissions ? 'ADMIN'`], { stdio: "inherit" });
}

/** The persisted app state (what the Accounts panel stores) for a server a video starts out knowing about. */
const connectedServer = (host, i = 0) => ({
  frontendHost: host, enabled: true, sortOrder: i, lastConnection: { backendHost: host, port: 27707, tls: false },
});

/**
 * Runs `finish`, reports the outcome and returns whether the video was saved (a scenario that can't save its video fails).
 */
async function finishRecording(finish) {
  try {
    console.log(`video: ${await finish()}`);
    return true;
  } catch (e) {
    console.error(String(e && e.message || e));
    return false;
  }
}

module.exports = { finishRecording, VIEWPORTS, THEMES, ELM_URL, PACE, sleep, startRecording, stepRunner, grantAdmin, connectedServer };
