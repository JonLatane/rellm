#!/usr/bin/env node
// The Elm compiler, for elm-test-rs to run in run.cjs: compiles as usual, then gives the compiled `Coverage.track` a body that notes
// which expressions ran. Each one is written to a file the first time it does (a worker thread is ended without notice, so there is
// no later moment to write them all).
"use strict";
const { spawnSync } = require("child_process");
const fs = require("fs");

const args = process.argv.slice(2);
// The instrumented code and its tests are a lot to compile at once: about 12 GB when memory is free to take, but 5 GB is enough, so the
// compiler is told to tidy up before it has more than a CI runner (or a cloud sandbox), with 16 GB, can spare.
const result = spawnSync("elm", args, { stdio: "inherit", env: { GHCRTS: "-M10g", ...process.env } });
if (result.error) throw result.error;
if (result.status !== 0) process.exit(result.status === null ? 1 : result.status);

const output = (args.find((arg) => arg.startsWith("--output=")) || "").slice("--output=".length);
if (output.endsWith(".js")) {
  const compiled = fs.readFileSync(output, "utf8");
  // var $author$project$Coverage$track = F2(
  //     function (_v0, _v1) {
  const track = /(var \$author\$project\$Coverage\$track = F2\(\s*function \()(\w+), (\w+)(\) \{)/;
  // (elm-test-rs also compiles its reporter, which has no code of ours. run.cjs fails if nothing at all was tracked.)
  if (!track.test(compiled)) process.exit(0);
  const prelude = `
var _coverageSeen = new Set();
var _coverageFile = null;
function _coverageTrack(module, index) {
  var key = module + " " + index;
  if (_coverageSeen.has(key)) return;
  _coverageSeen.add(key);
  var fs = require("fs");
  if (_coverageFile === null) {
    var name = process.pid + "-" + require("worker_threads").threadId + "-" + Math.random().toString(36).slice(2);
    _coverageFile = fs.openSync(require("path").join(${JSON.stringify(process.env.ELM_COVERAGE_HITS)}, name), "a");
  }
  fs.writeSync(_coverageFile, key + "\\n");
}
`;
  fs.writeFileSync(output, compiled.replace(track, (_, head, module, index, tail) => `${prelude}${head}${module}, ${index}${tail} _coverageTrack(${module}, ${index});`));
}
