// UI flows shared by the video scenarios: each drives the real Elm SPA like a person would (clicking, typing, using the
// navigation) through the paced helpers in lib.cjs (`h`). Selectors come from frontends/elm-spa/src -- when the UI
// changes, these are the places to follow it.
const path = require("path");

const PASSWORD = require("../grpc_web.cjs").PASSWORD;
const EMBLEM = path.resolve(__dirname, "../../docs/branding/rellm/emblem.png");

/** The start of some Markdown as the page shows it (no `*`/`_` markers, no stray edge whitespace), for `h.waitText`. */
const plainStart = (markdown, n = 18) => markdown.replace(/[*_`]/g, "").slice(0, n).trim();

// ---- the Sessions page --------------------------------------------------------------------------------------------
/** Opens /sessions the way a person would: the Accounts panel's "Manage Sessions..." link (which closes the panel on arrival). */
async function openSessions(h) {
  await openAccountsPanel(h);
  await h.click(".accounts-manage-sessions-link");
  await h.page.waitForURL(/\/sessions$/, { timeout: 20000 });
  await h.page.locator(".sessions-row").first().waitFor({ timeout: 30000 });
  await h.pause(2500);
}
/** Clicks the "My Sessions"/"Admin" tab whose text contains `label` (only an admin has them). */
async function sessionsTab(h, label) {
  await h.click(h.page.locator(".sessions-tab", { hasText: label }));
  await h.pause(1500);
}
/** The usernames of the accounts the open Sessions tab lists, top to bottom. */
const sessionsAccountNames = (h) => h.page.locator(".sessions-accounts > .flip-animated-item .sessions-account-title .profile-username").allTextContents();

// ---- the Messages panel (fed by the inbox stream) ---------------------------------------------------------------
/** The text of one corner of the Messages button's badge ("" when it is hidden): top-right = unread messages. */
async function messagesBadge(h, corner = "top-right") {
  const el = h.page.locator(`.messaging-menu .corner-badge-${corner}`).first();
  if ((await el.count()) === 0) return "";
  if ((await el.getAttribute("class")).includes("count-badge-hidden")) return "";
  return ((await el.innerText()) || "").replace(/\u21bb/g, "").trim();
}
/** Waits until the Messages button's `corner` badge reads `want` ("" = hidden): the stream, not a reload, is what changes it. */
const waitMessagesBadge = (h, want, { corner = "top-right", timeout = 30000 } = {}) =>
  h.waitUntil(async () => (await messagesBadge(h, corner)) === want, { timeout, what: `the Messages badge (${corner}) to read "${want}"` });
/** Opens or closes the Messages panel with its nav button. */
async function toggleMessagesPanel(h) {
  await h.click(".messaging-menu button.nav-menu-toggle", { after: 1800 });
}

// ---- the Accounts panel ----------------------------------------------------------------------------------------
async function openAccountsPanel(h) {
  if (await h.page.locator(".accounts-menu-toggle.is-open").count() === 0) await h.click(".accounts-menu-toggle");
  await h.page.locator(".accounts-panel.nav-panel:not(.is-closed)").first().waitFor({ state: "visible" });
}
async function closeAccountsPanel(h) {
  if (await h.page.locator(".accounts-menu-toggle.is-open").count() > 0) await h.click(".accounts-menu-toggle");
}
/**
 * Opens the panel's "Add Account/Server..." form if it isn't showing already. (A closed form's fields are still in the
 * DOM -- clipped to nothing -- so "is the input visible?" can't tell; its body's `is-open` class can.)
 */
async function openAddAccountForm(h) {
  await openAccountsPanel(h);
  const open = h.page.locator(".add-account-server-form-body.is-open");
  if (await open.count() === 0) await h.click(".show-add-account-form-button", { after: 300 });
  await open.waitFor({ state: "attached" });
  await h.pause(700); // it slides open
}

/**
 * Adds a server to the panel (no account), e.g. a second Rellm server or a live one, and returns the host its new chip shows.
 * `host` may be a *backend* host (`backend.rellm.org`) -- what the app talks gRPC to -- whose chip can show the server's own
 * frontend host instead (`rellm.org`), so the chip is found by being new, not by its text; use the returned host for the server
 * from then on (`tapServer`, the account form).
 */
async function addServer(h, host) {
  const chipHosts = () => h.page.locator(".accounts-panel .server-chip .server-chip-host").allInnerTexts().then((t) => t.map((x) => x.trim()));
  const before = new Set(await chipHosts());
  await openAddAccountForm(h);
  await h.type("#account-form-server", host);
  await h.click(".add-server-button", { after: 1500 });
  // The server shows up as a chip in the servers strip once its configuration has been fetched.
  let added;
  await h.waitUntil(async () => (added = (await chipHosts()).find((x) => x && !before.has(x))), { timeout: 45000, what: `a chip for the added server ${host}` });
  return added;
}

/** Signs in through the Accounts panel. `host` defaults to the form's current server (the main one). */
async function login(h, { username, password = PASSWORD, host }) {
  await openAddAccountForm(h);
  if (host) await h.type("#account-form-server", host);
  await h.type("#account-form-username", username);
  await h.click(h.page.getByRole("button", { name: "Login", exact: true }).and(h.page.locator("button[type=button]")));
  await h.type("#account-form-password", password);
  await h.page.locator("#account-form-password").press("Enter");
  await accountRow(h, username).waitFor({ state: "visible", timeout: 30000 });
  await h.pause(1200);
}

/** Creates an account through the Accounts panel (accepting the policy dialog). */
async function createAccount(h, { username, password = PASSWORD, host }) {
  await openAddAccountForm(h);
  if (host) await h.type("#account-form-server", host);
  await h.type("#account-form-username", username);
  await h.click(h.page.getByRole("button", { name: "Create Account", exact: true }));
  await acceptPolicies(h);
  await h.type("#account-form-password", password);
  await h.page.locator("#account-form-password").press("Enter");
  await h.page.locator(".account-row-username", { hasText: username }).first().waitFor({ state: "attached", timeout: 45000 });
  await h.pause(1200);
}

/** Turns on the admin-only Debug option "Switch main server by tapping servers" (Accounts panel > Debug tab). */
async function enableMainServerSwitching(h) {
  await openAccountsPanel(h);
  await h.click(".accounts-panel-tab[title='Debug']");
  const row = h.page.locator(".admin-switch-row", { hasText: "Switch main server by tapping servers" });
  if (!(await row.locator("input[type=checkbox]").isChecked())) await h.click(row, { after: 1200 });
  if (!(await row.locator("input[type=checkbox]").isChecked())) throw new Error("the switch did not turn on");
  await h.click(".accounts-panel-tab[title='Accounts & Servers']");
}

/** Taps a server's chip in the Accounts panel, which (with the option above) makes it the main server. */
async function tapServer(h, host) {
  await openAccountsPanel(h);
  await h.click(h.page.locator(".server-chip", { hasText: host }).locator(".server-chip-top"), { after: 3000 });
}

/**
 * The dialog that shows the server's description and privacy/media policies before an account is created: "Accept and
 * Continue" stays disabled until its body has been scrolled to the bottom ("Please scroll down to read the rest first"), so
 * scroll it the way a reader would (mouse wheel, for the video), then accept.
 */
async function acceptPolicies(h) {
  const body = h.page.locator("#create-account-modal-body");
  await body.waitFor({ state: "visible", timeout: 30000 });
  const accept = h.page.getByRole("button", { name: "Accept and Continue" });
  const box = await body.boundingBox();
  if (box) await h.page.mouse.move(box.x + box.width / 2, box.y + box.height / 2, { steps: 10 });
  await h.pause(1500); // time to see the policy
  for (let i = 0; i < 80 && (await accept.isDisabled()); i++) {
    await h.page.mouse.wheel(0, 200);
    await h.pause(300);
  }
  if (await accept.isDisabled()) { // the wheel didn't get there (e.g. touch emulation): jump to the bottom
    await body.evaluate((e) => { e.scrollTop = e.scrollHeight; });
    await h.pause(500);
  }
  await h.click(accept, { timeout: 15000 });
}

const accountRow = (h, username) => h.page.locator(".account-row-main", { hasText: username }).first();

/** Makes `username` the account in use (an account row's switch), if it isn't already. */
async function switchToAccount(h, username) {
  await openAccountsPanel(h);
  const row = accountRow(h, username);
  await row.waitFor({ state: "visible" });
  if (!(await row.locator("input[type=checkbox]").isChecked())) await h.click(row.locator("label.switch"), { after: 1800 });
  await closeAccountsPanel(h);
}

/**
 * Deletes the signed-in user's own account (profile page > "Delete User" > confirm): the server removes everything they
 * made -- posts, events, replies, tags, media -- with it. How the simulations clean up after themselves on live servers.
 * Does nothing (returns false) if the account isn't in the Accounts panel.
 */
async function deleteMyAccount(h, username) {
  await openAccountsPanel(h);
  if ((await h.page.locator(".account-row-main", { hasText: username }).count()) === 0) { await closeAccountsPanel(h); return false; }
  await closeAccountsPanel(h);
  await switchToAccount(h, username);
  await openMyProfile(h, username);
  await h.click(h.page.getByRole("button", { name: "Delete User", exact: true }));
  await h.click(h.page.locator(".confirm-delete-modal").getByRole("button", { name: "Delete", exact: true }), { timeout: 30000 });
  // The confirmation closes the moment "Delete" is pressed, before the server has answered, so a closed dialog proves nothing.
  // Success removes the account from the Accounts panel; a failure shows the app's own "Couldn't Delete Account" dialog.
  const failure = h.page.locator(".confirm-delete-modal", { hasText: "Couldn't delete" });
  let failed = "";
  await h.waitUntil(async () => {
    if (await failure.isVisible()) { failed = (await failure.locator(".confirm-delete-message").innerText().catch(() => "")).trim(); return true; }
    return (await h.page.locator(".account-row-main", { hasText: username }).count()) === 0;
  }, { timeout: 60000, what: `the account to be deleted (it is still in the Accounts panel)` });
  if (failed) {
    await h.pause(2500); // the error is on screen for the video
    // Dismiss it before throwing: while it is open its backdrop blocks the page, and the caller (the clean-up loop) goes on to
    // delete the next account.
    await h.click(h.page.locator(".confirm-delete-modal").getByRole("button", { name: "OK", exact: true }), { timeout: 15000 });
    throw new Error(`the app reported that the account was not deleted: ${failed}`);
  }
  await h.pause(2500);
  return true;
}

// ---- navigation ------------------------------------------------------------------------------------------------
/** Clicks a top-nav tab ("Posts", "Events", "People", "About"), by its title or (servers can rename tabs) its URL. */
async function navTo(h, label) {
  const tab = h.page.locator(`a.nav-link[title="${label}"], a.nav-link[href$="/${label.toLowerCase()}"]`).first();
  await h.click(tab, { after: 1800 });
}

/** Clicks through every tab in the top nav (whatever this server offers), then back to Posts. */
async function tourTopNav(h) {
  const tabs = h.page.locator("a.nav-link:not(.nav-link-home)");
  // (Themes can turn the bar into a side navigation -- a grid -- on wide screens; just note which one this is.)
  const layout = await h.page.locator(".nav-links").first().evaluate((e) => getComputedStyle(e).display).catch(() => "?");
  console.log(`navigation layout: ${layout === "grid" ? "side navigation (grid)" : `top bar (${layout})`}`);
  const count = Math.min(await tabs.count(), 6);
  for (let i = 0; i < count; i++) {
    await h.click(h.page.locator("a.nav-link:not(.nav-link-home)").nth(i), { after: 2200 });
  }
}

/** The stretched link that makes a whole post card clickable; its middle is covered by the card's text, so click its corner. */
const cardLink = (card) => card.locator("a.post-card-link-overlay, a").first();
const CARD_CORNER = { position: { x: 12, y: 12 } };

/** On the Posts page, opens the first `n` posts one after another (browser back in between). */
async function browsePosts(h, n) {
  await navTo(h, "Posts");
  // A server with no posts (a fresh one) just has none to browse.
  const any = await h.page.locator("[data-post-key]").first().waitFor({ state: "visible", timeout: 15000 }).then(() => true, () => false);
  if (!any) { await h.say("(No posts here yet)"); await h.pause(1500); return; }
  for (let i = 0; i < Math.min(n, await h.page.locator("[data-post-key]").count()); i++) {
    await h.click(cardLink(h.page.locator("[data-post-key]").nth(i)), { after: 2500, ...CARD_CORNER });
    await h.page.goBack();
    await h.pause(1800);
  }
}

// ---- profile ---------------------------------------------------------------------------------------------------
async function openMyProfile(h, username) {
  await openAccountsPanel(h);
  await h.click(accountRow(h, username).locator(".account-avatar-toggle"));
  // This account's own "View Profile" link: every signed-in account has one (and a menu that can be left open).
  const viewProfile = h.page
    .locator(".account-row")
    .filter({ has: h.page.locator(".account-row-main", { hasText: username }) })
    .locator("a.account-avatar-menu-item", { hasText: "View Profile" });
  // The link's own href (it names the account's server when that isn't the main one: `/<username>@<host>`), read up front.
  const href = await viewProfile.first().getAttribute("href").catch(() => null);
  try {
    await h.click(viewProfile, { after: 1800, timeout: 6000 });
  } catch {
    // With several accounts in a short panel the account's own row can sit over its menu's link (clicks land on the row): activate the
    // link itself instead.
    await viewProfile.first().evaluate((e) => e.click()).catch(() => {});
    await h.pause(1800);
  }
  const onProfile = () => h.waitUntil(async () => decodeURIComponent(new URL(h.page.url()).pathname).includes(username), { timeout: 6000 }).then(() => true, () => false);
  if (!(await onProfile()) && href) {
    // Still not there (the click was swallowed): navigate inside the app to that same link, the way a click would. NOT a page load:
    // that would reset which server is the main one to the page's own origin, and a bare `/<username>` would then name the wrong server.
    console.log(`profile link click did not navigate; navigating in-app to ${href}`);
    await h.page.evaluate((url) => { history.pushState({}, "", url); dispatchEvent(new PopStateEvent("popstate", { state: {} })); }, href);
    await h.pause(1800);
  }
  if (!(await onProfile())) throw new Error("could not open the account's profile page");
}

async function editProfile(h, { username, realName, bio }) {
  await openMyProfile(h, username);
  const button = (name) => h.page.getByRole("button", { name, exact: true });
  const mediaChooser = h.page.waitForEvent("filechooser", { timeout: 30000 });

  await h.click(button("Edit Avatar"));
  const chooser = mediaChooser.catch(() => null);
  await h.click(".my-media-panel-add", { after: 300 });
  (await chooser)?.setFiles(EMBLEM);
  await h.page.locator(".my-media-panel-item-preview").first().waitFor({ state: "visible", timeout: 45000 });
  await h.pause(1500);
  await h.click(".my-media-panel-item-preview");
  await h.click(".profile-edit-save", { after: 1800 });

  await h.click(button("Edit Name"));
  await h.type(".profile-real-name-input", realName);
  await h.click(".profile-edit-save", { after: 1500 });
  await h.waitText(realName);

  await h.click(button("Edit Bio"));
  await h.type("#markdown-panel-editor", bio);
  await h.click(".markdown-panel-save", { after: 1800 });
  await h.waitText(plainStart(bio));
}

// ---- posts -----------------------------------------------------------------------------------------------------
async function createPost(h, { title, content }) {
  await h.click("button[title='Create New']");
  await h.type(".create-new-panel-title-input", title);
  await h.click(".create-new-panel-edit-button:has-text('Add Content')");
  await h.type("#markdown-panel-editor", content);
  await h.click(".markdown-panel-save");
  await h.click(".create-new-panel-save", { after: 2000 });
}

/** From the Posts page, opens the card whose title is `title`. */
async function openPostFromList(h, title) {
  await navTo(h, "Posts");
  await h.waitText(title);
  await h.click(cardLink(h.page.locator("[data-post-key]", { hasText: title })), { after: 1800, ...CARD_CORNER });
  await h.page.locator("h1.post-detail-title", { hasText: title }).waitFor({ state: "visible" });
}

async function editPostContent(h, newContent) {
  await h.click(".post-edit-button");
  await h.type("#markdown-panel-editor", newContent);
  await h.click(".markdown-panel-save", { after: 1800 });
  await h.waitText(plainStart(newContent));
}

/**
 * Replies to the open post. A live server may not let a brand-new user reply (Jonline.io shows such users no Reply button): with
 * `optional`, a missing button is noted in the video and the step carries on; without it (the CI server) that is a failure.
 * Returns whether a reply was made.
 */
async function replyToPost(h, text, { optional = false } = {}) {
  if (optional) {
    const available = await h.page.locator(".post-reply-button").first().waitFor({ state: "visible", timeout: 10000 }).then(() => true, () => false);
    if (!available) {
      await h.say("(This server doesn't offer new users a Reply button: skipping the comment)", { persist: true });
      await h.pause(3000);
      return false;
    }
  }
  await h.click(".post-reply-button");
  await h.type("#markdown-panel-editor", text);
  await h.click(".markdown-panel-save", { after: 2000 });
  await h.waitText(plainStart(text));
  return true;
}

// ---- events ----------------------------------------------------------------------------------------------------
/** `YYYY-MM-DDTHH:00` for `daysAhead` days from now at `hour`, the format of a datetime-local input. */
function inputTime(daysAhead, hour) {
  const t = new Date(Date.now() + daysAhead * 86400000);
  t.setHours(hour, 0, 0, 0);
  const p = (n) => String(n).padStart(2, "0");
  return `${t.getFullYear()}-${p(t.getMonth() + 1)}-${p(t.getDate())}T${p(t.getHours())}:00`;
}

async function createEvent(h, { title, content }) {
  await h.click("button[title='Create New']");
  await h.click(".create-new-panel-tab:has-text('New Event')");
  await h.type(".create-new-panel-title-input", title);
  const dates = h.page.locator(".create-new-panel-date-input");
  await dates.nth(0).fill(inputTime(2, 18));
  await dates.nth(1).fill(inputTime(2, 20));
  await h.pause(600);
  await h.click(".create-new-panel-edit-button:has-text('Add Content')");
  await h.type("#markdown-panel-editor", content);
  await h.click(".markdown-panel-save");
  await h.click(".create-new-panel-save", { after: 2000 });
}

/** From the Events page (switched to the List layout), opens the card titled `title`. */
async function openEventFromList(h, title) {
  await navTo(h, "Events");
  // The List layout where the server offers that button (some default to another and label it differently).
  const list = h.page.locator(".events-mode-button:has-text('List')");
  if (await list.count() > 0) await h.click(list, { after: 1500 });
  // A busy server (Jonline.io has hundreds of federated events, newest-first) won't show a new event near the top: find it by
  // its unique title in the page's own search box, as a person would.
  await h.type(".filter-search-input[placeholder^='Search events']", title, { after: 2500 });
  await h.waitText(title);
  await h.click(h.page.locator(".event-card", { hasText: title }).locator(".event-card-link-overlay"), { after: 1800, ...CARD_CORNER });
  await h.page.getByRole("heading", { name: title }).first().waitFor({ state: "visible" });
}

async function editEventContent(h, newContent) {
  await h.click(h.page.getByRole("button", { name: "Edit Content", exact: true }));
  await h.type("#markdown-panel-editor", newContent);
  await h.click(".markdown-panel-save", { after: 1800 });
  await h.waitText(plainStart(newContent));
}

// ---- tags (posts and events) -----------------------------------------------------------------------------------
async function tagUser(h, username) {
  await h.click(".post-tags-edit-button");
  // The search matches whole words, so type the last word of the name ("ab12" of "regular_ab12" -- the run's unique
  // suffix, so on a busy server only this run's users show up) and pick the exact user from the rows.
  await h.type("#tag-editor-search-input", username.split("_").pop());
  await h.click(h.page.locator(".user-picker-row", { hasText: username }), { timeout: 30000 });
  await h.click(".tag-editor-save", { after: 2000 });
  await h.page.locator("a, span", { hasText: username }).first().waitFor({ state: "visible" });
}

module.exports = {
  messagesBadge, waitMessagesBadge, toggleMessagesPanel,
  PASSWORD, EMBLEM,
  openSessions, sessionsTab, sessionsAccountNames,
  openAccountsPanel, closeAccountsPanel, addServer, login, createAccount, switchToAccount, accountRow,
  enableMainServerSwitching, tapServer, tourTopNav, browsePosts,
  deleteMyAccount,
  navTo, openMyProfile, editProfile,
  createPost, openPostFromList, editPostContent, replyToPost,
  createEvent, openEventFromList, editEventContent, tagUser,
};
