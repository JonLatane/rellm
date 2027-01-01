#!/usr/bin/env node
// Runs the Elm tests with coverage and writes an LCOV report: `make coverage` in frontends/elm-spa.
//
// Elm has no coverage support of its own. `elm-instrument` (the instrumenter behind the elm-coverage package, which itself no longer
// runs with our Elm and test runner) rewrites a *copy* of src/ so that every function, `let`, lambda and branch first calls
// `Coverage.track <module> <index>`, and lists where each one is in the source. This script makes that copy, runs the usual
// elm-test-rs on it with a compiler wrapper (elm-with-tracking.cjs) that makes `track` write down what ran, and maps it back to lines.
// The project's own files are never touched; everything is written to .coverage/ (gitignored).
//
// Arguments: the LCOV file to write (default .coverage/lcov.info), then any extra elm-test-rs arguments (e.g. --offline).
"use strict";
const { execFileSync, spawn } = require("child_process");
const crypto = require("crypto");
const fs = require("fs");
const os = require("os");
const path = require("path");

const project = path.resolve(__dirname, "..");
const work = path.join(project, ".coverage");
const copy = path.join(work, "project");
const hits = path.join(work, "hits");
const output = path.resolve(process.argv[2] || path.join(work, "lcov.info"));
const testArgs = process.argv.slice(3);

// Generated code: not ours to test, and most of what there would be to instrument.
const GENERATED = path.join("src", "Proto");

// The instrumenter's release, by platform. Its checksum is checked, since we run what we download.
const INSTRUMENTER = {
  url: "https://github.com/zwilias/elm-instrument/releases/download/0.0.7/",
  files: {
    "linux-x64": ["linux-x64.tar.gz", "b73b55d15d109a4ed68ec3585bc6c4062bb9a9c38aee7d4fbb625d898c58c823"],
    "darwin-x64": ["osx-x64.tar.gz", "f1ca167dd210742efb6744085a14696eea675e88a6e0f9181015084febd43467"],
    "darwin-arm64": ["osx-x64.tar.gz", "f1ca167dd210742efb6744085a14696eea675e88a6e0f9181015084febd43467"], // (Rosetta)
  },
};

function instrumenter() {
  const release = INSTRUMENTER.files[`${process.platform}-${process.arch}`];
  if (!release) throw new Error(`elm-instrument has no build for ${process.platform}-${process.arch}`);
  const [file, sha256] = release;
  const dir = path.join(work, "bin");
  const archive = path.join(dir, file);
  const isGood = () =>
    fs.existsSync(archive) && crypto.createHash("sha256").update(fs.readFileSync(archive)).digest("hex") === sha256;
  fs.mkdirSync(dir, { recursive: true });
  if (!isGood()) {
    execFileSync("curl", ["-fsSL", "--retry", "3", "-o", archive, INSTRUMENTER.url + file], { stdio: "inherit" });
    if (!isGood()) throw new Error(`${file} doesn't have the expected checksum`);
  }
  execFileSync("tar", ["xzf", archive, "-C", dir]);
  return path.join(dir, "elm-instrument");
}

function elmFiles(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) return elmFiles(file);
    return entry.name.endsWith(".elm") ? [file] : [];
  });
}

// Instruments the files in place, a process per CPU, and returns { module: [{ from, to }] }. elm-instrument writes what it found
// to .coverage/info.json under its current directory, so each process gets a directory of its own.
async function instrument(files) {
  const binary = instrumenter();
  const shards = Array.from({ length: Math.min(os.cpus().length, files.length) }, () => []);
  const bySize = files.map((file) => [fs.statSync(file).size, file]).sort((a, b) => b[0] - a[0]);
  bySize.forEach(([, file], i) => shards[i % shards.length].push(file));
  const infos = await Promise.all(
    shards.map(async (shard, i) => {
      const cwd = path.join(work, `shard-${i}`);
      const info = path.join(cwd, ".coverage", "info.json");
      fs.mkdirSync(path.dirname(info), { recursive: true });
      const found = {};
      for (const file of shard) {
        await new Promise((resolve, reject) => {
          const child = spawn(binary, [file], { cwd, stdio: ["ignore", "ignore", "inherit"] });
          child.on("error", reject);
          child.on("exit", (code) => (code === 0 ? resolve() : reject(new Error(`elm-instrument failed on ${file}`))));
        });
        Object.assign(found, JSON.parse(fs.readFileSync(info, "utf8")));
      }
      return found;
    })
  );
  return Object.assign({}, ...infos);
}

// { module: Set of the indexes that ran }, from every worker's file of `<module> <index>` lines.
function readHits() {
  const ran = {};
  for (const name of fs.readdirSync(hits)) {
    for (const line of fs.readFileSync(path.join(hits, name), "utf8").split("\n")) {
      const [module, index] = line.split(" ");
      if (index !== undefined) (ran[module] = ran[module] || new Set()).add(Number(index));
    }
  }
  return ran;
}

// Whether each line ran: that of the innermost expression it is in. A line with several (`if a then b else c`) ran if any did.
function linesOf(source, regions, ran) {
  const text = source.split("\n");
  const isBefore = (a, b) => a.line - b.line || a.column - b.column;
  const outermostFirst = regions
    .map((region, index) => ({ ...region, hit: ran.has(index) }))
    .sort((a, b) => isBefore(a.from, b.from) || isBefore(b.to, a.to));
  const lines = new Map();
  for (const { from, to, hit } of outermostFirst) {
    for (let line = from.line; line <= to.line; line++) {
      const content = text[line - 1];
      const startsInside = line > from.line || !content.slice(0, from.column - 1).trim();
      const endsInside = line < to.line || !content.slice(to.column - 1).trim();
      lines.set(line, startsInside && endsInside ? hit : hit || lines.get(line) === true);
    }
  }
  return [...lines].sort((a, b) => a[0] - b[0]);
}

async function main() {
  for (const name of fs.existsSync(work) ? fs.readdirSync(work) : []) {
    if (name !== "bin") fs.rmSync(path.join(work, name), { recursive: true, force: true });
  }
  fs.mkdirSync(hits, { recursive: true });
  for (const name of ["elm.json", "src", "tests", path.join(".elm-spa", "defaults"), path.join(".elm-spa", "generated")]) {
    fs.cpSync(path.join(project, name), path.join(copy, name), { recursive: true });
  }

  const files = elmFiles(path.join(copy, "src")).filter((file) => !path.relative(copy, file).startsWith(GENERATED + path.sep));
  const info = await instrument(files);
  fs.copyFileSync(path.join(__dirname, "Coverage.elm"), path.join(copy, "src", "Coverage.elm"));

  const bin = path.join(project, "node_modules", ".bin");
  execFileSync(path.join(bin, "elm-test-rs"), ["--project", copy, "--compiler", path.join(__dirname, "elm-with-tracking.cjs"), ...testArgs], {
    cwd: copy,
    stdio: "inherit",
    env: { ...process.env, PATH: bin + path.delimiter + process.env.PATH, ELM_COVERAGE_HITS: hits },
  });

  const ran = readHits();
  if (!Object.keys(ran).length) throw new Error("The tests ran, but nothing was tracked: the compiler wrapper isn't working");
  const report = files.map((file) => {
    const relative = path.relative(copy, file);
    const module = path.relative(path.join(copy, "src"), file).replace(/\.elm$/, "").split(path.sep).join(".");
    if (!info[module]) throw new Error(`elm-instrument said nothing about ${module}`);
    const lines = linesOf(fs.readFileSync(path.join(project, relative), "utf8"), info[module], ran[module] || new Set());
    return [`SF:${path.join(project, relative)}`, ...lines.map(([line, hit]) => `DA:${line},${hit ? 1 : 0}`), "end_of_record"].join("\n");
  });
  fs.mkdirSync(path.dirname(output), { recursive: true });
  fs.writeFileSync(output, report.join("\n") + "\n");
  console.log(`Wrote ${output}`);
}

main().catch((error) => {
  console.error(error.message || error);
  process.exit(1);
});
