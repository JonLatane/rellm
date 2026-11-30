#!/usr/bin/env node
// Video: "Rellm.org Simulation" -- one CI server plus the real Rellm.org. Rellm.org runs the "Standard Side Navigation"
// custom CSS theme, which on wide screens (1000px and up) turns the top bar into a left-hand side navigation: the "wide"
// viewport (1440x810) shows it off. See remote_sim.cjs.
// E2E_SIM_REMOTE_HOST overrides "rellm.org" (to rehearse the whole flow locally against a second e2e server).
require("./remote_sim.cjs").main({
  id: "rellmorg-sim",
  remote: process.env.E2E_SIM_REMOTE_HOST || "rellm.org",
  tourLabel: "navigation (a side navigation on wide screens)",
});
