import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Search, ExternalLink, Users, Check, Mail } from 'lucide-react';
import { useWorkspace } from '../../../contexts/WorkspaceContext';
import { useAuth } from '../../../contexts/AuthContext';
import { ProspectRequestError, prospectRequest, type Catalog, type Filters, type Prospect } from '../../../lib/prospects';
import ProspectJobsPanel from './ProspectJobsPanel';
import SaveProspectsDialog from './SaveProspectsDialog';
import { prepareBrief } from './brief';
type SearchResult = {
  people: Prospect[];
  total: number | null;
  total_is_exact: boolean;
  next_cursor: string | null;
  depth_capped: boolean;
  notice: string | null;
};
const split = (value: string) =>
  value
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
const field =
  'w-full rounded-xl border border-gray-300 bg-white px-3 py-2 text-sm focus:border-gray-900 focus:outline-none focus:ring-1 focus:ring-gray-900';
const secondary = 'rounded-xl border border-gray-300 bg-white px-4 py-2 text-sm font-medium disabled:opacity-40';
const primary = 'rounded-xl bg-gray-950 px-4 py-2 text-sm font-medium text-white disabled:opacity-40';
function FindProspects({ workspace }: { workspace: string }) {
  const [catalog, setCatalog] = useState<Catalog | null>(null),
    [available, setAvailable] = useState(false),
    [loading, setLoading] = useState(true),
    [retry, setRetry] = useState(0);
  const [saveOpen, setSaveOpen] = useState(false),
    [tags, setTags] = useState<{ id: string; name: string }[]>([]);
  const [brief, setBrief] = useState(''),
    [notes, setNotes] = useState<string[]>([]);
  const [titles, setTitles] = useState(''),
    [countries, setCountries] = useState(''),
    [industry, setIndustry] = useState(''),
    [companyKeywords, setCompanyKeywords] = useState(''),
    [profileKeywords, setProfileKeywords] = useState(''),
    [excludedTitles, setExcludedTitles] = useState(''),
    [companyName, setCompanyName] = useState(''),
    [q, setQ] = useState('');
  const [min, setMin] = useState(''),
    [max, setMax] = useState(''),
    [quality, setQuality] = useState('verified'),
    [limit, setLimit] = useState(25);
  const [people, setPeople] = useState<Prospect[]>([]),
    [selected, setSelected] = useState<Set<string>>(new Set()),
    [total, setTotal] = useState<number | null>(null),
    [exact, setExact] = useState(true),
    [cursor, setCursor] = useState<string | null>(null),
    [depthCapped, setDepthCapped] = useState(false),
    [searched, setSearched] = useState(false);
  const [busy, setBusy] = useState(''),
    [error, setError] = useState(''),
    [notice, setNotice] = useState('');
  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError('');
    prospectRequest<{ available: boolean; catalog?: Catalog; tags?: { id: string; name: string }[] }>(workspace, {
      action: 'config',
    })
      .then((result) => {
        if (!cancelled) {
          setAvailable(result.available);
          setCatalog(result.catalog || null);
          setTags(result.tags || []);
        }
      })
      .catch((cause) => {
        if (!cancelled) setError(cause.message);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [workspace, retry]);
  function invalidate() {
    setPeople([]);
    setSelected(new Set());
    setTotal(null);
    setCursor(null);
    setSearched(false);
    setNotice('');
    setError('');
  }
  function criteria(): Filters {
    const country = split(countries).map((value) => {
      const found = catalog?.countries.find(
        (c) => c.value.toLowerCase() === value.toLowerCase() || c.label.toLowerCase() === value.toLowerCase(),
      );
      if (!found) throw new Error(`Choose a recognised country: ${value}.`);
      return found.value;
    });
    const result: Filters = { emailStatus: split(quality) };
    if (country.length) result.country = country;
    for (const [key, value] of Object.entries({
      title: titles,
      companyKeywords,
      profileKeywords,
      excludeTitle: excludedTitles,
      companyName,
    }))
      if (value.trim()) Object.assign(result, { [key]: split(value) });
    if (industry) result.industry = [industry];
    if (q.trim()) result.q = q.trim();
    if (min) result.minEmployees = Number(min);
    if (max) result.maxEmployees = Number(max);
    return result;
  }
  function loadSaved(search: { brief: string; filters: Filters }) {
    invalidate();setBrief(search.brief);const f=search.filters;
    setTitles(f.title?.join(', ')||'');setCountries(f.country?.join(', ')||'');
    setIndustry(f.industry?.[0]||'');setCompanyKeywords(f.companyKeywords?.join(', ')||'');
    setProfileKeywords(f.profileKeywords?.join(', ')||'');setExcludedTitles(f.excludeTitle?.join(', ')||'');
    setCompanyName(f.companyName?.join(', ')||'');setQ(f.q||'');
    setMin(f.minEmployees===undefined?'':String(f.minEmployees));setMax(f.maxEmployees===undefined?'':String(f.maxEmployees));
    setQuality(f.emailStatus?.join(',')||'verified');setNotes([]);
  }
  function prepare() {
    if (!catalog) return;
    invalidate();
    const plan = prepareBrief(brief, catalog);
    setNotes(plan.notes);
    setTitles(plan.filters.title?.join(', ') || '');
    setCountries(
      plan.filters.country
        ?.map((value) => catalog.countries.find((c) => c.value === value)?.label || value)
        .join(', ') || '',
    );
    setIndustry(plan.filters.industry?.[0] || '');
    setCompanyKeywords(plan.filters.companyKeywords?.join(', ') || '');
    setMin(plan.filters.minEmployees ? String(plan.filters.minEmployees) : '');
    setMax(plan.filters.maxEmployees ? String(plan.filters.maxEmployees) : '');
    setProfileKeywords('');
    setExcludedTitles('');
    setCompanyName('');
    setQ('');
    setQuality('verified');
  }
  async function search(action: 'count' | 'search', next = false) {
    setBusy(action);
    setError('');
    setNotice('');
    try {
      const result = await prospectRequest<SearchResult>(workspace, {
        action,
        filters: criteria(),
        limit,
        ...(next && cursor ? { cursor } : {}),
      });
      setTotal(result.total);
      setExact(result.total_is_exact);
      setNotice(result.notice || '');
      if (action === 'search') {
        setPeople(result.people);
        setSelected(new Set());
        setCursor(result.next_cursor);
        setDepthCapped(result.depth_capped);
        setSearched(true);
      }
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Search failed.');
    } finally {
      setBusy('');
    }
  }
  const chosen = people.filter((p) => selected.has(p.person_id));
  const toReveal = chosen.filter((p) => !p.revealed_at),
    toSave = chosen.filter((p) => p.email);
  async function reveal() {
    setBusy('reveal');
    setError('');
    setNotice('');
    let completed = 0;
    try {
      for (const person of toReveal) {
        setNotice(`Retrieving ${completed + 1} of ${toReveal.length} work emails…`);
        // Stay below the workspace's 60 requests/minute guard, including search calls.
        if (completed) await new Promise((resolve) => setTimeout(resolve, 1100));
        let result: { person: Prospect };
        try {
          result = await prospectRequest<{ person: Prospect }>(workspace, {
            action: 'reveal', person_id: person.person_id,
          });
        } catch (cause) {
          if (!(cause instanceof ProspectRequestError) || cause.code !== 'workspace_rate_limited') throw cause;
          // Retry this unsent lookup once after the shared workspace window resets.
          for (let seconds = 60; seconds > 0; seconds--) {
            setNotice(`WRXS request cooldown: continuing in ${seconds}s. ${completed} of ${toReveal.length} checked.`);
            await new Promise((resolve) => setTimeout(resolve, 1000));
          }
          setNotice(`Retrieving ${completed + 1} of ${toReveal.length} work emails…`);
          result = await prospectRequest<{ person: Prospect }>(workspace, {
            action: 'reveal', person_id: person.person_id,
          });
        }
        setPeople((current) => current.map((p) => (p.person_id === person.person_id ? result.person : p)));
        completed++;
      }
      setNotice(`Checked ${completed} prospect${completed === 1 ? '' : 's'}. Available work emails are shown below.`);
    } catch (cause) {
      setNotice(`${completed} email lookups completed.`);
      setError(cause instanceof Error ? cause.message : 'Email lookup failed.');
    } finally {
      setBusy('');
    }
  }
  async function openSave() {
    setBusy('categories');
    setError('');
    try {
      const config = await prospectRequest<{ tags?: { id: string; name: string }[] }>(workspace, { action: 'config' });
      setTags(config.tags || []);
      setSaveOpen(true);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Unable to load categories.');
    } finally {
      setBusy('');
    }
  }
  async function save(tag_name: string) {
    setBusy('import');
    setError('');
    setNotice('');
    try {
      const result = await prospectRequest<{
        created: number;
        existing: number;
        saved: { person_id: string; contact_id: string }[];
        tag_name?: string | null;
        tag_id?: string | null;
      }>(workspace, { action: 'import', tag_name, person_ids: toSave.map((p) => p.person_id) });
      const saved = new Map(result.saved.map((p) => [p.person_id, p.contact_id]));
      setPeople((current) =>
        current.map((p) => (saved.has(p.person_id) ? { ...p, contact_id: saved.get(p.person_id)! } : p)),
      );
      if (result.tag_id && result.tag_name) {
        const tag = { id: result.tag_id, name: result.tag_name };
        setTags((current) =>
          [...current.filter((value) => value.id !== tag.id), tag].sort((a, b) => a.name.localeCompare(b.name)),
        );
      }
      setSelected(new Set());
      setSaveOpen(false);
      setNotice(
        `${result.created} new lead${result.created === 1 ? '' : 's'} saved. ${result.existing} already in your CRM.${result.tag_name ? ` Category “${result.tag_name}” applied to ${result.saved.length} selected lead${result.saved.length === 1 ? '' : 's'}.` : ''} Existing contact details were preserved.`,
      );
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Saving failed.');
    } finally {
      setBusy('');
    }
  }
  function toggle(id: string) {
    setSelected((current) => {
      const next = new Set(current);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }
  return (
    <div className="mx-auto max-w-6xl pb-8">
      <div className="mb-6 flex flex-wrap items-start justify-between gap-4">
        <div>
          <div className="mb-2 inline-flex items-center gap-2 rounded-full bg-blue-50 px-3 py-1 text-xs font-medium text-blue-700">
            <Search size={13} /> LeadOcean
          </div>
          <h1 className="text-3xl font-semibold text-gray-950">Find prospects</h1>
          <p className="mt-2 text-sm text-gray-600">
            Find the right people, review their work emails, and add them to your Leads.
          </p>
        </div>
        <Link to="/crm/contacts" className={secondary}>
          View Leads
        </Link>
      </div>
      {loading ? (
        <p className="rounded-2xl border bg-white p-6 text-sm text-gray-500">Connecting to LeadOcean…</p>
      ) : !available ? (
        <section className="rounded-2xl border bg-white p-6">
          <h2 className="font-semibold">
            {error ? 'Unable to connect' : 'LeadOcean is not enabled for this workspace'}
          </h2>
          <p className="mt-2 text-sm text-gray-600">
            {error || 'Your LeadOcean account is enabled for Niki Skene. Switch workspaces to use it.'}
          </p>
          <button className={`${secondary} mt-4`} onClick={() => setRetry((value) => value + 1)}>
            Try again
          </button>
        </section>
      ) : (
        <>
          <ProspectJobsPanel workspace={workspace} brief={brief} criteria={criteria} onLoad={loadSaved} tags={tags}/>
          <section className="rounded-2xl border border-gray-200 bg-white p-5 sm:p-6">
            <label htmlFor="prospect-brief" className="font-semibold text-gray-950">
              Who would you like to reach?
            </label>
            <textarea
              id="prospect-brief"
              value={brief}
              onChange={(event) => setBrief(event.target.value)}
              disabled={Boolean(busy)}
              rows={3}
              maxLength={3000}
              placeholder="For example: Find founders and managing directors at manufacturing companies in Austria and Germany with 50–500 employees."
              className={`${field} mt-3 resize-y`}
            />
            <div className="mt-3 flex flex-wrap items-center gap-3">
              <button className={secondary} disabled={!brief.trim() || Boolean(busy)} onClick={prepare}>
                Prepare search criteria
              </button>
              <span className="text-xs text-gray-500">
                Extracts supported countries, job titles, sectors and employee ranges. Review before searching.
              </span>
            </div>
            {notes.length > 0 && (
              <div role="status" className="mt-3 rounded-xl bg-blue-50 p-3 text-sm text-blue-900">
                {notes.map((note) => (
                  <p key={note}>{note}</p>
                ))}
              </div>
            )}
          </section>
          <section className="mt-5 rounded-2xl border border-gray-200 bg-white p-5 sm:p-6">
            <h2 className="font-semibold text-gray-950">Search criteria</h2>
            <p className="mt-1 text-xs text-gray-500">
              Different fields combine together. Comma-separated values within a field match any of those values.
            </p>
            <fieldset
              disabled={Boolean(busy)}
              className="mt-5 grid gap-4 sm:grid-cols-2 lg:grid-cols-3"
              onChange={invalidate}
            >
              <label className="space-y-1.5 text-sm font-medium">
                Job titles
                <input
                  value={titles}
                  onChange={(event) => setTitles(event.target.value)}
                  placeholder="Founder, Managing Director"
                  className={field}
                />
              </label>
              <label className="space-y-1.5 text-sm font-medium">
                Person’s countries
                <input
                  value={countries}
                  onChange={(event) => setCountries(event.target.value)}
                  placeholder="Austria, Germany"
                  className={field}
                />
                <span className="block text-xs font-normal text-gray-500">
                  Country names or two-letter codes, separated by commas.
                </span>
              </label>
              <label className="space-y-1.5 text-sm font-medium">
                Company keywords
                <input
                  value={companyKeywords}
                  onChange={(event) => setCompanyKeywords(event.target.value)}
                  placeholder="Manufacturing, robotics"
                  className={field}
                />
              </label>
              <label className="space-y-1.5 text-sm font-medium">
                Industry
                <select value={industry} onChange={(event) => setIndustry(event.target.value)} className={field}>
                  <option value="">Any industry</option>
                  {catalog?.industries.map((value) => (
                    <option key={value}>{value}</option>
                  ))}
                </select>
              </label>
              <div>
                <p className="mb-1.5 text-sm font-medium">Company employees</p>
                <div className="flex items-center gap-2">
                  <input
                    aria-label="Minimum employees"
                    type="number"
                    min="1"
                    max="10000000"
                    value={min}
                    onChange={(event) => setMin(event.target.value)}
                    placeholder="Min"
                    className={field}
                  />
                  <span className="text-gray-400">–</span>
                  <input
                    aria-label="Maximum employees"
                    type="number"
                    min="1"
                    max="10000000"
                    value={max}
                    onChange={(event) => setMax(event.target.value)}
                    placeholder="Max"
                    className={field}
                  />
                </div>
              </div>
              <label className="space-y-1.5 text-sm font-medium">
                Email quality
                <select value={quality} onChange={(event) => setQuality(event.target.value)} className={field}>
                  <option value="verified">Verified work emails</option>
                  <option value="verified,catch_all_valid">Verified + confirmed catch-all mailboxes</option>
                  <option value="verified,catch_all_valid,catch_all">Include unconfirmed catch-all addresses</option>
                </select>
              </label>
            </fieldset>
            <details className="mt-5">
              <summary className="cursor-pointer text-sm font-medium text-gray-600">More filters</summary>
              <fieldset disabled={Boolean(busy)} onChange={invalidate} className="mt-4 grid gap-4 sm:grid-cols-2">
                <label className="space-y-1.5 text-sm font-medium">
                  Profile keywords
                  <input
                    value={profileKeywords}
                    onChange={(event) => setProfileKeywords(event.target.value)}
                    className={field}
                    placeholder="Innovation, strategy"
                  />
                </label>
                <label className="space-y-1.5 text-sm font-medium">
                  Exclude job titles
                  <input
                    value={excludedTitles}
                    onChange={(event) => setExcludedTitles(event.target.value)}
                    className={field}
                    placeholder="Consultant, recruiter"
                  />
                </label>
                <label className="space-y-1.5 text-sm font-medium">
                  Company names
                  <input
                    value={companyName}
                    onChange={(event) => setCompanyName(event.target.value)}
                    className={field}
                  />
                </label>
                <label className="space-y-1.5 text-sm font-medium">
                  Free text in profiles
                  <input value={q} onChange={(event) => setQ(event.target.value)} className={field} />
                </label>
              </fieldset>
            </details>
            <div className="mt-6 flex flex-wrap items-center gap-3 border-t pt-5">
              <button className={secondary} disabled={Boolean(busy)} onClick={() => void search('count')}>
                {busy === 'count' ? 'Counting…' : 'Count matches'}
              </button>
              <button className={primary} disabled={Boolean(busy)} onClick={() => void search('search')}>
                <span className="inline-flex items-center gap-2">
                  <Search size={16} />
                  {busy === 'search' ? 'Searching…' : 'Find prospects'}
                </span>
              </button>
              <label className="flex items-center gap-2 text-sm text-gray-600">
                Per page
                <select
                  aria-label="Prospects per page"
                  value={limit}
                  disabled={Boolean(busy)}
                  onChange={(event) => {
                    setLimit(Number(event.target.value));
                    invalidate();
                  }}
                  className="rounded-lg border px-2 py-2"
                >
                  {[5, 10, 25, 50, 100].map((n) => (
                    <option key={n}>{n}</option>
                  ))}
                </select>
              </label>
              {total !== null && (
                <span className="text-sm font-medium text-gray-700">
                  {exact ? '' : 'At least '}
                  {total.toLocaleString()} matching people
                </span>
              )}
            </div>
            <p className="mt-3 text-xs leading-5 text-gray-500">
              Counting is free. Previewing people uses one LeadOcean record per result. Each new work-email lookup uses
              one further record, including a lookup with no address found. Saving to Leads does not send emails.
            </p>
          </section>
          {searched && (
            <section className="mt-5 overflow-hidden rounded-2xl border border-gray-200 bg-white">
              <div className="flex flex-wrap items-center justify-between gap-3 border-b p-5">
                <div className="flex items-center gap-3">
                  <Users size={18} />
                  <h2 className="font-semibold">{people.length} prospects on this page</h2>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  <span className="text-xs text-gray-500">{selected.size} selected</span>
                  <button
                    className={secondary}
                    disabled={Boolean(busy) || !toReveal.length}
                    onClick={() => void reveal()}
                  >
                    <span className="inline-flex items-center gap-2">
                      <Mail size={15} />
                      Retrieve work emails ({toReveal.length})
                    </span>
                  </button>
                  <button
                    className={primary}
                    disabled={Boolean(busy) || !toSave.length}
                    onClick={() => void openSave()}
                  >
                    {busy === 'import'
                      ? 'Saving…'
                      : busy === 'categories'
                        ? 'Loading categories…'
                        : `Save to Leads (${toSave.length})`}
                  </button>
                </div>
              </div>
              {!people.length ? (
                <p className="p-8 text-center text-sm text-gray-500">
                  No matching prospects. Broaden your criteria and try again.
                </p>
              ) : (
                <>
                  <div className="border-b bg-gray-50 px-5 py-3">
                    <label className="flex items-center gap-2 text-sm text-gray-600">
                      <input
                        type="checkbox"
                        disabled={Boolean(busy)}
                        checked={people.length > 0 && people.every((p) => selected.has(p.person_id))}
                        onChange={(event) =>
                          setSelected(new Set(event.target.checked ? people.map((p) => p.person_id) : []))
                        }
                      />
                      Select all prospects
                    </label>
                  </div>
                  <ul className="divide-y divide-gray-100">
                    {people.map((person) => (
                      <li key={person.person_id} className="flex items-start gap-3 p-5">
                        <input
                          aria-label={`Select ${person.name}`}
                          type="checkbox"
                          checked={selected.has(person.person_id)}
                          disabled={Boolean(busy)}
                          onChange={() => toggle(person.person_id)}
                          className="mt-1.5"
                        />
                        <div className="grid min-w-0 flex-1 gap-3 sm:grid-cols-[1fr_auto]">
                          <div>
                            <div className="flex flex-wrap items-center gap-2">
                              <h3 className="font-semibold text-gray-950">{person.name}</h3>
                              {person.linkedin_url && (
                                <a
                                  href={person.linkedin_url}
                                  target="_blank"
                                  rel="noopener noreferrer"
                                  aria-label={`${person.name} on LinkedIn`}
                                  className="text-gray-400 hover:text-blue-700"
                                >
                                  <ExternalLink size={14} />
                                </a>
                              )}
                            </div>
                            <p className="mt-1 text-sm text-gray-700">
                              {[person.title, person.company].filter(Boolean).join(' · ') || 'Role unavailable'}
                            </p>
                            {person.location && <p className="mt-1 text-xs text-gray-500">{person.location}</p>}
                          </div>
                          <div className="text-sm sm:text-right">
                            {person.contact_id ? (
                              <Link
                                to={`/crm/contacts/${person.contact_id}`}
                                className="inline-flex items-center gap-1 text-blue-700"
                              >
                                <Check size={14} />
                                In Leads
                              </Link>
                            ) : null}
                            {person.email ? (
                              <>
                                <p className="mt-1 break-all font-medium text-gray-800">{person.email}</p>
                                <p
                                  className={`mt-1 text-xs ${person.email_status === 'catch_all' ? 'text-amber-700' : 'text-gray-500'}`}
                                >
                                  {person.email_status === 'verified'
                                    ? 'Verified'
                                    : person.email_status === 'catch_all_valid'
                                      ? 'Confirmed catch-all mailbox'
                                      : 'Catch-all · mailbox not confirmed'}
                                  {person.verified_at ? ` · checked ${person.verified_at}` : ''}
                                </p>
                              </>
                            ) : (
                              <p className="mt-1 text-xs text-gray-500">
                                {person.revealed_at
                                  ? 'No qualifying current work email found'
                                  : person.has_email
                                    ? 'Work email available to retrieve'
                                    : 'No work email indicated'}
                              </p>
                            )}
                          </div>
                        </div>
                      </li>
                    ))}
                  </ul>
                </>
              )}
              <div className="flex flex-wrap items-center justify-between gap-3 border-t p-5">
                <p className="text-xs text-gray-500">
                  Select people to retrieve emails, then save them to Leads. No messages are sent.
                </p>
                {cursor && (
                  <button disabled={Boolean(busy)} onClick={() => void search('search', true)} className={secondary}>
                    Next {limit} prospects
                  </button>
                )}
                {depthCapped && (
                  <p className="text-xs text-amber-700">
                    LeadOcean’s search depth limit was reached. Narrow your criteria to continue.
                  </p>
                )}
              </div>
            </section>
          )}
        </>
      )}
      {saveOpen && (
        <SaveProspectsDialog
          tags={tags}
          count={toSave.length}
          busy={busy === 'import'}
          error={error}
          onSave={(name) => void save(name)}
          onClose={() => setSaveOpen(false)}
        />
      )}
      {notice && (
        <p role="status" className="mt-4 rounded-xl border border-blue-100 bg-blue-50 p-4 text-sm text-blue-800">
          {notice}
        </p>
      )}
      {error && available && (
        <p role="alert" className="mt-4 rounded-xl border border-red-100 bg-red-50 p-4 text-sm text-red-700">
          {error}
        </p>
      )}
    </div>
  );
}
export default function FindProspectsPage() {
  const { activeWorkspaceId } = useWorkspace();
  const { user } = useAuth();
  return activeWorkspaceId ? (
    <FindProspects key={`${user?.id}:${activeWorkspaceId}`} workspace={activeWorkspaceId} />
  ) : null;
}
