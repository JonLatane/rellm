#!/usr/bin/env node
// Keeps a "🎥 End-to-end videos" block in the pull request description up to date with this workflow run's e2e_videos jobs.
// Called by every e2e_videos job after it uploads its video (the record-e2e-video action), and once more by the e2e_video_report job when they
// have all finished (which also adds the animated previews). Idempotent and stateless: every call rebuilds the *whole* table
// from the run's jobs and artifacts, so a call that raced another (and lost) is corrected by the next one.
//
// Env: GITHUB_TOKEN, GITHUB_REPOSITORY, GITHUB_RUN_ID, PR_NUMBER (without a PR number it does nothing, e.g. on pushes to main).
// Optional: E2E_PREVIEWS_JSON -- file mapping an artifact name to the URL of its animated preview (embedded in the table).
//           E2E_REPORT_DRY_RUN=fixture.json -- no network: read {jobs, artifacts, body} from the file and print the new body.
const fs = require("fs");

// Keep in step with the e2e_videos matrix in server_ci_cd.yml (artifact name: e2e-video-<scenario>-<viewport>-<theme>; the job is named "E2E Video: <title> (<viewport>, <theme>)").
const SCENARIOS = [
  { key: "pure_ci", title: "Pure CI", viewports: ["phone", "desktop"] },
  { key: "jonlineio_sim", title: "Jonline.io Simulation", viewports: ["phone", "desktop"] },
  { key: "rellmorg_sim", title: "Rellm.org Simulation", viewports: ["phone", "desktop", "wide"] },
];
const THEMES = [["light", "☀️ Light"], ["dark", "🌙 Dark"]];
const PREVIEW_WIDTH = { phone: 130, desktop: 250, wide: 280 };
const START = "<!-- e2e-videos:start -->";
const END = "<!-- e2e-videos:end -->";

const repo = process.env.GITHUB_REPOSITORY;
const runId = Number(process.env.GITHUB_RUN_ID);
const prNumber = process.env.PR_NUMBER;
const dryRun = process.env.E2E_REPORT_DRY_RUN;
const fixture = dryRun ? JSON.parse(fs.readFileSync(dryRun, "utf8")) : null;

async function api(path, options = {}) {
  const res = await fetch(`https://api.github.com${path}`, {
    ...options,
    headers: { authorization: `Bearer ${process.env.GITHUB_TOKEN}`, accept: "application/vnd.github+json", "x-github-api-version": "2022-11-28", ...(options.headers || {}) },
  });
  if (!res.ok) throw new Error(`${options.method || "GET"} ${path} -> ${res.status} ${(await res.text()).slice(0, 200)}`);
  return res.json();
}

async function paginate(path, key) {
  const all = [];
  for (let page = 1; page < 20; page++) {
    const r = await api(`${path}${path.includes("?") ? "&" : "?"}per_page=100&page=${page}`);
    all.push(...r[key]);
    if (r[key].length < 100) break;
  }
  return all;
}

/** One table cell: the video (link + preview) if it exists, else how the job is doing. */
function cell({ artifact, job, previewUrl, viewport }) {
  const artifactUrl = artifact ? `https://github.com/${repo}/actions/runs/${runId}/artifacts/${artifact.id}` : null;
  const failed = job && job.status === "completed" && job.conclusion !== "success";
  const warn = failed ? ` ⚠️ [job had failures](${job.html_url})` : "";
  if (artifactUrl) {
    const preview = previewUrl ? `<a href="${artifactUrl}"><img src="${previewUrl}" width="${PREVIEW_WIDTH[viewport]}" alt="preview"></a><br>` : "";
    return `${preview}[🎥 Download .webm](${artifactUrl})${warn}`;
  }
  if (!job) return "…";
  if (job.status === "completed") return job.conclusion === "success" ? "— (no video)" : `❌ [failed](${job.html_url})`;
  return `⏳ [${job.status === "queued" ? "queued" : "recording"}](${job.html_url})`;
}

function buildBlock({ jobs, artifacts, previews }) {
  const byTitle = new Map();
  for (const j of jobs) {
    const m = /^E2E Video: (.+) \((\w+), (\w+)\)$/.exec(j.name); // one job per video
    if (m) byTitle.set(`${m[1]}|${m[2]}|${m[3]}`, j);
  }
  const rows = [];
  let pending = 0, done = 0, failed = 0;
  for (const s of SCENARIOS) {
    for (const viewport of s.viewports) {
      const cells = THEMES.map(([theme]) => {
        const name = `e2e-video-${s.key}-${viewport}-${theme}`;
        const job = byTitle.get(`${s.title}|${viewport}|${theme}`);
        const artifact = artifacts.find((a) => a.name === name);
        if (artifact) done++; else if (job && job.status === "completed") failed++; else pending++;
        return cell({ artifact, job, previewUrl: previews[name], viewport });
      });
      rows.push(`| ${s.title} | ${viewport} | ${cells.join(" | ")} |`);
    }
  }
  const status = pending ? `⏳ ${pending} still recording` : failed ? `${done} done, ${failed} failed` : "all done";
  return [
    START,
    `<!-- e2e-videos:run=${runId} -->`,
    "## 🎥 End-to-end videos",
    "",
    `Recorded by [this workflow run](https://github.com/${repo}/actions/runs/${runId}) (${status}; updated ${new Date().toISOString().slice(0, 16).replace("T", " ")} UTC). ` +
      "Each is a build artifact of the run (a login is needed to download it); the Jonline.io and Rellm.org simulations are best-effort, against the live servers.",
    "",
    `| Scenario | Size | ${THEMES.map(([, label]) => label).join(" | ")} |`,
    `| --- | --- | ${THEMES.map(() => "---").join(" | ")} |`,
    ...rows,
    END,
  ].join("\n");
}

function mergeIntoBody(body, block) {
  const existing = body.match(/<!-- e2e-videos:run=(\d+) -->/);
  if (existing && Number(existing[1]) > runId) return null; // a newer run already owns the block
  const start = body.indexOf(START), end = body.indexOf(END);
  if (start >= 0 && end > start) return body.slice(0, start) + block + body.slice(end + END.length);
  return `${body.trimEnd()}\n\n${block}\n`;
}

(async () => {
  if (!prNumber && !dryRun) { console.log("not a pull request: nothing to update"); return; }
  const previews = process.env.E2E_PREVIEWS_JSON && fs.existsSync(process.env.E2E_PREVIEWS_JSON) ? JSON.parse(fs.readFileSync(process.env.E2E_PREVIEWS_JSON, "utf8")) : {};
  const jobs = fixture ? fixture.jobs : await paginate(`/repos/${repo}/actions/runs/${runId}/jobs`, "jobs");
  const artifacts = fixture ? fixture.artifacts : await paginate(`/repos/${repo}/actions/runs/${runId}/artifacts`, "artifacts");
  const body = fixture ? fixture.body : (await api(`/repos/${repo}/pulls/${prNumber}`)).body || "";
  const merged = mergeIntoBody(body, buildBlock({ jobs, artifacts, previews }));
  if (merged === null) { console.log("the PR description holds a newer run's videos: leaving it"); return; }
  if (dryRun) { console.log(merged); return; }
  if (merged !== body) await api(`/repos/${repo}/pulls/${prNumber}`, { method: "PATCH", body: JSON.stringify({ body: merged }), headers: { "content-type": "application/json" } });
  console.log("PR description updated");
})().catch((e) => { console.error(e); process.exit(1); });
