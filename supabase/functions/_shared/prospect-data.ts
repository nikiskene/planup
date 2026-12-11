export type Filters = {
  q?: string;
  title?: string[];
  excludeTitle?: string[];
  country?: string[];
  industry?: string[];
  companyKeywords?: string[];
  profileKeywords?: string[];
  companyName?: string[];
  minEmployees?: number;
  maxEmployees?: number;
  emailStatus?: string[];
};
export type Prospect = {
  person_id: string;
  name: string;
  first_name: string;
  last_name: string;
  title: string;
  company: string;
  company_url: string;
  location: string;
  linkedin_url: string;
  has_email: boolean;
  email_status: string;
  email?: string | null;
  revealed_at?: string | null;
  verified_at?: string | null;
  contact_id?: string | null;
};
export type Catalog = { countries: { value: string; label: string }[]; industries: string[]; seniority: string[] };
export class ProspectError extends Error {
  constructor(
    public code: string,
    public status = 400,
  ) {
    super(code);
  }
}
export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const record = (x: unknown): Record<string, unknown> =>
  x && typeof x === 'object' && !Array.isArray(x) ? (x as Record<string, unknown>) : {};
const text = (x: unknown, max = 250): string => (typeof x === 'string' ? x.trim().slice(0, max) : '');
export function safeUrl(value: unknown, linkedin = false): string {
  try {
    const u = new URL(String(value));
    if (u.protocol !== 'https:' || (linkedin && !/(^|\.)linkedin\.com$/.test(u.hostname))) return '';
    return u.toString();
  } catch {
    return '';
  }
}
export function normalizePerson(value: unknown): Prospect | null {
  const row = record(value),
    profile = record(row.profile_data),
    contact = record(row.contact_data),
    meta = record(row.meta),
    ids = record(meta.source_ids);
  const id = String(ids.person_id || '');
  if (!/^\d{1,30}$/.test(id)) return null;
  const experiences = Array.isArray(contact.contact_current_experiences) ? contact.contact_current_experiences : [];
  const job = record(experiences[0]);
  const full = text(profile.profile_full_name || profile.full_name || profile.name);
  const first = text(profile.profile_first_name || profile.first_name) || full.split(' ')[0] || '';
  const last = text(profile.profile_last_name || profile.last_name) || full.split(' ').slice(1).join(' ');
  const domain = text(job.company_domain);
  return {
    person_id: id,
    name: full || [first, last].filter(Boolean).join(' ') || 'Name unavailable',
    first_name: first,
    last_name: last,
    title: text(job.job_title || profile.profile_headline),
    company: text(job.company_name),
    company_url: safeUrl(domain ? (domain.startsWith('https://') ? domain : `https://${domain}`) : ''),
    location: text(profile.profile_location || profile.location || profile.profile_country),
    linkedin_url: safeUrl(profile.profile_url || profile.linkedin_url, true),
    has_email: contact.has_email === true,
    email_status: text(contact.email_status, 60),
  };
}
export function validateFilters(value: unknown, catalog: Catalog): Filters {
  const input = record(value),
    out: Record<string, unknown> = {};
  const arrays = [
    'title',
    'excludeTitle',
    'country',
    'industry',
    'companyKeywords',
    'profileKeywords',
    'companyName',
    'emailStatus',
  ];
  for (const field of Object.keys(input))
    if (![...arrays, 'q', 'minEmployees', 'maxEmployees'].includes(field)) throw new ProspectError('invalid_filters');
  if (input.q !== undefined) {
    if (typeof input.q !== 'string' || input.q.length > 500) throw new ProspectError('invalid_filters');
    if (input.q.trim()) out.q = input.q.trim();
  }
  for (const field of arrays) {
    const values = input[field];
    if (values === undefined) continue;
    if (
      !Array.isArray(values) ||
      values.length > 20 ||
      values.some((v) => typeof v !== 'string' || !v.trim() || v.length > 150)
    )
      throw new ProspectError('invalid_filters');
    if (values.length) out[field] = [...new Set(values.map((v) => v.trim()))];
  }
  for (const field of ['minEmployees', 'maxEmployees'])
    if (input[field] !== undefined) {
      if (!Number.isInteger(input[field]) || Number(input[field]) < 1 || Number(input[field]) > 10000000)
        throw new ProspectError('invalid_filters');
      out[field] = input[field];
    }
  if (Number(out.minEmployees || 0) > Number(out.maxEmployees || 10000000))
    throw new ProspectError('invalid_employee_range');
  if ((out.country as string[] | undefined)?.some((c) => !catalog.countries.some((v) => v.value === c)))
    throw new ProspectError('invalid_country');
  if ((out.industry as string[] | undefined)?.some((v) => !catalog.industries.includes(v)))
    throw new ProspectError('invalid_industry');
  if ((out.emailStatus as string[] | undefined)?.some((v) => !['verified', 'catch_all_valid', 'catch_all'].includes(v)))
    throw new ProspectError('invalid_email_status');
  if (!Object.entries(out).some(([k, v]) => k !== 'emailStatus' && (Array.isArray(v) ? v.length : Boolean(v))))
    throw new ProspectError('add_search_criteria');
  return out as Filters;
}
