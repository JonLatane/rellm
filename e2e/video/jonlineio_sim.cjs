#!/usr/bin/env node
// Video: "Jonline.io Simulation" -- one CI server plus the real Jonline.io (the development deployment). See remote_sim.cjs.
// E2E_SIM_REMOTE_HOST overrides "jonline.io" (to rehearse the whole flow locally against a second e2e server).
require("./remote_sim.cjs").main({ id: "jonlineio-sim", remote: process.env.E2E_SIM_REMOTE_HOST || "jonline.io" });
