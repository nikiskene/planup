import { describe, it, expect, vi } from "vitest";
import { createProspectWorker } from "./prospect-worker";
import { prospectJobs } from "./prospect-jobs";
import type { ProspectDb } from "./prospect-service";
const W = "11111111-1111-4111-8111-111111111111",
  U = "22222222-2222-4222-8222-222222222222",
  J = "33333333-3333-4333-8333-333333333333";
const job = {
  id: J,
  workspace_id: W,
  created_by: U,
  filters: { country: ["AT"] },
  cursor: null,
  search_after: new Date(0).toISOString(),
  target: 100,
  total_created: 0,
};
function fixture(
  options: {
    budget?: number;
    status?: number;
    reset?: string;
    items?: {
      person_id: string;
      revealed_at: string | null;
      email: string | null;
    }[];
  } = {},
) {
  const calls: { path: string; init?: RequestInit }[] = [];
  const db: ProspectDb = vi.fn(
    async <T>(path: string, init?: RequestInit): Promise<T> => {
      calls.push({ path, init });
      if (path === "rpc/wrxs_prospect_job_claim") return [job] as T;
      if (path === "rpc/wrxs_prospect_job_next")
        return (options.items || []) as T;
      if (path === "rpc/wrxs_prospect_allow_request") return true as T;
      if (path === "rpc/wrxs_prospect_job_budget")
        return (options.budget ?? 100) as T;
      if (path === "rpc/wrxs_claim_prospect")
        return [{ person_id: "123" }] as T;
      if (path === "rpc/wrxs_prospect_job_import") return { created: 1 } as T;
      return [] as T;
    },
  );
  const fetcher = vi.fn(async () =>
    options.status
      ? new Response("{}", {
          status: options.status,
          headers: options.reset
            ? { "X-Quota-Reset": options.reset }
            : { "Retry-After": "60" },
        })
      : Response.json({ success: true, data: [], meta: {} }),
  );
  const handle = createProspectWorker(
    {
      secret: "private-worker",
      apiKey: "private-provider",
      allowedWorkspaces: [W],
    },
    db,
    fetcher,
  );
  const req = (secret = "private-worker") =>
    new Request("https://db.example/worker", {
      method: "POST",
      headers: { "x-wrxs-worker": secret },
    });
  return { db, calls, fetcher, handle, req };
}
const finish = (calls: { path: string; init?: RequestInit }[]) =>
  JSON.parse(
    String(
      calls.find((c) => c.path === "rpc/wrxs_prospect_job_finish")?.init?.body,
    ),
  );
describe("Background prospect worker boundaries", () => {
  it("rejects unauthenticated scheduler calls before touching jobs", async () => {
    const f = fixture();
    expect((await f.handle(f.req("wrong"))).status).toBe(401);
    expect(f.db).not.toHaveBeenCalled();
    expect(f.fetcher).not.toHaveBeenCalled();
  });
  it("does not call LeadOcean when a job budget has been exhausted", async () => {
    const f = fixture({ budget: 0 });
    await f.handle(f.req());
    expect(f.fetcher).not.toHaveBeenCalled();
    expect(finish(f.calls).p_wait).toBe(900);
  });
  it("honors provider reset times without looping or logging provider secrets", async () => {
    const reset = new Date(Date.now() + 3600000).toISOString();
    const f = fixture({ status: 429, reset });
    const r = await f.handle(f.req());
    expect(f.fetcher).toHaveBeenCalledTimes(1);
    expect(finish(f.calls).p_wait).toBeGreaterThanOrEqual(3599);
    expect(finish(f.calls).p_pause).toBe(false);
    expect(JSON.stringify(await r.json())).not.toContain("private-");
  });
  it("pauses access errors rather than repeatedly reconnecting", async () => {
    const f = fixture({ status: 403 });
    await f.handle(f.req());
    expect(finish(f.calls).p_pause).toBe(true);
    expect(f.fetcher).toHaveBeenCalledTimes(1);
  });
  it("refreshes an exhausted audience tomorrow, never in a tight loop", async () => {
    const f = fixture();
    await f.handle(f.req());
    expect(finish(f.calls).p_wait).toBe(86400);
    const patch = f.calls.find(
      (c) =>
        c.path.startsWith("wrxs_prospect_jobs?") &&
        String(c.init?.body).includes("search_after"),
    );
    expect(patch).toBeTruthy();
  });
  it("finishes a no-match lookup instead of retrying it forever", async () => {
    const f=fixture({status:404,items:[{person_id:'123',revealed_at:null,email:null}]});
    await f.handle(f.req());
    expect(f.fetcher).toHaveBeenCalledTimes(1);
    expect(f.calls.some(c=>c.path.startsWith('wrxs_prospects?')&&String(c.init?.body).includes('revealed_at'))).toBe(true);
    expect(finish(f.calls).p_pause).toBe(false);
  });
  it("reuses an already revealed email without another paid provider request", async () => {
    const f = fixture({
      items: [
        { person_id: "123", revealed_at: "date", email: "qa@example.test" },
      ],
    });
    await f.handle(f.req());
    expect(f.fetcher).not.toHaveBeenCalled();
    expect(f.calls.some((c) => c.path === "rpc/wrxs_prospect_job_import")).toBe(
      true,
    );
  });
});
describe("Saved search management", () => {
  const catalog = async () => ({
    countries: [{ value: "AT", label: "Austria" }],
    industries: [],
    seniority: [],
  });
  it("scopes every list to both the verified owner and workspace", async () => {
    const db = vi.fn(async () => []) as unknown as ProspectDb;
    await prospectJobs({ action: "saved_list" }, W, U, db, catalog);
    for (const call of vi.mocked(db).mock.calls) {
      expect(call[0]).toContain(`workspace_id=eq.${W}`);
      expect(call[0]).toContain(`created_by=eq.${U}`);
    }
  });
  it("validates filters before storing a saved ICP", async () => {
    const db = vi.fn(async () => []) as unknown as ProspectDb;
    await expect(
      prospectJobs(
        {
          action: "saved_save",
          name: "ICP",
          brief: "brief",
          filters: { country: ["XX"] },
        },
        W,
        U,
        db,
        catalog,
      ),
    ).rejects.toThrow();
    expect(db).not.toHaveBeenCalled();
  });
  it("creates a paused job with a server-owned criteria snapshot", async () => {
    const db = vi.fn(
      async <T>(path: string): Promise<T> =>
        path.startsWith("wrxs_saved_searches?")
          ? ([{ id: J, name: "Saved ICP", filters: { country: ["AT"] } }] as T)
          : path.startsWith("crm_tags?")
            ? ([{ id: W }] as T)
            : ([{ id: J }] as T),
    ) as ProspectDb;
    await prospectJobs(
      {
        action: "job_create",
        search_id: J,
        tag_id: W,
        target: 500,
        search_daily: 500,
        search_weekly: 2500,
        enrich_daily: 100,
        enrich_weekly: 500,
        filters: { country: ["XX"] },
        status: "running",
        created_by: "foreign",
      },
      W,
      U,
      db,
      catalog,
    );
    const call = vi
      .mocked(db)
      .mock.calls.find((c) => c[0] === "wrxs_prospect_jobs")!;
    const b = JSON.parse(String(call[1]?.body));
    expect(b.created_by).toBe(U);
    expect(b.filters).toEqual({ country: ["AT"] });
    expect(b.status).toBeUndefined();
  });
});
