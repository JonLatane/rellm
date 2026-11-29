#!/usr/bin/env node
// Multi-server end-to-end test: talks real gRPC-web over HTTP to several already-running Rellm servers (started by
// run.sh, each on its own loopback address with its own database and bucket) and checks they behave as independent
// servers -- each has its own users and posts, and nothing leaks between them.
//
// Usage: HOSTS=127.0.0.2,127.0.0.3 node e2e/multi_server.cjs   (HOSTS defaults to those two)

const { version, createAccount, login, createPost, postTitles } = require("./grpc_web.cjs");

const HOSTS = (process.env.HOSTS || "127.0.0.2,127.0.0.3").split(",");

// ---- the test --------------------------------------------------------------------------------------------------
let failures = 0;
function check(name, cond, detail = "") {
  console.log(`${cond ? "ok  " : "FAIL"} ${name}${!cond && detail ? ` -- ${detail}` : ""}`);
  if (!cond) failures++;
}

(async () => {
  const run = Date.now().toString(36); // unique names, so a rerun against un-reset databases still passes
  const names = HOSTS.map((_, i) => `server_${String.fromCharCode(97 + i)}`);

  // 1. Every server is up and answering gRPC-web.
  const versions = await Promise.all(HOSTS.map(version));
  HOSTS.forEach((h, i) => check(`${h} serves gRPC-web (version ${versions[i]})`, !!versions[i]));
  check("all servers run the same build", new Set(versions).size === 1, versions.join(" vs "));

  // 2. One account and one public post per server, plus the *same* username on every server: possible only if each
  //    server has its own users table, i.e. its own database.
  const tokens = [];
  for (const [i, host] of HOSTS.entries()) {
    const tok = await createAccount(host, `only_on_${names[i]}_${run}`);
    tokens.push(tok);
    await createPost(host, tok, `Post from ${names[i]} ${run}`, `Written on ${host}`);
    check(`${host}: same username can be created on every server`, !!(await createAccount(host, `shared_name_${run}`)));
  }

  // 3. Isolation: each server lists only its own posts, and accounts exist only where they were created.
  for (const [i, host] of HOSTS.entries()) {
    const titles = (await postTitles(host, tokens[i])).filter((t) => t.endsWith(run));
    check(`${host}: lists exactly its own post`, titles.length === 1 && titles[0] === `Post from ${names[i]} ${run}`, JSON.stringify(titles));
    check(`${host}: its own user can log in`, (await login(host, `only_on_${names[i]}_${run}`)).ok);
    for (const [j, other] of HOSTS.entries()) {
      if (j === i) continue;
      const r = await login(host, `only_on_${names[j]}_${run}`);
      check(`${host}: user created on ${other} does not exist here`, !r.ok);
    }
  }

  console.log(failures ? `\n${failures} check(s) failed` : "\nall multi-server checks passed");
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
