import { createProspectHandler, type ProspectDb } from '../_shared/prospect-service.ts';
const base = (Deno.env.get('SUPABASE_URL') || '').replace(/\/$/, '');
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
const db: ProspectDb = async <T>(path: string, init: RequestInit = {}): Promise<T> => {
  const result = await fetch(`${base}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
    signal: AbortSignal.timeout(15000),
  });
  if (!result.ok) throw new Error('prospect_database_unavailable');
  const text = await result.text();
  return (text ? JSON.parse(text) : null) as T;
};
Deno.serve(
  createProspectHandler(
    {
      base,
      anon: Deno.env.get('SUPABASE_ANON_KEY') || '',
      appUrl: Deno.env.get('WRXS_APP_URL') || 'https://wrxs.cc',
      apiKey: Deno.env.get('LEADOCEAN_API_KEY') || '',
      allowedWorkspaces: (Deno.env.get('WRXS_LEADOCEAN_WORKSPACES') || '')
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean),
    },
    db,
  ),
);
