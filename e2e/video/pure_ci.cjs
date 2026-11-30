#!/usr/bin/env node
// Video 1, "Pure CI": what the end-to-end run does with two servers. Both are branded (their own colors and
// emoji-containing names), the Elm SPA is opened on CI Server 1 and told about CI Server 2, and then a demo admin and a
// regular user exercise profiles, posts, events, comments and tags on CI Server 1 -- all through the real UI.
//
// This is a *test*: a failing step fails the run (the video of how far it got is still saved).
// Usage (run.sh does this): E2E_VIDEO_VIEWPORT=phone|desktop E2E_VIDEO_THEME=light|dark E2E_VIDEO_DIR=out HOSTS=127.0.0.2,127.0.0.3 \
//        E2E_DATABASE_URLS=<db url of server 1>,<db url of server 2> ELM_URL=http://127.0.0.2:1234 node e2e/video/pure_ci.cjs
const grpc = require("../grpc_web.cjs");
const { finishRecording, startRecording, stepRunner, grantAdmin } = require("./lib.cjs");
const f = require("./flows.cjs");

const HOSTS = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",");
const DATABASE_URLS = (process.env.E2E_DATABASE_URLS || "").split(",");
const VIEWPORT = process.env.E2E_VIDEO_VIEWPORT || "desktop";
const THEME = process.env.E2E_VIDEO_THEME || "light";
const OUT_DIR = process.env.E2E_VIDEO_DIR || "e2e-videos";

// ARGB. Server 1 is orange/gold, server 2 teal/silver, so they are easy to tell apart in the Accounts panel.
const SERVERS = [
  { name: "🥇CI Server 1", primary: 0xffc2410c, navigation: 0xffeab308 },
  { name: "🥈CI Server 2", primary: 0xff0f766e, navigation: 0xff94a3b8 },
];

const run = Date.now().toString(36);
const ADMIN = "demo_admin";
const REGULAR = `regular_${run}`;
const POST_TITLE = `Hello from CI Server 1 (${run})`;
const EVENT_TITLE = `CI Server 1 Meetup (${run})`;

/** Not recorded: the demo admin exists on both servers (granted Admin straight in the database) and each server is branded. */
async function prepareServers() {
  for (const [i, host] of HOSTS.slice(0, 2).entries()) {
    // (A re-run against servers that already have the admin -- local development -- logs in instead.)
    const token = await grpc.createAccount(host, ADMIN).catch(async () => {
      const r = await grpc.login(host, ADMIN);
      return grpc.text(grpc.decode(r.fields.get(2)[0]), 1);
    });
    if (DATABASE_URLS[i]) grantAdmin(DATABASE_URLS[i], ADMIN);
    else console.log(`(no database URL for ${host}: assuming ${ADMIN} is already an admin there)`);
    await grpc.brandServer(host, token, SERVERS[i]);
    console.log(`prepared ${host} as "${SERVERS[i].name}"`);
  }
}

(async () => {
  await prepareServers();
  const { page, h, finish, pageErrors } = await startRecording({ name: `pure-ci-${VIEWPORT}-${THEME}`, viewport: VIEWPORT, theme: THEME, outDir: OUT_DIR });
  const { step, failures } = stepRunner(h, { soft: false });

  let saved = false;
  try {
    await h.goto("/");
    await step("🥇 CI Server 1 is the main server -- its own colors and name", async () => {
      await h.waitText("CI Server 1");
      await h.pause(2500);
    });
    await step("Adding 🥈 CI Server 2 in the Accounts panel", async () => {
      await f.addServer(h, HOSTS[1]);
      await h.waitText("CI Server 2");
      await h.pause(2500);
      await f.closeAccountsPanel(h);
    });

    await step(`Logging in as the demo admin (${ADMIN}) on CI Server 1`, async () => {
      await f.login(h, { username: ADMIN, host: HOSTS[0] });
      await f.closeAccountsPanel(h);
    });
    await step("Editing the admin's profile: picture, real name, bio", async () => {
      await f.editProfile(h, { username: ADMIN, realName: "Demo Admin", bio: "Demo admin for the **Rellm CI** end-to-end run." });
    });

    await step("Creating a post", async () => {
      await f.createPost(h, { title: POST_TITLE, content: "The first post of the **E2E video**." });
    });
    await step("Finding the post on /posts and opening it", async () => {
      await f.openPostFromList(h, POST_TITLE);
    });
    await step("Editing the post", async () => {
      await f.editPostContent(h, "The first post of the **E2E video** -- now *edited*.");
    });

    await step("Creating an event", async () => {
      await f.createEvent(h, { title: EVENT_TITLE, content: "Come meet at the **CI meetup**." });
    });
    await step("Finding the event on /events and opening it", async () => {
      await f.openEventFromList(h, EVENT_TITLE);
    });
    await step("Editing the event", async () => {
      await f.editEventContent(h, "Come meet at the **CI meetup** -- now *edited*.");
    });

    await step(`Creating a second, regular user (${REGULAR})`, async () => {
      await f.createAccount(h, { username: REGULAR, host: HOSTS[0] });
      await f.closeAccountsPanel(h);
    });
    await step("The regular user finds the admin's post and comments on it", async () => {
      await f.openPostFromList(h, POST_TITLE);
      await f.replyToPost(h, "Nice post from the **regular user**!");
    });

    await step("Switching back to the admin in the Accounts panel", async () => {
      await f.switchToAccount(h, ADMIN);
    });
    await step("The admin tags the regular user in the post", async () => {
      await f.openPostFromList(h, POST_TITLE);
      await f.tagUser(h, REGULAR);
    });
    await step("...and in the event", async () => {
      await f.openEventFromList(h, EVENT_TITLE);
      await f.tagUser(h, REGULAR);
      await h.pause(2500);
    });
    await h.say("✅ Pure CI: done", { persist: true });
    await h.pause(2500);
  } finally {
    if (pageErrors.length) console.log(`page errors: ${pageErrors.join(" | ")}`);
    saved = await finishRecording(finish);
  }
  if (!saved) failures.push("the video could not be saved");
  if (failures.length) { console.error(`\n${failures.length} step(s) failed:\n- ${failures.join("\n- ")}`); process.exit(1); }
  console.log("\nall steps passed");
})().catch((e) => { console.error(e); process.exit(2); });
