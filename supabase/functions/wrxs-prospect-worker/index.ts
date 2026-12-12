import { createProspectWorker } from "../_shared/prospect-worker.ts";
import { db } from "../_shared/campaign-runtime.ts";
Deno.serve(
  createProspectWorker(
    {
      secret: Deno.env.get("WRXS_CAMPAIGN_WORKER_SECRET") || "",
      apiKey: Deno.env.get("LEADOCEAN_API_KEY") || "",
      allowedWorkspaces: (Deno.env.get("WRXS_LEADOCEAN_WORKSPACES") || "")
        .split(",")
        .map((s) => s.trim())
        .filter(Boolean),
    },
    db,
  ),
);
