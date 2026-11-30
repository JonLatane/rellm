#!/usr/bin/env node
// Video: "Jonline.io Simulation" -- one CI server plus the real Jonline.io (the development deployment), added by its *backend*
// host (jonline.io.getj.online), since the frontend host sits behind Cloudflare, which can block a GitHub runner. See remote_sim.cjs.
// E2E_SIM_REMOTE_HOST overrides the host (to rehearse the whole flow locally against a second e2e server).
require("./remote_sim.cjs").main({
  id: "jonlineio-sim",
  remote: process.env.E2E_SIM_REMOTE_HOST || "jonline.io.getj.online",
  label: process.env.E2E_SIM_REMOTE_HOST ? process.env.E2E_SIM_REMOTE_HOST : "Jonline.io",
});
