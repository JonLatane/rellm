#!/usr/bin/env node
// Video 2, "Jonline.io Simulation": one CI server (named "👾 CI Server") and the real Jonline.io. The CI server's admin
// turns on the admin-only debug option "Switch main server by tapping servers", adds Jonline.io, taps it to make it the
// main server, tours its top navigation and some posts, then creates two throwaway users *at Jonline.io* (a "primary
// author" and a "tagee") and repeats the Pure CI post/event/comment/tag flow there.
//
// Jonline.io is a live, development-channel server that may run a different protocol version than the build under test,
// so this scenario is best-effort: a failing step is logged (and shown in the video) and the run carries on, and CI
// doesn't let the job's outcome block a release. It exists to try the build against real servers and data.
//
// E2E_SIM_REMOTE_HOST overrides "jonline.io" (to rehearse the whole flow locally against a second e2e server).
// Usage: see pure_ci.cjs; run.sh starts one server for this scenario (HOSTS=<the CI server>).
const grpc = require("../grpc_web.cjs");
const { startRecording, stepRunner, grantAdmin } = require("./lib.cjs");
const f = require("./flows.cjs");

const CI_HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
const REMOTE = process.env.E2E_SIM_REMOTE_HOST || "jonline.io";
const DATABASE_URL = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
const VIEWPORT = process.env.E2E_VIDEO_VIEWPORT || "desktop";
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

(async () => {
  await prepareCiServer();
  const { h, finish, pageErrors } = await startRecording({ name: `jonlineio-sim-${VIEWPORT}`, viewport: VIEWPORT, outDir: OUT_DIR });
  const { step, failures } = stepRunner(h, { soft: true });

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
    await step(`Adding ${REMOTE}`, async () => {
      await f.addServer(h, REMOTE);
      await h.pause(1500);
    }, { critical: true });
    await step(`Tapping ${REMOTE} to make it the main server`, async () => {
      await f.tapServer(h, REMOTE);
      await f.closeAccountsPanel(h);
      await h.pause(2500);
    }, { critical: true });
    await step(`Touring ${REMOTE}'s top navigation`, async () => {
      await f.tourTopNav(h);
    });
    await step(`Browsing some of ${REMOTE}'s posts`, async () => {
      await f.browsePosts(h, 2);
    });

    await step(`Creating throwaway user 1 at ${REMOTE}: the primary author (${AUTHOR})`, async () => {
      await f.createAccount(h, { username: AUTHOR, host: REMOTE });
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

    await step(`Creating throwaway user 2 at ${REMOTE}: the tagee (${TAGEE})`, async () => {
      await f.createAccount(h, { username: TAGEE, host: REMOTE });
      await f.closeAccountsPanel(h);
    });
    await step("The tagee finds the author's post and comments on it", async () => {
      await f.openPostFromList(h, POST_TITLE);
      await f.replyToPost(h, "Nice post from the **CI tagee**!");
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
    await h.say(failures.length ? `Jonline.io simulation: finished, but ${failures.length} step(s) didn't work` : "✅ Jonline.io simulation: done", { persist: true });
    await h.pause(2500);
  } finally {
    if (pageErrors.length) console.log(`page errors: ${pageErrors.join(" | ")}`);
    const saved = await finish();
    console.log(saved ? `video: ${saved}` : "no video was saved");
  }
  if (failures.length) {
    // Non-zero so the job shows red, but the job is `continue-on-error`: this never blocks a release.
    console.error(`\n${failures.length} step(s) did not work (best-effort scenario):\n- ${failures.join("\n- ")}`);
    process.exit(1);
  }
  console.log("\nall steps passed");
})().catch((e) => { console.error(e); process.exit(2); });
