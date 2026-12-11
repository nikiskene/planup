import type { CampaignDb } from './campaign-worker.ts';
export const base = (Deno.env.get('SUPABASE_URL') || '').replace(/\/$/, '');
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
export const db: CampaignDb = async <T>(path: string, init: RequestInit = {}): Promise<T> => {
  const r = await fetch(`${base}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
    signal: AbortSignal.timeout(15000),
  });
  if (!r.ok) throw new Error('campaign_database_unavailable');
  const text = await r.text();
  return (text ? JSON.parse(text) : null) as T;
};
