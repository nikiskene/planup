import { normalizePerson } from "./prospect-data.ts";
import type { ProspectDb } from "./prospect-service.ts";
const json = (body: unknown, method = "POST"): RequestInit => ({
  method,
  body: JSON.stringify(body),
});
type Job = {
  id: string;
  workspace_id: string;
  created_by: string;
  filters: Record<string, unknown>;
  cursor: string | null;
  search_after: string;
  target: number | null;
  total_created: number;
};
type Cached = {
  person_id: string;
  revealed_at: string | null;
  email: string | null;
};
class ProviderWait extends Error {
  constructor(
    public wait: number,
    public pause = false,
    public expired = false,
  ) {
    super("provider_wait");
  }
}
export function createProspectWorker(
  config: { secret: string; apiKey: string; allowedWorkspaces: string[] },
  db: ProspectDb,
  request: typeof fetch = fetch,
) {
  return async (req: Request) => {
    const reply = (body: unknown, status = 200) =>
      new Response(JSON.stringify(body), {
        status,
        headers: {
          "Content-Type": "application/json",
          "Cache-Control": "no-store",
        },
      });
    if (
      req.method !== "POST" ||
      !config.secret ||
      req.headers.get("x-wrxs-worker") !== config.secret
    )
      return reply({ error: "unauthorized" }, 401);
    if (!config.apiKey || !config.allowedWorkspaces.length)
      return reply({ processed: 0 });
    const lease = crypto.randomUUID();
    let job: Job | undefined;
    let phase = "starting";
    async function provider(path: string) {
      const r = await request("https://api.leadocean.io" + path, {
        headers: { "x-api-key": config.apiKey },
        signal: AbortSignal.timeout(15000),
      });
      if (r.status === 404 && path.startsWith('/v2/people/')) return { success: true, data: null };
      if (!r.ok) {
        const reset = Date.parse(
          r.headers.get("X-Quota-Reset") ||
            r.headers.get("X-Key-Limit-Reset") ||
            "",
        );
        const retry = Number(r.headers.get("Retry-After"));
        throw new ProviderWait(
          Number.isFinite(reset)
            ? Math.max(60, Math.ceil((reset - Date.now()) / 1000))
            : Math.max(60, Number.isFinite(retry) ? retry : 300),
          [401, 402, 403, 400].includes(r.status),
          r.status === 410,
        );
      }
      const b = await r.json();
      if (b.success !== true) throw new Error("provider_unavailable");
      return b;
    }
    async function finish(message: string, wait = 60, pause = false) {
      if (!job) return;
      await db(
        "rpc/wrxs_prospect_job_finish",
        json({
          p_job: job.id,
          p_lease: lease,
          p_message: message,
          p_wait: wait,
          p_pause: pause,
        }),
      );
    }
    try {
      job = (
        await db<Job[]>(
          "rpc/wrxs_prospect_job_claim",
          json({ p_lease: lease, p_workspaces: config.allowedWorkspaces }),
        )
      )[0];
      if (!job) return reply({ processed: 0 });
      const owned = `wrxs_prospect_jobs?id=eq.${job.id}&lease_id=eq.${lease}`;
      async function budget(kind: string, amount: number) {
        return db<number>(
          "rpc/wrxs_prospect_job_budget",
          json({
            p_job: job!.id,
            p_lease: lease,
            p_kind: kind,
            p_amount: amount,
          }),
        );
      }
      async function allowed() {
        return db<boolean>(
          "rpc/wrxs_prospect_allow_request",
          json({ p_workspace: job!.workspace_id }),
        );
      }
      let items = await db<Cached[]>(
        "rpc/wrxs_prospect_job_next",
        json({ p_job: job.id, p_lease: lease }),
      );
      if (!items.length) {
        phase = "search";
        if (Date.parse(job.search_after) > Date.now()) {
          await finish(
            "Audience checked; waiting for the next daily refresh",
            Math.ceil((Date.parse(job.search_after) - Date.now()) / 1000),
          );
          return reply({ waiting: true });
        }
        if (!(await allowed())) {
          await finish(
            "WRXS request cooldown; automatically continuing shortly",
            60,
          );
          return reply({ waiting: true });
        }
        const limit = await budget("search", 100);
        if (!limit) {
          await finish(
            "Search budget reached or job paused; checking again after budget reset",
            900,
          );
          return reply({ waiting: true });
        }
        const params = new URLSearchParams({
          count: "false",
          limit: String(limit),
          emailType: "work",
          slim: "true",
        });
        for (const [k, v] of Object.entries(job.filters))
          params.set(k, Array.isArray(v) ? v.join(",") : String(v));
        if (job.cursor) params.set("cursor", job.cursor);
        const b = await provider("/v1/people/search?" + params);
        if (!Array.isArray(b.data)) throw new Error("invalid_provider_data");
        if (b.meta?.unsupportedFilters?.length || b.meta?.totalWithheld) {
          await finish(
            "Provider could not apply all saved filters. Review the saved search.",
            60,
            true,
          );
          return reply({ paused: true });
        }
        const people = b.data
          .map(normalizePerson)
          .filter((p: ReturnType<typeof normalizePerson>) => p?.has_email);
        if (people.length) {
          await db(
            "rpc/wrxs_cache_prospects",
            json({ p_workspace: job.workspace_id, p_people: people }),
          );
          await db("wrxs_prospect_job_items", {
            ...json(
              people.map((p: { person_id: string }) => ({
                job_id: job!.id,
                person_id: p.person_id,
              })),
            ),
            headers: { Prefer: "resolution=ignore-duplicates" },
          });
        }
        const cursor =
          typeof b.meta?.nextCursor === "string" ? b.meta.nextCursor : null;
        await db(
          owned,
          json(
            {
              cursor,
              ...(!cursor
                ? {
                    search_after: new Date(Date.now() + 86400000).toISOString(),
                  }
                : {}),
            },
            "PATCH",
          ),
        );
        // Drain queued candidates first; after the last page, refresh this audience tomorrow.
        if (!cursor) {
          await db(
            owned,
            json(
              { next_run_at: new Date(Date.now() + 86400000).toISOString() },
              "PATCH",
            ),
          );
        }
        items = await db<Cached[]>(
          "rpc/wrxs_prospect_job_next",
          json({ p_job: job.id, p_lease: lease }),
        );
        if (!items.length) {
          await finish(
            cursor
              ? "Search page checked; continuing to the next page"
              : "Audience checked; searching again in 24 hours",
            cursor ? 60 : 86400,
          );
          return reply({ searched: people.length });
        }
      }
      let created = 0,
        checked = 0;
      const started = Date.now();
      for (const item of items) {
        if (Date.now() - started > 40000) break;
        if (job.target !== null && job.total_created + created >= job.target)
          break;
        if (!item.revealed_at) {
          phase = "email lookup";
          if (!(await allowed())) {
            await finish("WRXS request cooldown; queued leads retained", 60);
            return reply({ waiting: true });
          }
          if (!(await budget("enrich", 1))) {
            await finish(
              "Email lookup budget reached or job paused; queued leads retained",
              900,
            );
            return reply({ waiting: true });
          }
          const revealLease = crypto.randomUUID();
          const claimed = await db<Cached[]>(
            "rpc/wrxs_claim_prospect",
            json({
              p_workspace: job.workspace_id,
              p_person: item.person_id,
              p_lease: revealLease,
            }),
          );
          if (!claimed[0]) continue;
          const path = `wrxs_prospects?workspace_id=eq.${job.workspace_id}&person_id=eq.${item.person_id}&lease_id=eq.${revealLease}`;
          try {
            const b = await provider(
              "/v2/people/email/work?contact_id=" + item.person_id,
            );
            const email =
              typeof b.data?.email === "string"
                ? b.data.email.trim().toLowerCase()
                : null;
            if (
              email &&
              (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
                !["verified", "catch_all_valid"].includes(b.data?.status))
            ) {
              await db(
                path,
                json(
                  {
                    email: null,
                    email_status: null,
                    revealed_at: new Date().toISOString(),
                  },
                  "PATCH",
                ),
              );
            } else
              await db(
                path,
                json(
                  {
                    email,
                    email_status: b.data?.status || null,
                    verified_at: b.data?.verified_batch_date || null,
                    revealed_at: new Date().toISOString(),
                  },
                  "PATCH",
                ),
              );
          } finally {
            await db(
              path,
              json({ lease_id: null, lease_until: null }, "PATCH"),
            );
          }
        }
        phase = "save";
        const r = await db<{ created?: number }>(
          "rpc/wrxs_prospect_job_import",
          json({ p_job: job.id, p_lease: lease, p_person: item.person_id }),
        );
        created += r.created || 0;
        checked++;
      }
      await finish(
        `Checked ${checked} queued prospects; saved ${created} new leads. Continuing automatically.`,
      );
      return reply({ processed: checked, created });
    } catch (error) {
      if (error instanceof ProviderWait) {
        if (error.expired && job)
          await db(
            `wrxs_prospect_jobs?id=eq.${job.id}&lease_id=eq.${lease}`,
            json({ cursor: null }, "PATCH"),
          );
        await finish(
          error.pause
            ? "LeadOcean access or saved filters need review. Job paused."
            : error.expired
              ? "Search cursor expired; restarting the audience without repeating saved leads"
              : `LeadOcean ${phase} cooldown; automatically resuming after the requested wait`,
          error.wait,
          error.pause,
        );
        return reply({ waiting: !error.pause, paused: error.pause });
      }
      await finish(
        `Temporary ${phase} problem; queued leads retained and retry scheduled`,
        300,
      );
      return reply({ retry_scheduled: true });
    }
  };
}
