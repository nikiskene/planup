import {
  ProspectError,
  UUID,
  validateFilters,
  type Catalog,
} from "./prospect-data.ts";
import type { ProspectDb } from "./prospect-service.ts";
const json = (body: unknown, method = "POST"): RequestInit => ({
  method,
  body: JSON.stringify(body),
});
export async function prospectJobs(
  body: Record<string, unknown>,
  workspace: string,
  user: string,
  db: ProspectDb,
  catalog: () => Promise<Catalog>,
) {
  const scope = `workspace_id=eq.${workspace}&created_by=eq.${user}`;
  if (body.action === "saved_list") {
    const [searches, jobs] = await Promise.all([
      db(`wrxs_saved_searches?${scope}&order=updated_at.desc&limit=100`),
      db(
        `wrxs_prospect_jobs?${scope}&select=id,name,search_id,status,tag_id,target,search_daily,search_weekly,enrich_daily,enrich_weekly,total_created,total_existing,total_checked,next_run_at,last_message,created_at&order=created_at.desc&limit=100`,
      ),
    ]);
    return { searches, jobs };
  }
  if (body.action === "saved_save") {
    const name = typeof body.name === "string" ? body.name.trim() : "";
    if (
      !name ||
      name.length > 100 ||
      typeof body.brief !== "string" ||
      body.brief.length > 4000
    )
      throw new ProspectError("invalid_saved_search");
    const filters = validateFilters(body.filters, await catalog());
    if (body.id && !UUID.test(String(body.id)))
      throw new ProspectError("invalid_saved_search");
    const rows = await db<unknown[]>(
      body.id
        ? `wrxs_saved_searches?${scope}&id=eq.${body.id}`
        : "wrxs_saved_searches",
      {
        ...json(
          {
            name,
            brief: body.brief,
            filters,
            ...(!body.id ? { workspace_id: workspace, created_by: user } : {}),
          },
          body.id ? "PATCH" : "POST",
        ),
        headers: { Prefer: "return=representation" },
      },
    );
    if (!rows[0]) throw new ProspectError("saved_search_not_found", 404);
    return { search: rows[0] };
  }
  if (body.action === "saved_delete") {
    if (!UUID.test(String(body.id)))
      throw new ProspectError("invalid_saved_search");
    await db(`wrxs_saved_searches?${scope}&id=eq.${body.id}`, {
      method: "DELETE",
    });
    return { deleted: true };
  }
  if (body.action === "job_create") {
    if (!UUID.test(String(body.search_id)) || !UUID.test(String(body.tag_id)))
      throw new ProspectError("invalid_job");
    const searches = await db<{ id: string; name: string; filters: unknown }[]>(
      `wrxs_saved_searches?${scope}&id=eq.${body.search_id}`,
    );
    const search = searches[0];
    if (!search) throw new ProspectError("saved_search_not_found", 404);
    const tags = await db<unknown[]>(
      `crm_tags?workspace_id=eq.${workspace}&id=eq.${body.tag_id}&select=id`,
    );
    if (!tags[0]) throw new ProspectError("invalid_job");
    await validateFilters(search.filters, await catalog());
    const limits: Record<string, number> = {};
    for (const [key, max] of Object.entries({
      search_daily: 10000,
      search_weekly: 100000,
      enrich_daily: 2000,
      enrich_weekly: 10000,
    })) {
      const n = Number(body[key]);
      if (!Number.isInteger(n) || n < 1 || n > max)
        throw new ProspectError("invalid_job_budget");
      limits[key] = n;
    }
    const target =
      body.target === null || body.target === "" ? null : Number(body.target);
    if (
      target !== null &&
      (!Number.isInteger(target) || target < 1 || target > 100000)
    )
      throw new ProspectError("invalid_job");
    const jobs = await db<unknown[]>("wrxs_prospect_jobs", {
      ...json({
        workspace_id: workspace,
        created_by: user,
        search_id: search.id,
        name: search.name,
        filters: search.filters,
        tag_id: body.tag_id,
        target,
        ...limits,
      }),
      headers: { Prefer: "return=representation" },
    });
    return { job: jobs[0] };
  }
  if (body.action === "job_control") {
    if (
      !UUID.test(String(body.id)) ||
      !["running", "paused", "stopped"].includes(String(body.status))
    )
      throw new ProspectError("invalid_job");
    const existing = await db<{ status: string; tag_id: string }[]>(
      `wrxs_prospect_jobs?${scope}&id=eq.${body.id}&select=status,tag_id`,
    );
    if (!existing[0] || ["stopped", "completed"].includes(existing[0].status))
      throw new ProspectError("job_closed");
    if (body.status === "running" && !existing[0].tag_id)
      throw new ProspectError("invalid_job");
    const jobs = await db<unknown[]>(
      `wrxs_prospect_jobs?${scope}&id=eq.${body.id}&status=in.(paused,running)`,
      {
        ...json(
          {
            status: body.status,
            next_run_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
            last_message:
              body.status === "running"
                ? "Queued for background processing"
                : body.status === "paused"
                  ? "Paused by owner"
                  : "Stopped by owner",
          },
          "PATCH",
        ),
        headers: { Prefer: "return=representation" },
      },
    );
    return { job: jobs[0] };
  }
  if (body.action === "job_activity") {
    if (!UUID.test(String(body.id))) throw new ProspectError("invalid_job");
    const jobs = await db<unknown[]>(
      `wrxs_prospect_jobs?${scope}&id=eq.${body.id}&select=id`,
    );
    if (!jobs[0]) throw new ProspectError("invalid_job");
    const [events, usage] = await Promise.all([
      db(
        `wrxs_prospect_job_events?job_id=eq.${body.id}&order=created_at.desc&limit=30`,
      ),
      db(
        `wrxs_prospect_job_usage?job_id=eq.${body.id}&order=day.desc&limit=14`,
      ),
    ]);
    return { events, usage };
  }
  throw new ProspectError("invalid_action");
}
