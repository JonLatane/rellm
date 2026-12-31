// The inbox stream, over gRPC-web from Node: `GetInbox` (one unary snapshot of messages, tags, subscriptions and
// fulfillment) and `StreamInbox` (server streaming: a snapshot first, then one frame per change).
//
//   - a new stream starts with a snapshot frame (with the server-clock cursor) and nothing else is sent until something changes;
//   - a message sent to the user arrives on their stream as a MESSAGE event within a few seconds (the poller runs once a second),
//     unread, and marking it read arrives as another event for the same message, now with `current_user_read`;
//   - the sender's own stream hears about it too; a stranger's stream hears nothing;
//   - resuming (`resume_from` = the last cursor) sends only what changed since, with no snapshot;
//   - `GetInbox` agrees with what the stream delivered;
//   - a change to the user's permissions (promoted to Admin) arrives as a fresh snapshot on their open stream, and resuming across one
//     starts with a snapshot rather than a delta;
//   - signing the session out (`DeleteRefreshTokens`) ends its open stream `Unauthenticated` before anything more is delivered to it;
//   - a bad access token ends the stream `Unauthenticated`, and a user may hold only 8 streams at once (`ResourceExhausted`).
//
// The server (and its poller interval, `logic::inbox_dispatcher`) is the real one -- nothing is faked. Needs HOSTS (first host is used).
const g = require("./grpc_web.cjs");

const HOST = (process.env.HOSTS || "127.0.0.2").split(",")[0];
// New accounts can't read personal messages; the users here are granted that straight in the first server's database (run.sh sets E2E_DATABASE_URLS).
const DATABASE_URL = (process.env.E2E_DATABASE_URLS || "").split(",")[0];
let failures = 0;
function check(name, ok, detail) {
  if (ok) console.log(`ok   - ${name}`);
  else { failures++; console.log(`FAIL - ${name}${detail === undefined ? "" : ` (${detail})`}`); }
}

// ---- protobuf bits this test needs ------------------------------------------------------------------------------
const varint = (n) => { const out = []; while (n > 0x7f) { out.push((n & 0x7f) | 0x80); n = Math.floor(n / 128); } out.push(n); return Buffer.from(out); };
const str = (field, s) => { const b = Buffer.from(s, "utf8"); return Buffer.concat([varint((field << 3) | 2), varint(b.length), b]); };
const bytesField = (field, buf) => Buffer.concat([varint((field << 3) | 2), varint(buf.length), buf]);
const varintField = (field, n) => Buffer.concat([varint(field << 3), varint(n)]);

/** `StreamInboxRequest` (resume_from = 1: a `Timestamp`, seconds = 1, nanos = 2). */
const streamRequest = (cursor) => (cursor ? bytesField(1, cursor) : Buffer.alloc(0));

/** An `InboxFrame` (cursor = 1, snapshot = 2, event = 3) as `{ cursor (raw Timestamp), kind: "snapshot" | "event" | "heartbeat", ... }`. */
function parseFrame(buf) {
  const f = g.decode(buf);
  const cursor = f.get(1)?.[0];
  if (f.has(2)) {
    const inbox = g.decode(f.get(2)[0]);
    return { cursor, kind: "snapshot", messages: (inbox.get(1) || []).map(parseMessage), tags: (inbox.get(2) || []).length };
  }
  if (f.has(3)) {
    const e = g.decode(f.get(3)[0]);
    return { cursor, kind: "event", eventKind: e.get(1)?.[0] ?? 0, entityId: g.text(e, 2), message: e.has(3) ? parseMessage(e.get(3)[0]) : undefined };
  }
  return { cursor, kind: "heartbeat" };
}
function parseMessage(buf) {
  const m = g.decode(buf);
  return { id: g.text(m, 1), body: g.text(m, 4), read: m.has(19) };
}

// ---- a streaming gRPC-web call ----------------------------------------------------------------------------------
/** Opens `StreamInbox`; `next(ms)` resolves the next frame (or null on timeout/end), `end` resolves `{ status }` when the stream is over. */
async function openStream(accessToken, cursor) {
  const message = streamRequest(cursor);
  const len = Buffer.alloc(4); len.writeUInt32BE(message.length);
  const controller = new AbortController();
  const res = await fetch(`http://${HOST}:${g.GRPC_PORT}/rellm.Rellm/StreamInbox`, {
    method: "POST",
    headers: { "content-type": "application/grpc-web+proto", accept: "application/grpc-web+proto", "x-grpc-web": "1", authorization: accessToken },
    body: Buffer.concat([Buffer.from([0]), len, message]),
    signal: controller.signal,
  });
  const queue = [];
  let waiting = null;
  let status = res.headers.get("grpc-status");
  let over = false;
  const push = (item) => { queue.push(item); if (waiting) { waiting(); waiting = null; } };
  const end = new Promise((resolve) => {
    (async () => {
      let buf = Buffer.alloc(0);
      try {
        for await (const chunk of res.body) {
          buf = Buffer.concat([buf, Buffer.from(chunk)]);
          while (buf.length >= 5) {
            const length = buf.readUInt32BE(1);
            if (buf.length < 5 + length) break;
            const flag = buf[0], payload = buf.subarray(5, 5 + length);
            buf = buf.subarray(5 + length);
            if (flag & 0x80) {
              for (const line of payload.toString("utf8").split("\r\n")) {
                const [k, ...rest] = line.split(":");
                if (k.toLowerCase() === "grpc-status") status = rest.join(":").trim();
              }
            } else push(parseFrame(payload));
          }
        }
      } catch (_) { /* aborted */ }
      over = true;
      push(null);
      resolve({ status });
    })();
  });
  const next = async (ms = 5000) => {
    if (!queue.length && !over) await Promise.race([new Promise((r) => { waiting = r; }), new Promise((r) => setTimeout(r, ms))]);
    waiting = null;
    return queue.length ? queue.shift() : null;
  };
  /** The next frame satisfying `predicate`, skipping the others (e.g. replays of earlier events); null on timeout. */
  const nextMatching = async (predicate, ms = 8000) => {
    const deadline = Date.now() + ms;
    for (;;) {
      const frame = await next(Math.max(1, deadline - Date.now()));
      if (frame === null || predicate(frame)) return frame;
      if (Date.now() >= deadline) return null;
    }
  };
  return { next, nextMatching, end, close: () => controller.abort(), headerStatus: status, ok: res.ok };
}

const sendMessage = (token, toUserId, subject, body) =>
  g.call(HOST, "SendMessage", Buffer.concat([str(1, toUserId), str(2, subject), str(3, body)]), token);
const markRead = (token, messageId) => g.call(HOST, "MarkMessagesRead", str(2, messageId), token);

(async () => {
  const suffix = Date.now().toString(36);
  const [alice, bob, carol] = [`inbox_a_${suffix}`, `inbox_b_${suffix}`, `inbox_c_${suffix}`];
  const aliceToken = await g.createAccount(HOST, alice);
  const bobToken = await g.createAccount(HOST, bob);
  const carolToken = await g.createAccount(HOST, carol);
  if (!DATABASE_URL) { console.error("E2E_DATABASE_URLS is not set (needed to grant READ_PERSONAL_MESSAGES)"); process.exit(2); }
  for (const name of [alice, bob, carol]) g.grantPermission(DATABASE_URL, name, "READ_PERSONAL_MESSAGES");
  // A permission change is announced (a RESET: send me a fresh snapshot), and the dispatcher re-reads the last 10 seconds of the
  // log -- so a stream opened right after the grants would be handed a second snapshot. Let that window pass first.
  await new Promise((resolve) => setTimeout(resolve, 11000));
  const bobId = g.text((await g.getCurrentUser(HOST, bobToken)).fields, 1);
  const aliceId = g.text((await g.getCurrentUser(HOST, aliceToken)).fields, 1);

  // A new stream: snapshot first.
  const bobStream = await openStream(bobToken);
  const carolStream = await openStream(carolToken);
  const aliceStream = await openStream(aliceToken);
  const first = await bobStream.next();
  check("a new stream starts with a snapshot", first?.kind === "snapshot", JSON.stringify(first?.kind));
  check("the snapshot carries a cursor", !!first?.cursor);
  check("a fresh account's snapshot is empty", first?.messages.length === 0 && first?.tags === 0);
  const aliceFirst = await aliceStream.next();
  check("every stream gets its own snapshot", aliceFirst?.kind === "snapshot");
  await carolStream.next();
  check("nothing more is sent while nothing changes", (await bobStream.next(1500)) === null);

  // A message to bob arrives on his stream, unread; alice (the sender) hears too; carol hears nothing.
  const sent = await sendMessage(aliceToken, bobId, "Hello", "first message");
  check("SendMessage works", sent.ok, sent.statusMessage);
  const messageId = g.text(sent.fields, 1);
  const isThatMessage = (frame) => frame.kind === "event" && frame.entityId === messageId;
  const arrived = await bobStream.nextMatching(isThatMessage);
  check("a message sent to bob arrives on his stream", !!arrived, JSON.stringify(arrived));
  check("as a MESSAGE event carrying the message, unread", arrived?.eventKind === 1 && arrived?.message?.id === messageId && arrived?.message?.read === false, JSON.stringify(arrived));
  check("with its body", arrived?.message?.body === "first message");
  check("the sender's stream gets it too", !!(await aliceStream.nextMatching(isThatMessage)));
  check("a stranger's stream hears nothing", (await carolStream.next(1500)) === null);

  // GetInbox agrees.
  const inbox = await g.call(HOST, "GetInbox", Buffer.alloc(0), bobToken);
  check("GetInbox returns the same message", inbox.ok && (inbox.fields.get(1) || []).map((m) => g.text(g.decode(m), 1)).includes(messageId), inbox.statusMessage);

  // Marking it read is another event for the same message.
  const read = await markRead(bobToken, messageId);
  check("MarkMessagesRead works", read.ok, read.statusMessage);
  const readEvent = await bobStream.nextMatching((frame) => isThatMessage(frame) && frame.message?.read === true);
  check("reading it arrives as an event with current_user_read set", !!readEvent, JSON.stringify(readEvent));
  const cursor = readEvent?.cursor;

  // Resume: only what changed since the cursor, no snapshot.
  bobStream.close();
  const second = await sendMessage(aliceToken, bobId, "Again", "second message");
  const secondId = g.text(second.fields, 1);
  const resumed = await openStream(bobToken, cursor);
  const resumedFirst = await resumed.nextMatching((frame) => frame.kind !== "heartbeat", 8000);
  check("a resumed stream does not start with a snapshot", resumedFirst?.kind === "event", JSON.stringify(resumedFirst?.kind));
  const gotSecond = resumedFirst?.entityId === secondId ? resumedFirst : await resumed.nextMatching((frame) => frame.kind === "event" && frame.entityId === secondId);
  check("and delivers the message sent while it was away", !!gotSecond);
  resumed.close();
  aliceStream.close();
  carolStream.close();

  // Promoted to Admin while a stream is open: it is sent a fresh snapshot (what they can see has changed, not just a bit of it).
  const erin = `inbox_e_${suffix}`;
  const erinToken = await g.createAccount(HOST, erin);
  const erinStream = await openStream(erinToken);
  check("(erin's stream starts with a snapshot)", (await erinStream.next())?.kind === "snapshot");
  g.grantPermission(DATABASE_URL, erin, "ADMIN");
  const promoted = await erinStream.nextMatching((frame) => frame.kind === "snapshot", 8000);
  check("a permission change arrives as a fresh snapshot", promoted?.kind === "snapshot", JSON.stringify(promoted?.kind));
  const lastCursor = promoted?.cursor;
  erinStream.close();
  // ...and resuming from a cursor from before the change starts with a snapshot, not a delta.
  const stale = await openStream(erinToken, lastCursor);
  const staleFirst = await stale.nextMatching((frame) => frame.kind !== "heartbeat", 5000);
  check("resuming across a permission change starts with a snapshot", staleFirst?.kind === "snapshot", JSON.stringify(staleFirst?.kind));
  stale.close();

  // A session signed out while its stream is open: the stream ends Unauthenticated, and the message sent after hears nothing.
  const dave = `inbox_d_${suffix}`;
  const daveTokens = await g.createAccountTokens(HOST, dave);
  g.grantPermission(DATABASE_URL, dave, "READ_PERSONAL_MESSAGES");
  await new Promise((resolve) => setTimeout(resolve, 11000));
  const daveId = g.text(g.decode(daveTokens.fields.get(3)[0]), 1);
  const daveStream = await openStream(daveTokens.access.token);
  check("(dave's stream starts with a snapshot)", (await daveStream.next())?.kind === "snapshot");
  const signedOut = await g.deleteRefreshTokens(HOST, daveTokens.access.token);
  check("(dave signed his session out)", signedOut.ok, signedOut.statusMessage);
  await sendMessage(aliceToken, daveId, "After sign-out", "should never arrive");
  const daveFrame = await daveStream.nextMatching((frame) => frame.kind === "event", 8000);
  const daveEnd = await Promise.race([daveStream.end, new Promise((r) => setTimeout(() => r({ status: "timeout" }), 8000))]);
  check("a signed-out session's open stream delivers nothing more", daveFrame === null, JSON.stringify(daveFrame));
  check("...and ends Unauthenticated (16)", String(daveEnd.status) === "16", `status ${daveEnd.status}`);

  // Bad token.
  const bad = await openStream("not-a-token");
  const badFrame = await bad.next(3000);
  const badEnd = await Promise.race([bad.end, new Promise((r) => setTimeout(() => r({ status: "timeout" }), 3000))]);
  check("a bad access token gets no frames", badFrame === null);
  check("and ends Unauthenticated (16)", String(badEnd.status ?? bad.headerStatus) === "16", `status ${badEnd.status ?? bad.headerStatus}`);

  // Cap per user.
  const held = [];
  for (let i = 0; i < 8; i++) held.push(await openStream(aliceToken));
  const firsts = await Promise.all(held.map((s) => s.next()));
  check("a user can hold 8 streams", firsts.every((f) => f?.kind === "snapshot"), JSON.stringify(firsts.map((f) => f?.kind)));
  const ninth = await openStream(aliceToken);
  const ninthEnd = await Promise.race([ninth.end, new Promise((r) => setTimeout(() => r({ status: "timeout" }), 3000))]);
  check("a ninth is refused ResourceExhausted (8)", String(ninthEnd.status ?? ninth.headerStatus) === "8", `status ${ninthEnd.status ?? ninth.headerStatus}`);
  held.forEach((s) => s.close());

  console.log(failures === 0 ? "inbox stream: all checks passed" : `inbox stream: ${failures} check(s) failed`);
  process.exit(failures === 0 ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
