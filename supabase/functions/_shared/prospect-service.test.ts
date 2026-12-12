import { describe, it, expect, vi } from 'vitest';
import { createProspectHandler, type ProspectDb, type ProspectConfig } from './prospect-service';
import { normalizePerson, validateFilters, type Catalog } from './prospect-data';
const user = '11111111-1111-4111-8111-111111111111',
  workspace = '22222222-2222-4222-8222-222222222222';
const config: ProspectConfig = {
  base: 'https://db.example',
  anon: 'anon',
  appUrl: 'https://wrxs.cc',
  apiKey: 'private-provider-key',
  allowedWorkspaces: [workspace],
};
const catalog: Catalog = {
  countries: [
    { value: 'AT', label: 'Austria' },
    { value: 'DE', label: 'Germany' },
  ],
  industries: ['Manufacturing'],
  seniority: [],
};
const rawPerson = {
  profile_data: {
    profile_full_name: 'Alex Example',
    profile_url: 'https://www.linkedin.com/in/example',
    profile_location: 'Vienna',
  },
  contact_data: {
    has_email: true,
    email_status: 'verified',
    contact_current_experiences: [{ company_name: 'Example', company_domain: 'example.com', job_title: 'Founder' }],
  },
  meta: { source_ids: { person_id: '123' } },
};
const profile = normalizePerson(rawPerson)!;
function fixture(patch: Partial<ProspectConfig> = {}) {
  const calls: { path: string; init?: RequestInit }[] = [];
  let cached = {
    person_id: '123',
    profile,
    email: null as string | null,
    email_status: null as string | null,
    revealed_at: null as string | null,
    verified_at: null,
    contact_id: null,
  };
  const db: ProspectDb = vi.fn(async <T>(path: string, init?: RequestInit): Promise<T> => {
    calls.push({ path, init });
    if (path.startsWith('workspace_members'))
      return [{ role: 'owner', only_shopping: false, shopping_only: false }] as T;
    if (path === 'rpc/wrxs_prospect_allow_request') return true as T;
    if (path === 'rpc/wrxs_claim_prospect') return [cached] as T;
    if (path.startsWith('wrxs_prospects?') && init?.method === 'PATCH') {
      cached = { ...cached, ...JSON.parse(String(init.body)) };
      return [cached] as T;
    }
    if (path.startsWith('wrxs_prospects?') && !init?.method) return [cached] as T;
    if (path === 'rpc/wrxs_import_prospects_tagged')
      return { created: 1, existing: 0, saved: [{ person_id: '123', contact_id: 'contact' }] } as T;
    return [] as T;
  });
  const fetcher = vi.fn(async (url: RequestInfo | URL) => {
    const path = String(url);
    if (path.endsWith('/auth/v1/user')) return Response.json({ id: user, email_confirmed_at: 'date' });
    if (path.includes('/enums/country'))
      return Response.json({ success: true, data: { values: ['AT', 'DE'], labels: { AT: 'Austria', DE: 'Germany' } } });
    if (path.includes('/openapi.json'))
      return Response.json({ components: { schemas: { industry: { enum: ['Manufacturing'] } } } });
    if (path.includes('/people/search'))
      return Response.json({ success: true, data: [rawPerson], meta: { total: 42, nextCursor: 'cursor' } });
    if (path.includes('/people/email/work'))
      return Response.json({ success: true, data: { email: 'alex@example.com', status: 'verified' } });
    throw new Error('Unexpected request');
  });
  const handle = createProspectHandler({ ...config, ...patch }, db, fetcher);
  return { handle, db, fetcher, calls, cached: () => cached };
}
const post = (body: unknown, origin = 'https://wrxs.cc') =>
  new Request('https://db.example/functions/v1/wrxs-prospects', {
    method: 'POST',
    headers: { Origin: origin, Authorization: 'Bearer session' },
    body: JSON.stringify({ workspace_id: workspace, ...(body as object) }),
  });
describe('LeadOcean input and data boundaries', () => {
  it('normalizes thin search records and never trusts external links or contact data', () => {
    expect(profile).toMatchObject({
      person_id: '123',
      name: 'Alex Example',
      title: 'Founder',
      company: 'Example',
      company_url: 'https://example.com/',
    });
    expect(normalizePerson({ meta: { source_ids: { person_id: '12&escape' } } })).toBeNull();
    expect(
      normalizePerson({ ...rawPerson, profile_data: { profile_full_name: 'Alex', profile_url: 'javascript:alert(1)' } })
        ?.linkedin_url,
    ).toBe('');
    expect(
      normalizePerson({ ...rawPerson, profile_data: { profile_url: 'https://linkedin.com.attacker.invalid/a' } })
        ?.linkedin_url,
    ).toBe('');
  });
  it('rejects empty audiences, unknown fields/enums and reversed employee limits', () => {
    for (const input of [
      {},
      { emailStatus: ['verified'] },
      { country: ['XX'] },
      { industry: ['invented'] },
      { country: ['AT'], limit: 1000 },
      { title: ['Founder'], minEmployees: 500, maxEmployees: 50 },
      { title: ['Founder'], emailStatus: ['invalid'] },
    ])
      expect(() => validateFilters(input, catalog)).toThrow();
    expect(validateFilters({ country: ['AT', 'AT'], minEmployees: 50, maxEmployees: 500 }, catalog)).toEqual({
      country: ['AT'],
      minEmployees: 50,
      maxEmployees: 500,
    });
  });
});
describe('LeadOcean server authorization and retrieval', () => {
  it('rejects foreign origins before authentication or paid provider requests', async () => {
    const f = fixture();
    expect((await f.handle(post({ action: 'search' }, 'https://evil.invalid'))).status).toBe(403);
    expect(f.fetcher).not.toHaveBeenCalled();
  });
  it('requires confirmed identity and workspace write access before spending', async () => {
    const f = fixture();
    f.fetcher.mockResolvedValueOnce(Response.json({ id: user }));
    expect((await f.handle(post({ action: 'search' }))).status).toBe(403);
    vi.mocked(f.db).mockResolvedValueOnce([{ role: 'viewer' }]);
    expect((await f.handle(post({ action: 'search' }))).status).toBe(403);
    expect(f.fetcher.mock.calls.every(([url]) => String(url).endsWith('/auth/v1/user'))).toBe(true);
  });
  it('does not expose the shared key or spend it in another workspace', async () => {
    const f = fixture({ allowedWorkspaces: [] });
    const response = await f.handle(post({ action: 'config' }));
    expect(await response.json()).toEqual({ available: false });
    expect((await f.handle(post({ action: 'search', filters: { country: ['AT'] } }))).status).toBe(403);
    expect(f.fetcher.mock.calls.every(([url]) => String(url).endsWith('/auth/v1/user'))).toBe(true);
  });
  it('counts with limit 1, omits rows and never caches count-only results', async () => {
    const f = fixture();
    const response = await f.handle(post({ action: 'count', filters: { country: ['AT'] } }));
    const body = await response.json();
    expect(body.total).toBe(42);
    expect(body.people).toEqual([]);
    const call = f.fetcher.mock.calls.find(([url]) => String(url).includes('/people/search'))!;
    const url = new URL(String(call[0]));
    expect(url.searchParams.get('limit')).toBe('1');
    expect(url.searchParams.get('emailType')).toBe('work');
    expect(f.calls.some((c) => c.path === 'rpc/wrxs_cache_prospects')).toBe(false);
    expect(JSON.stringify(body)).not.toContain('private-provider-key');
  });
  it('limits preview size, keeps cursor, and caches only normalized provider identities', async () => {
    const f = fixture();
    const response = await f.handle(
      post({ action: 'search', filters: { country: ['AT'] }, limit: 1000, cursor: 'opaque' }),
    );
    const body = await response.json();
    expect(body.people[0].name).toBe('Alex Example');
    const url = new URL(String(f.fetcher.mock.calls.find(([url]) => String(url).includes('/people/search'))![0]));
    expect(url.searchParams.get('limit')).toBe('25');
    expect(url.searchParams.get('cursor')).toBe('opaque');
    const cache = f.calls.find((c) => c.path === 'rpc/wrxs_cache_prospects')!;
    expect(JSON.parse(String(cache.init?.body))).toMatchObject({ p_workspace: workspace, p_people: [{ person_id: '123' }] });
  });
  it.each([50, 100])('accepts a %i-result page and preserves cursor paging', async (limit) => {
    const f = fixture();
    const response = await f.handle(post({ action: 'search', filters: { country: ['AT'] }, limit, cursor: 'next-page' }));
    expect(response.status).toBe(200);
    const url = new URL(String(f.fetcher.mock.calls.find(([url]) => String(url).includes('/people/search'))![0]));
    expect(url.searchParams.get('limit')).toBe(String(limit));
    expect(url.searchParams.get('cursor')).toBe('next-page');
  });
  it('accepts 100 selected prospects but rejects a larger import', async () => {
    const f = fixture();
    const person_ids = Array.from({ length: 100 }, (_, i) => String(i + 1));
    expect((await f.handle(post({ action: 'import', person_ids }))).status).toBe(200);
    const call = f.calls.find((c) => c.path === 'rpc/wrxs_import_prospects_tagged')!;
    expect(JSON.parse(String(call.init?.body)).p_people).toHaveLength(100);
    expect((await f.handle(post({ action: 'import', person_ids: [...person_ids, '101'] }))).status).toBe(400);
  });
  it('refuses partial searches when LeadOcean drops a requested filter', async () => {
    const f = fixture();
    const original = f.fetcher.getMockImplementation()!;
    f.fetcher.mockImplementation(async (url) =>
      String(url).includes('/people/search')
        ? Response.json({ success: true, data: [rawPerson], meta: { unsupportedFilters: ['companyKeywords'] } })
        : original(url),
    );
    expect((await f.handle(post({ action: 'search', filters: { country: ['AT'] } }))).status).toBe(422);
    expect(f.calls.some((c) => c.path === 'rpc/wrxs_cache_prospects')).toBe(false);
  });
  it('retrieves only server-cached IDs, uses a lease, and caches null results without repeated charges', async () => {
    const f = fixture();
    const original = f.fetcher.getMockImplementation()!;
    f.fetcher.mockImplementation(async (url) =>
      String(url).includes('/people/email/work') ? Response.json({ success: true, data: null }) : original(url),
    );
    let response = await f.handle(post({ action: 'reveal', person_id: '123' }));
    expect((await response.json()).person.email).toBeNull();
    expect(f.cached().revealed_at).toBeTruthy();
    response = await f.handle(post({ action: 'reveal', person_id: '123' }));
    expect(response.status).toBe(200);
    expect(f.fetcher.mock.calls.filter(([url]) => String(url).includes('/people/email/work'))).toHaveLength(1);
    expect(f.calls.some((c) => c.path.includes('lease_id=eq.'))).toBe(true);
  });
  it('rejects former-employer or invalid email results instead of importing them', async () => {
    const f = fixture();
    const original = f.fetcher.getMockImplementation()!;
    f.fetcher.mockImplementation(async (url) =>
      String(url).includes('/people/email/work')
        ? Response.json({ success: true, data: { email: 'old@example.com', status: 'verified_previous_company' } })
        : original(url),
    );
    expect((await f.handle(post({ action: 'reveal', person_id: '123' }))).status).toBe(503);
    expect(f.cached().revealed_at).toBeNull();
  });
  it('derives import user/workspace from verified context, with bounded IDs and no browser-supplied contact details', async () => {
    const f = fixture();
    const response = await f.handle(
      post({ action: 'import', person_ids: ['123'], user_id: 'attacker', email: 'fake@invalid.com' }),
    );
    expect(response.status).toBe(200);
    expect(JSON.parse(String(f.calls.find((c) => c.path === 'rpc/wrxs_import_prospects_tagged')?.init?.body))).toEqual({
      p_workspace: workspace,
      p_user: user,
      p_people: ['123'], p_tag_name: null,
    });
    expect((await f.handle(post({ action: 'import', person_ids: Array(101).fill('123') }))).status).toBe(400);
  });
});
