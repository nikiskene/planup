import { prospectJobs } from './prospect-jobs.ts';
import { normalizePerson, ProspectError, UUID, validateFilters, type Catalog, type Prospect } from './prospect-data.ts';
export type ProspectDb = <T>(path: string, init?: RequestInit) => Promise<T>;
export type ProspectConfig = {
  base: string;
  anon: string;
  appUrl: string;
  apiKey: string;
  allowedWorkspaces: string[];
};
type Cached = {
  person_id: string;
  profile: Prospect;
  email: string | null;
  email_status: string | null;
  revealed_at: string | null;
  verified_at: string | null;
  contact_id: string | null;
};
const json = (body: unknown, method = 'POST'): RequestInit => ({ method, body: JSON.stringify(body) });
const fields = 'person_id,profile,email,email_status,revealed_at,verified_at,contact_id';
const visible = (row: Cached): Prospect => ({
  ...row.profile,
  email: row.email,
  email_status: row.email_status || row.profile.email_status,
  revealed_at: row.revealed_at,
  verified_at: row.verified_at,
  contact_id: row.contact_id,
});
export function createProspectHandler(config: ProspectConfig, db: ProspectDb, request: typeof fetch = fetch) {
  let catalogPromise: Promise<Catalog> | undefined;
  let catalogAt = 0;
  async function provider(path: string, init: RequestInit = {}, paid = true): Promise<Record<string, unknown>> {
    const result = await request(`https://api.leadocean.io${path}`, {
      ...init,
      headers: { ...(paid ? { 'x-api-key': config.apiKey } : {}), 'Content-Type': 'application/json' },
      signal: AbortSignal.timeout(20000),
    });
    if (!result.ok)
      throw new ProspectError(
        result.status === 401
          ? 'provider_key_invalid'
          : result.status === 403
            ? 'provider_scope_missing'
            : result.status === 402
              ? 'provider_quota_exhausted'
              : result.status === 429
                ? 'provider_rate_limited'
                : result.status === 410
                  ? 'search_expired'
                  : result.status === 400
                    ? 'provider_filter_error'
                    : 'provider_unavailable',
        result.status === 429 ? 429 : 503,
      );
    const body = await result.json();
    if (body.success !== true) throw new ProspectError('provider_unavailable', 503);
    return body;
  }
  async function catalog(): Promise<Catalog> {
    if (!catalogPromise || Date.now() - catalogAt > 3600000) {
      catalogAt = Date.now();
      catalogPromise = Promise.all([
        provider('/v1/enums/country?limit=500', {}, false),
        request('https://api.leadocean.io/openapi.json', { signal: AbortSignal.timeout(20000) }).then(
          async (response) => {
            if (!response.ok) throw new ProspectError('provider_unavailable', 503);
            return response.json();
          },
        ),
      ])
        .then(([c, i]) => {
          const country = c.data as { values: string[]; labels: Record<string, string> };
          const industry = { values: i.components?.schemas?.industry?.enum as string[] };
          if (!Array.isArray(country?.values) || !Array.isArray(industry?.values))
            throw new ProspectError('provider_unavailable', 503);
          return {
            countries: country.values.map((value) => ({ value, label: country.labels?.[value] || value })),
            industries: industry.values,
            seniority: [],
          };
        })
        .catch((error) => {
          catalogPromise = undefined;
          throw error;
        });
    }
    return catalogPromise;
  }
  return async (req: Request) => {
    const origin = req.headers.get('Origin');
    const allowed = new URL(config.appUrl).origin;
    const headers = {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      Vary: 'Origin',
      ...(origin === allowed
        ? {
            'Access-Control-Allow-Origin': origin,
            'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
            'Access-Control-Allow-Methods': 'POST, OPTIONS',
          }
        : {}),
    };
    const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
    if (origin && origin !== allowed) return reply({ error: 'origin_not_allowed' }, 403);
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (req.method !== 'POST') return reply({ error: 'method_not_allowed' }, 405);
    try {
      const auth = req.headers.get('Authorization') || '';
      if (!auth.startsWith('Bearer ')) return reply({ error: 'unauthorized' }, 401);
      const identity = await request(`${config.base}/auth/v1/user`, {
        headers: { apikey: config.anon, Authorization: auth },
        signal: AbortSignal.timeout(15000),
      });
      if (!identity.ok) return reply({ error: 'unauthorized' }, 401);
      const user = (await identity.json()) as { id?: string; email_confirmed_at?: string };
      if (!user.id || !user.email_confirmed_at) return reply({ error: 'confirm_email' }, 403);
      const raw = await req.text();
      if (raw.length > 16000) return reply({ error: 'invalid_request' }, 400);
      let body: Record<string, unknown>;
      try {
        body = JSON.parse(raw);
      } catch {
        return reply({ error: 'invalid_request' }, 400);
      }
      if (
        !body ||
        typeof body !== 'object' ||
        Array.isArray(body) ||
        typeof body.workspace_id !== 'string' ||
        !UUID.test(body.workspace_id)
      )
        return reply({ error: 'invalid_workspace' }, 400);
      const workspace = body.workspace_id;
      const scope = `workspace_id=eq.${workspace}`;
      const members = await db<{ role: string; only_shopping: boolean; shopping_only: boolean }[]>(
        `workspace_members?${scope}&user_id=eq.${user.id}&select=role,only_shopping,shopping_only`,
      );
      const m = members[0];
      if (!m || !['owner', 'admin', 'contributor'].includes(m.role) || m.only_shopping || m.shopping_only)
        return reply({ error: 'workspace_access_required' }, 403);
      const available = Boolean(config.apiKey) && config.allowedWorkspaces.includes(workspace);
      if (body.action === 'config') return reply({ available, ...(available ? { catalog: await catalog(), tags: await db(`crm_tags?workspace_id=eq.${workspace}&select=id,name&order=name`) } : {}) });
      if (!available) return reply({ error: 'workspace_not_enabled' }, 403);
      if (['saved_list','saved_save','saved_delete','job_create','job_control','job_activity'].includes(String(body.action))) return reply(await prospectJobs(body,workspace,user.id,db,catalog));
      if (!['count', 'search', 'reveal', 'import'].includes(String(body.action)))
        return reply({ error: 'invalid_action' }, 400);
      if (body.action === 'count' || body.action === 'search') {
        const filters = validateFilters(body.filters, await catalog());
        const countOnly = body.action === 'count';
        const limit = countOnly ? 1 : [5, 10, 25, 50, 100].includes(Number(body.limit)) ? Number(body.limit) : 25;
        if (body.cursor !== undefined && (typeof body.cursor !== 'string' || body.cursor.length > 8000))
          throw new ProspectError('invalid_cursor');
        if (!(await db<boolean>('rpc/wrxs_prospect_allow_request', json({ p_workspace: workspace }))))
          throw new ProspectError('workspace_rate_limited', 429);
        const params = new URLSearchParams({ count: 'true', limit: String(limit), emailType: 'work', slim: 'true' });
        for (const [key, value] of Object.entries(filters))
          params.set(key, Array.isArray(value) ? value.join(',') : String(value));
        if (body.cursor && !countOnly) params.set('cursor', String(body.cursor));
        const result = await provider(`/v1/people/search?${params}`);
        const meta = (result.meta || {}) as Record<string, unknown>;
        if ((Array.isArray(meta.unsupportedFilters) && meta.unsupportedFilters.length) || meta.totalWithheld)
          throw new ProspectError('unsupported_filters', 422);
        if (!Array.isArray(result.data)) throw new ProspectError('provider_unavailable', 503);
        const people = countOnly ? [] : result.data.map(normalizePerson).filter((p): p is Prospect => Boolean(p));
        if (people.length)
          await db('rpc/wrxs_cache_prospects', json({ p_workspace: workspace, p_people: people }));
        const ids = people.map((p) => p.person_id);
        const cached = ids.length
          ? await db<Cached[]>(`wrxs_prospects?${scope}&person_id=in.(${ids.join(',')})&select=${fields}`)
          : [];
        const cache = new Map(cached.map((p) => [p.person_id, p]));
        return reply({
          people: people.map((p) => (cache.has(p.person_id) ? visible(cache.get(p.person_id)!) : p)),
          total: typeof meta.total === 'number' ? meta.total : null,
          total_is_exact: meta.totalIsExact !== false && !meta.totalCapped,
          next_cursor: typeof meta.nextCursor === 'string' ? meta.nextCursor : null,
          depth_capped: meta.depthCapped === true,
          notice: meta.notice ? 'LeadOcean is pacing this account. Further requests may be limited.' : null,
        });
      }
      if (body.action === 'reveal') {
        const id = typeof body.person_id === 'string' ? body.person_id : '';
        if (!/^\d{1,30}$/.test(id)) throw new ProspectError('invalid_person');
        const rows = await db<Cached[]>(`wrxs_prospects?${scope}&person_id=eq.${id}&select=${fields}`);
        const row = rows[0];
        if (!row) throw new ProspectError('prospect_not_found', 404);
        if (row.revealed_at) return reply({ person: visible(row) });
        if (!(await db<boolean>('rpc/wrxs_prospect_allow_request', json({ p_workspace: workspace }))))
          throw new ProspectError('workspace_rate_limited', 429);
        const lease = crypto.randomUUID();
        const claimed = await db<Cached[]>(
          'rpc/wrxs_claim_prospect',
          json({ p_workspace: workspace, p_person: id, p_lease: lease }),
        );
        if (!claimed[0]) throw new ProspectError('prospect_busy', 409);
        const owned = `wrxs_prospects?${scope}&person_id=eq.${id}&lease_id=eq.${lease}`;
        try {
          const result = await provider(`/v2/people/email/work?contact_id=${id}`);
          const data = result.data as { email?: string; status?: string; verified_batch_date?: string } | null;
          const email = data?.email?.trim().toLowerCase() || null;
          if (
            email &&
            (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
              !['verified', 'catch_all_valid', 'catch_all'].includes(data?.status || ''))
          )
            throw new ProspectError('provider_email_invalid', 503);
          const saved = await db<Cached[]>(owned, {
            ...json(
              {
                email,
                email_status: email ? data?.status : null,
                verified_at: data?.verified_batch_date || null,
                revealed_at: new Date().toISOString(),
                lease_id: null,
                lease_until: null,
              },
              'PATCH',
            ),
            headers: { Prefer: 'return=representation' },
          });
          if (!saved[0]) throw new ProspectError('prospect_busy', 409);
          return reply({ person: visible(saved[0]) });
        } finally {
          await db(owned, json({ lease_id: null, lease_until: null }, 'PATCH'));
        }
      }
      const ids = body.person_ids;
      if (
        !Array.isArray(ids) ||
        ids.length < 1 ||
        ids.length > 100 ||
        ids.some((id) => typeof id !== 'string' || !/^\d{1,30}$/.test(id))
      )
        throw new ProspectError('invalid_selection');
      return reply(
        await db(
          'rpc/wrxs_import_prospects_tagged',
          json({ p_workspace: workspace, p_user: user.id, p_people: [...new Set(ids)], p_tag_name: typeof body.tag_name === 'string' ? body.tag_name.trim().slice(0,80) : null }),
        ),
      );
    } catch (error) {
      if (error instanceof ProspectError) return reply({ error: error.code }, error.status);
      return reply({ error: 'request_failed' }, 503);
    }
  };
}
