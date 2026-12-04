#!/usr/bin/env node
// Video 1, "Pure CI": what the end-to-end run does with two servers. Both are branded (their own colors and
// emoji-containing names), the Elm SPA is opened on CI Server 1 and told about CI Server 2, and then a demo admin and a
// regular user exercise profiles, posts, events, comments and tags on CI Server 1 -- all through the real UI -- then the live
// Messages inbox stream (a message arrives and the badge rises by itself) and the sessions page.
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

    // ---- Messages: the inbox stream. One server-streaming call feeds the panel; nothing polls and nothing reloads ----
    const adminTokens = await grpc.loginTokens(HOSTS[0], ADMIN, grpc.PASSWORD);
    const regularTokens = await grpc.loginTokens(HOSTS[0], REGULAR, grpc.PASSWORD);
    if (!adminTokens.ok || !regularTokens.ok) throw new Error("the demo users couldn't sign in over gRPC for the messaging demo");
    const adminId = grpc.text((await grpc.getCurrentUser(HOSTS[0], adminTokens.access.token)).fields, 1);
    const streamCalls = [];
    h.page.on("request", (r) => { const m = r.url().match(/\/rellm\.Rellm\/(\w+)$/); if (m && ["StreamInbox", "GetInbox", "GetMessages", "GetTags", "GetMarketSubscriptions"].includes(m[1])) streamCalls.push(m[1]); });
    await step("Messages: the ✉️ button is fed by one live stream -- no polling, no reloading on page changes", async () => {
      await f.waitMessagesBadge(h, "");
      await h.pause(3000);
    });
    await step("Another device sends the admin a message: the ✉️ badge rises all by itself", async () => {
      const sent = await grpc.sendMessage(HOSTS[0], regularTokens.access.token, adminId, "Streaming hello", "Delivered over the inbox stream.");
      if (!sent.ok) throw new Error(`SendMessage failed: ${sent.status} ${sent.statusMessage}`);
      await f.waitMessagesBadge(h, "1");
      await h.pause(3500);
    });
    await step("Opening the Messages panel: the message is already there -- nothing is fetched to show it", async () => {
      const before = streamCalls.length;
      await f.toggleMessagesPanel(h);
      await h.waitText(REGULAR);
      await h.pause(2500);
      const fetched = streamCalls.slice(before);
      if (fetched.length) throw new Error(`opening the panel fetched ${fetched.join(", ")}`);
    });
    await step("A second message arrives while the panel is open: the count follows, live", async () => {
      const sent = await grpc.sendMessage(HOSTS[0], regularTokens.access.token, adminId, "Streaming hello, again", "Another one, still no reload.");
      if (!sent.ok) throw new Error(`SendMessage failed: ${sent.status} ${sent.statusMessage}`);
      await f.waitMessagesBadge(h, "2");
      await h.pause(3000);
    });
    await step("Reading the thread marks it read: the badge clears, again through the stream", async () => {
      await h.click(h.page.locator(".messaging-panel .messages-group-row", { hasText: REGULAR }), { after: 2500 });
      await f.waitMessagesBadge(h, "", { timeout: 40000 });
      await h.pause(2500);
      await f.toggleMessagesPanel(h);
    });
    await step("Moving around the app costs nothing: still one stream, no message fetches", async () => {
      const before = streamCalls.length; // (opening a thread fetched its own messages above: that is the one thing still fetched)
      await f.navTo(h, "Events");
      await f.navTo(h, "Posts");
      await h.pause(1500);
      const fetched = streamCalls.slice(before);
      if (fetched.length) throw new Error(`moving around fetched ${fetched.join(", ")}`);
      const streams = streamCalls.filter((c) => c === "StreamInbox").length;
      if (streams !== 1) throw new Error(`expected one StreamInbox call during the demo, saw ${streams}`);
    });
    // The two gRPC sign-ins above were only for sending messages: end their sessions again, so the Sessions page below
    // shows just the browser's and the devices that step adds.
    await grpc.deleteRefreshToken(HOSTS[0], adminTokens.access.token);
    await grpc.deleteRefreshToken(HOSTS[0], regularTokens.access.token);

    // ---- Sessions: where each account is signed in, and (for an admin) where everyone is ----
    await step("Opening Manage Sessions... from the Accounts panel", async () => {
      await f.openSessions(h);
    });
    await step("Each account's sessions: this browser's first, with when they were last active", async () => {
      await h.waitText("This device");
      await h.waitText("Last active");
      await h.pause(3000);
    });
    await step("Renaming this browser's session", async () => {
      const row = h.page.locator(".sessions-account").first().locator(".sessions-row").first();
      await h.click(row.getByText("Rename", { exact: true }));
      await h.type(row.locator(".sessions-rename-input"), "Demo browser");
      await h.click(row.getByText("Save", { exact: true }));
      await h.waitText("Demo browser");
      await h.pause(1500);
    });
    await step("Folding an account's sessions away, and opening them again", async () => {
      const title = h.page.locator(".sessions-account-title").first();
      await h.click(title, { after: 1500 });
      await h.click(title, { after: 1500 });
    });
    await step("Refreshing every 5 seconds, and pausing", async () => {
      await h.page.selectOption(".sessions-interval", "5");
      await h.pause(1500);
      await h.click(".sessions-pause", { after: 1800 });
      await h.click(".sessions-pause", { after: 1500 });
    });
    await step("Another device signs in as the regular user: the page notices, and the session fades in", async () => {
      const other = await grpc.loginTokens(HOSTS[0], REGULAR, grpc.PASSWORD, undefined, { deviceName: "Rellm Flutter App (iOS 17.5)" });
      if (!other.ok) throw new Error(`the other device couldn't sign in: ${other.status} ${other.statusMessage}`);
      await h.waitText("Rellm Flutter App (iOS 17.5)", { timeout: 30000 });
      await h.pause(2500);
    });
    await step("An admin also gets an Admin tab: every account on the server, most recently active first", async () => {
      await f.sessionsTab(h, "Admin");
      await h.page.locator(".sessions-accounts .sessions-account").first().waitFor({ timeout: 30000 });
      await h.pause(3000);
    });
    await step("Admin accounts start folded: opening one shows its sessions", async () => {
      await h.click(h.page.locator(".sessions-account-title").first(), { after: 2500 });
    });
    await step("A device signs in as the admin: the account jumps to the top, and its new session slides in", async () => {
      const names = await f.sessionsAccountNames(h);
      if (names[0] === ADMIN) throw new Error(`the admin is already first (${names.join(", ")}): nothing would move`);
      const other = await grpc.loginTokens(HOSTS[0], ADMIN, grpc.PASSWORD, undefined, { deviceName: "Rellm Tamagui App (Firefox 127 on Linux)" });
      if (!other.ok) throw new Error(`the other device couldn't sign in: ${other.status} ${other.statusMessage}`);
      await h.waitUntil(async () => (await f.sessionsAccountNames(h))[0] === ADMIN, { timeout: 30000, what: `${ADMIN} to move to the top` });
      await h.pause(3000);
    });
    await step("Back on the My Sessions tab", async () => {
      await f.sessionsTab(h, "My Sessions");
      await h.pause(2000);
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
