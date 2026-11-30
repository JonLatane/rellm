// The "simulation" scenarios (jonlineio_sim.cjs, rellmorg_sim.cjs): one CI server (named "👾 CI Server") and a real, live
// Rellm server. The CI server's admin turns on the admin-only debug option "Switch main server by tapping servers", adds the
// remote server, taps it to make it the main server, tours its top (or side) navigation and some posts, then creates two
// throwaway users *at the remote server* (a "primary author" and a "tagee") and repeats the Pure CI post/event/comment/tag
// flow there.
//
// The remote is a live server that may run a different protocol version than the build under test, so these scenarios are
// best-effort: a failing step is logged (and shown in the video) and the run carries on, and CI doesn't let the job's
// outcome block a release. They exist to try the build against real servers and data.
//
// Usage: see pure_ci.cjs; run.sh starts one server for these scenarios (HOSTS=<the CI server>).
const grpc = require("../grpc_web.cjs");
const { finishRecording, startRecording, stepRunner, grantAdmin } = require("./lib.cjs");
const f = require("./flows.cjs");

const CI_HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
const DATABASE_URL = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
const VIEWPORT = process.env.E2E_VIDEO_VIEWPORT || "desktop";
const THEME = process.env.E2E_VIDEO_THEME || "light";
const OUT_DIR = process.env.E2E_VIDEO_DIR || "e2e-videos";

const run = Date.now().toString(36);
const ADMIN = "demo_admin";
const AUTHOR = `ci_author_${run}`; // the "primary author" at the remote server
const TAGEE = `ci_tagee_${run}`; // the user who gets tagged
const POST_TITLE = `CI post ${run}`;
const EVENT_TITLE = `CI event ${run}`;

/** Not recorded: the CI server's admin, and the server's name and colors. */
async function prepareCiServer() {
  const token = await grpc.createAccount(CI_HOST, ADMIN).catch(async () => {
    const r = await grpc.login(CI_HOST, ADMIN);
    return grpc.text(grpc.decode(r.fields.get(2)[0]), 1);
  });
  if (DATABASE_URL) grantAdmin(DATABASE_URL, ADMIN);
  else console.log(`(no database URL: assuming ${ADMIN} is already an admin on ${CI_HOST})`);
  await grpc.brandServer(CI_HOST, token, { name: "👾 CI Server", primary: 0xff6d28d9, navigation: 0xff22c55e });
  console.log(`prepared ${CI_HOST} as "👾 CI Server"`);
}

/**
 * Rehearsing against a second local e2e server instead of a live one (E2E_SIM_REMOTE_HOST=127.0.0.3): give it what a real
 * server has that matters to the flow -- a long privacy policy, whose dialog must be scrolled to the bottom before an account
 * can be created.
 */
async function prepareLocalStandIn(host) {
  const databaseUrl = (process.env.E2E_DATABASE_URLS || "").split(",")[1];
  const token = await grpc.createAccount(host, ADMIN).catch(async () => {
    const r = await grpc.login(host, ADMIN);
    return grpc.text(grpc.decode(r.fields.get(2)[0]), 1);
  });
  if (databaseUrl) grantAdmin(databaseUrl, ADMIN);
  const policy = Array.from({ length: 30 }, (_, i) => `Policy paragraph ${i + 1}: be excellent to each other.`).join("\n\n");
  await grpc.brandServer(host, token, { name: "Stand-in remote", primary: 0xff0f766e, navigation: 0xff94a3b8, privacyPolicy: policy });
}

/**
 * `id` names the video (`<id>-<viewport>-<theme>.webm`), `remote` is the live server's *backend* host (what is added in the
 * Accounts panel -- a Cloudflare-fronted frontend host can refuse a CI runner's gRPC-web calls), `label` its display name. `tourLabel` says what its
 * navigation is called in the captions (the Rellm.org theme turns the top bar into a side navigation on wide screens).
 */
async function runSimulation({ id, remote: REMOTE, label: LABEL = REMOTE, tourLabel = "top navigation" }) {
  let shown = REMOTE; // the host the server's chip shows once added (a backend host may show its frontend host: see flows.addServer)
  await prepareCiServer();
  if (/^127\./.test(REMOTE)) await prepareLocalStandIn(REMOTE);
  const { page, h, finish, pageErrors } = await startRecording({ name: `${id}-${VIEWPORT}-${THEME}`, viewport: VIEWPORT, theme: THEME, outDir: OUT_DIR });
  const { step, failures } = stepRunner(h, { soft: true });

  let saved = false;
  try {
    await h.goto("/");
    await step("👾 CI Server is the main server", async () => {
      await h.waitText("CI Server");
      await h.pause(2000);
    });
    await step(`Logging in as the CI server's admin (${ADMIN})`, async () => {
      await f.login(h, { username: ADMIN, host: CI_HOST });
    }, { critical: true });
    await step("Admin-only debug option: “Switch main server by tapping servers”", async () => {
      await f.enableMainServerSwitching(h);
    }, { critical: true });
    await step(`Adding ${LABEL}'s backend server (${REMOTE})`, async () => {
      shown = await f.addServer(h, REMOTE);
      await h.pause(1500);
    }, { critical: true });
    await step(`Tapping ${LABEL} to make it the main server`, async () => {
      await f.tapServer(h, shown);
      await f.closeAccountsPanel(h);
      await h.pause(2500);
    }, { critical: true });
    await step(`Touring ${LABEL}'s ${tourLabel}`, async () => {
      await f.tourTopNav(h);
    });
    await step(`Browsing some of ${LABEL}'s posts`, async () => {
      await f.browsePosts(h, 2);
    });

    await step(`Creating throwaway user 1 at ${LABEL}: the primary author (${AUTHOR})`, async () => {
      await f.createAccount(h, { username: AUTHOR, host: shown });
      await f.closeAccountsPanel(h);
    }, { critical: true });
    await step("Creating a post", async () => {
      await f.createPost(h, { title: POST_TITLE, content: "A post from the **CI primary author**." });
    });
    await step("Finding the post on the Posts page and opening it", async () => {
      await f.openPostFromList(h, POST_TITLE);
    });
    await step("Editing the post", async () => {
      await f.editPostContent(h, "A post from the **CI primary author** -- now *edited*.");
    });
    await step("Creating an event", async () => {
      await f.createEvent(h, { title: EVENT_TITLE, content: "A **CI** event." });
    });
    await step("Finding the event on the Events page and opening it", async () => {
      await f.openEventFromList(h, EVENT_TITLE);
    });
    await step("Editing the event", async () => {
      await f.editEventContent(h, "A **CI** event -- now *edited*.");
    });

    await step(`Creating throwaway user 2 at ${LABEL}: the tagee (${TAGEE})`, async () => {
      await f.createAccount(h, { username: TAGEE, host: shown });
      await f.closeAccountsPanel(h);
    });
    await step("The tagee finds the author's post and comments on it", async () => {
      await f.openPostFromList(h, POST_TITLE);
      await f.replyToPost(h, "Nice post from the **CI tagee**!", { optional: true }); // (a live server may not allow it)
    });
    await step("Switching back to the primary author in the Accounts panel", async () => {
      await f.switchToAccount(h, AUTHOR);
    });
    await step("The author tags the tagee in the post", async () => {
      await f.openPostFromList(h, POST_TITLE);
      await f.tagUser(h, TAGEE);
    });
    await step("...and in the event", async () => {
      await f.openEventFromList(h, EVENT_TITLE);
      await f.tagUser(h, TAGEE);
      await h.pause(2500);
    });
    // Leave nothing behind on the live server: deleting a user deletes their posts, events, replies and tags too. Runs even
    // if an earlier step failed (the throwaway users may exist anyway); the tagee (who has a reply) first.
    await step(`Cleaning up: deleting the throwaway users (and with them their posts, events and comments) from ${LABEL}`, async () => {
      const problems = [];
      for (const username of [TAGEE, AUTHOR]) {
        try {
          if (!(await f.deleteMyAccount(h, username))) console.log(`(${username} isn't signed in: nothing to delete)`);
        } catch (e) {
          problems.push(`${username}: ${String(e.message || e).split("\n")[0]}`);
        }
      }
      if (problems.length) throw new Error(`could not delete ${problems.join("; ")}`);
    }, { always: true });
    await h.say(failures.length ? `Jonline.io simulation: finished, but ${failures.length} step(s) didn't work` : "✅ Jonline.io simulation: done", { persist: true });
    await h.pause(2500);
  } finally {
    if (pageErrors.length) console.log(`page errors: ${pageErrors.join(" | ")}`);
    saved = await finishRecording(finish);
  }
  if (!saved) failures.push("the video could not be saved");
  if (failures.length) {
    // Non-zero so the job shows red, but the job is `continue-on-error`: this never blocks a release.
    console.error(`\n${failures.length} step(s) did not work (best-effort scenario):\n- ${failures.join("\n- ")}`);
    process.exit(1);
  }
  console.log("\nall steps passed");
}

/** Runs `runSimulation` as a script: any crash is exit code 2, failed steps exit code 1. */
const main = (options) => runSimulation(options).catch((e) => { console.error(e); process.exit(2); });

module.exports = { main };
