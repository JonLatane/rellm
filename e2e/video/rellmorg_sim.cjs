#!/usr/bin/env node
// Video: "Rellm.org Simulation" -- one CI server plus the real Rellm.org, added by its *backend* host (backend.rellm.org; the
// frontend host sits behind Cloudflare, which can block a GitHub runner). Rellm.org runs the "Standard Side Navigation" custom
// CSS theme, which on wide screens (1000px and up) turns the top bar into a left-hand side navigation: the "wide" viewport
// (1440x810) shows it off. See remote_sim.cjs.
// E2E_SIM_REMOTE_HOST overrides the host (to rehearse the whole flow locally against a second e2e server).
require("./remote_sim.cjs").main({
  id: "rellmorg-sim",
  remote: process.env.E2E_SIM_REMOTE_HOST || "backend.rellm.org",
  label: process.env.E2E_SIM_REMOTE_HOST ? process.env.E2E_SIM_REMOTE_HOST : "Rellm.org",
  tourLabel: "navigation (a side navigation on wide screens)",
});
