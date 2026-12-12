import { useCallback, useEffect, useState } from "react";
import { prospectRequest, type Filters } from "../../../lib/prospects";
type Saved = { id: string; name: string; brief: string; filters: Filters };
type Job = {
  id: string;
  name: string;
  status: string;
  target: number | null;
  total_created: number;
  total_existing: number;
  total_checked: number;
  next_run_at: string;
  last_message: string;
  search_daily: number;
  search_weekly: number;
  enrich_daily: number;
  enrich_weekly: number;
};
const input = "rounded-lg border px-3 py-2 text-sm w-full";
const button = "rounded-lg border px-3 py-2 text-sm disabled:opacity-40";
export default function ProspectJobsPanel({
  workspace,
  brief,
  criteria,
  onLoad,
  tags,
}: {
  workspace: string;
  brief: string;
  criteria: () => Filters;
  onLoad: (search: Saved) => void;
  tags: { id: string; name: string }[];
}) {
  const [searches, setSearches] = useState<Saved[]>([]),
    [jobs, setJobs] = useState<Job[]>([]),
    [selected, setSelected] = useState(""),
    [name, setName] = useState(""),
    [tag, setTag] = useState("");
  const [target, setTarget] = useState("500"),
    [searchDaily, setSearchDaily] = useState(500),
    [searchWeekly, setSearchWeekly] = useState(2500),
    [enrichDaily, setEnrichDaily] = useState(100),
    [enrichWeekly, setEnrichWeekly] = useState(500);
  const [busy, setBusy] = useState(false),
    [error, setError] = useState(""),
    [notice, setNotice] = useState("");
  const [activity, setActivity] = useState<{
    id: string;
    events: { message: string; created_at: string }[];
    usage: { day: string; search: number; enrich: number }[];
  } | null>(null);
  const reload = useCallback(async () => {
    const r = await prospectRequest<{ searches: Saved[]; jobs: Job[] }>(
      workspace,
      { action: "saved_list" },
    );
    setSearches(r.searches);
    setJobs(r.jobs);
  }, [workspace]);
  useEffect(() => {
    void reload().catch((e) => setError(e.message));
    const timer = setInterval(() => {
      void reload().catch(() => {});
    }, 30000);
    return () => clearInterval(timer);
  }, [reload]);
  async function act(work: () => Promise<void>) {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      await work();
      await reload();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Unable to update prospecting");
    } finally {
      setBusy(false);
    }
  }
  async function save(asNew = false) {
    await act(async () => {
      const r = await prospectRequest<{ search: Saved }>(workspace, {
        action: "saved_save",
        id: asNew ? undefined : selected || undefined,
        name,
        brief,
        filters: criteria(),
      });
      setSelected(r.search.id);
      setName(r.search.name);
      setNotice(
        "Saved the briefing and exact search criteria. Existing jobs keep their original filters.",
      );
    });
  }
  return (
    <section className="mb-5 rounded-2xl border bg-white p-5 space-y-4">
      <h2 className="font-semibold">Saved searches & background prospecting</h2>
      <p className="text-sm text-gray-600">
        Save your ICP once. Start a background job to grow Leads while WRXS is
        closed. Jobs never send emails or enroll people into campaigns.
      </p>
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="text-sm">
          Saved search
          <select
            aria-label="Saved prospect search"
            className={input}
            value={selected}
            disabled={busy}
            onChange={(e) => {
              setSelected(e.target.value);
              const s = searches.find((s) => s.id === e.target.value);
              setName(s?.name || "");
            }}
          >
            <option value="">New saved search</option>
            {searches.map((s) => (
              <option key={s.id} value={s.id}>
                {s.name}
              </option>
            ))}
          </select>
        </label>
        <label className="text-sm">
          Search name
          <input
            aria-label="Saved search name"
            className={input}
            value={name}
            maxLength={100}
            onChange={(e) => setName(e.target.value)}
          />
        </label>
      </div>
      <div className="flex flex-wrap gap-2">
        <button
          className={button}
          disabled={busy || !selected}
          onClick={() => {
            const s = searches.find((s) => s.id === selected);
            if (s) {
              onLoad(s);
              setNotice("Loaded the saved briefing and exact filters below.");
            }
          }}
        >
          Load search
        </button>
        <button
          className={button}
          disabled={busy || !name.trim()}
          onClick={() => void save()}
        >
          Save current criteria
        </button>
        {selected && (
          <>
            <button
              className={button}
              disabled={busy || !name.trim()}
              onClick={() => void save(true)}
            >
              Save as new
            </button>
            <button
              className={button}
              disabled={busy}
              onClick={() => {
                if (
                  confirm(
                    "Delete this saved search? Existing background jobs retain their filters.",
                  )
                )
                  void act(async () => {
                    await prospectRequest(workspace, {
                      action: "saved_delete",
                      id: selected,
                    });
                    setSelected("");
                    setName("");
                  });
              }}
            >
              Delete saved search
            </button>
          </>
        )}
      </div>
      <details>
        <summary className="cursor-pointer font-medium text-sm">
          Create background job
        </summary>
        <div className="mt-3 space-y-3">
          <p className="text-xs text-gray-500">
            Uses the selected saved search, including any previously saved
            filters. Save changed criteria first. New jobs start paused. Only
            verified and confirmed catch-all-valid addresses are saved.
          </p>
          <div className="grid gap-3 sm:grid-cols-3">
            <label className="text-sm">
              Destination tag
              <select
                aria-label="Job destination tag"
                className={input}
                value={tag}
                onChange={(e) => setTag(e.target.value)}
              >
                <option value="">Choose an existing Lead tag</option>
                {tags.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="text-sm">
              New lead target (optional)
              <input
                aria-label="New lead target"
                className={input}
                type="number"
                min="1"
                max="100000"
                value={target}
                onChange={(e) => setTarget(e.target.value)}
              />
            </label>
          </div>
          <div className="grid gap-3 sm:grid-cols-4">
            {[
              ["Search records / day", searchDaily, setSearchDaily, 10000],
              ["Search records / week", searchWeekly, setSearchWeekly, 100000],
              ["Email lookups / day", enrichDaily, setEnrichDaily, 2000],
              ["Email lookups / week", enrichWeekly, setEnrichWeekly, 10000],
            ].map(([label, value, set, max]) => (
              <label key={String(label)} className="text-sm">
                {String(label)}
                <input
                  aria-label={String(label)}
                  className={input}
                  type="number"
                  min="1"
                  max={Number(max)}
                  value={Number(value)}
                  onChange={(e) =>
                    (set as (n: number) => void)(Number(e.target.value))
                  }
                />
              </label>
            ))}
          </div>
          <p className="text-xs text-gray-500">
            Budgets belong to this job; all jobs share your LeadOcean account
            limits. Day resets at 00:00 UTC and week on Monday 00:00 UTC.
            Attempts reserve budget before calling the provider, so retries may
            use budget even if no record is returned. Leave the lead target
            empty to continue until stopped. Exhausted audiences refresh after
            24 hours.
          </p>
          <button
            className={button}
            disabled={busy || !selected || !tag}
            onClick={() =>
              void act(async () => {
                await prospectRequest(workspace, {
                  action: "job_create",
                  search_id: selected,
                  tag_id: tag,
                  target: target || null,
                  search_daily: searchDaily,
                  search_weekly: searchWeekly,
                  enrich_daily: enrichDaily,
                  enrich_weekly: enrichWeekly,
                });
                setNotice(
                  "Background job created paused. Review it below and press Start.",
                );
              })
            }
          >
            Create paused job
          </button>
        </div>
      </details>
      {jobs.length > 0 && (
        <div className="space-y-3">
          {jobs.map((j) => (
            <article key={j.id} className="rounded-xl border p-4 text-sm">
              <div className="flex flex-wrap justify-between gap-2">
                <strong>{j.name}</strong>
                <span className="capitalize">{j.status}</span>
              </div>
              <p className="mt-2">
                {j.total_created} new leads
                {j.target ? ` / ${j.target} target` : ""} · {j.total_existing}{" "}
                existing skipped · {j.total_checked} checked
              </p>
              <p className="mt-1 text-gray-600">{j.last_message}</p>
              <p className="mt-1 text-xs text-gray-500">
                Search budget {j.search_daily}/day, {j.search_weekly}/week ·
                Email lookups {j.enrich_daily}/day, {j.enrich_weekly}/week
                {j.status === "running"
                  ? ` · Next check ${new Date(j.next_run_at).toLocaleString()}`
                  : ""}
              </p>
              <div className="mt-3 flex flex-wrap gap-2">
                {!["stopped", "completed"].includes(j.status) && (
                  <>
                    <button
                      className={button}
                      disabled={busy}
                      onClick={() =>
                        void act(async () => {
                          await prospectRequest(workspace, {
                            action: "job_control",
                            id: j.id,
                            status:
                              j.status === "running" ? "paused" : "running",
                          });
                        })
                      }
                    >
                      {j.status === "running"
                        ? "Pause"
                        : j.total_checked
                          ? "Resume"
                          : "Start"}
                    </button>
                    <button
                      className={button}
                      disabled={busy}
                      onClick={() => {
                        if (
                          confirm(
                            "Stop this job permanently? Its saved leads remain available.",
                          )
                        )
                          void act(async () => {
                            await prospectRequest(workspace, {
                              action: "job_control",
                              id: j.id,
                              status: "stopped",
                            });
                          });
                      }}
                    >
                      Stop
                    </button>
                  </>
                )}
                <button
                  className={button}
                  disabled={busy}
                  onClick={() =>
                    void act(async () => {
                      const r = await prospectRequest<{
                        events: { message: string; created_at: string }[];
                        usage: {
                          day: string;
                          search: number;
                          enrich: number;
                        }[];
                      }>(workspace, { action: "job_activity", id: j.id });
                      setActivity({ id: j.id, ...r });
                    })
                  }
                >
                  Activity & usage
                </button>
              </div>
              {activity?.id === j.id && (
                <div className="mt-3 space-y-1 text-xs">
                  {activity.usage.map((u) => (
                    <p key={u.day}>
                      {u.day}: {u.search} search records reserved · {u.enrich}{" "}
                      email lookups reserved
                    </p>
                  ))}
                  {activity.events.map((e, i) => (
                    <p key={i}>
                      {new Date(e.created_at).toLocaleString()}: {e.message}
                    </p>
                  ))}
                </div>
              )}
            </article>
          ))}
        </div>
      )}
      {notice && (
        <p role="status" className="text-sm text-blue-800">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="text-sm text-red-700">
          {error}
        </p>
      )}
    </section>
  );
}
