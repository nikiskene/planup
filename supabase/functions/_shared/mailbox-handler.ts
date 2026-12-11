import { cleanSignature } from './signature-html.ts';
import { MailboxError, type MailboxStore } from './mailbox-service.ts';
export type MailboxHandlerConfig = {
  base: string;
  anon: string;
  appUrl: string;
  enabled: boolean;
  clientId: string;
  clientSecret: string;
  keyValue: string;
};
export function createMailboxHandler(
  config: MailboxHandlerConfig,
  db: MailboxStore,
  makeService: () => Promise<(user: string, body: Record<string, unknown>) => Promise<unknown>>,
  request: typeof fetch = fetch,
) {
  const { base, anon, appUrl, enabled, clientId, clientSecret, keyValue } = config;
  const origins = new Set([new URL(appUrl).origin]);
  return async (req: Request) => {
    const origin = req.headers.get('Origin');
    const headers = {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      Vary: 'Origin',
      ...(origin && origins.has(origin)
        ? {
            'Access-Control-Allow-Origin': origin,
            'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
            'Access-Control-Allow-Methods': 'POST, OPTIONS',
          }
        : {}),
    };
    const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
    if (origin && !origins.has(origin)) return reply({ error: 'origin_not_allowed' }, 403);
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (req.method !== 'POST') return reply({ error: 'method_not_allowed' }, 405);
    try {
      const authorization = req.headers.get('Authorization') || '';
      if (!authorization.startsWith('Bearer ')) return reply({ error: 'unauthorized' }, 401);
      const result = await request(`${base}/auth/v1/user`, {
        headers: { apikey: anon, Authorization: authorization },
        signal: AbortSignal.timeout(15000),
      });
      if (!result.ok) return reply({ error: 'unauthorized' }, 401);
      const user = (await result.json()) as { id?: string; email_confirmed_at?: string };
      if (!user.id || !user.email_confirmed_at) return reply({ error: 'confirm_email' }, 403);
      if (Number(req.headers.get('Content-Length') || 0) > 16000) return reply({ error: 'invalid_request' }, 400);
      const raw = await req.text();
      if (raw.length > 16000) return reply({ error: 'invalid_request' }, 400);
      let body: Record<string, unknown>;
      try {
        body = JSON.parse(raw);
      } catch {
        return reply({ error: 'invalid_request' }, 400);
      }
      if (!body || typeof body !== 'object' || Array.isArray(body)) return reply({ error: 'invalid_request' }, 400);
      // Users can still view/remove their connection if new connections are disabled.
      const managing = ['list', 'disconnect', 'signature'].includes(String(body.action));
      if (!managing && (!enabled || !clientId || !clientSecret || !keyValue))
        return reply({ error: 'setup_required' }, 503);
      if (body.action === 'list') {
        const mailboxes = await db(
          `wrxs_mailboxes?user_id=eq.${user.id}&select=id,provider,email,display_name,status,connected_at,last_test_at,signature_html&order=connected_at.desc`,
        );
        return reply({ mailboxes, available: enabled && Boolean(clientId && clientSecret && keyValue) });
      }
      if (body.action === 'signature') {
        if (
          typeof body.id !== 'string' ||
          !/^[0-9a-f-]{36}$/i.test(body.id) ||
          typeof body.html !== 'string' ||
          body.html.length > 12000
        )
          return reply({ error: 'invalid_signature' }, 400);
        const signature_html = cleanSignature(body.html);
        const saved = await db<{ id: string }[]>(`wrxs_mailboxes?id=eq.${body.id}&user_id=eq.${user.id}`, {
          method: 'PATCH',
          body: JSON.stringify({ signature_html }),
          headers: { Prefer: 'return=representation' },
        });
        if (!saved[0]) return reply({ error: 'invalid_mailbox' }, 404);
        return reply({ signature_html });
      }
      // Disconnect does not require the encryption key (including during key recovery).
      if (body.action === 'disconnect') {
        if (typeof body.id !== 'string' || !/^[0-9a-f-]{36}$/i.test(body.id))
          return reply({ error: 'invalid_mailbox' }, 400);
        await db(`wrxs_mailboxes?id=eq.${body.id}&user_id=eq.${user.id}`, { method: 'DELETE' });
        return reply({ disconnected: true });
      }
      const handle = await makeService();
      return reply(await handle(user.id, body));
    } catch (error) {
      // Never emit provider errors, auth codes, credentials or token cache contents.
      if (error instanceof MailboxError) return reply({ error: error.code }, error.status);
      return reply({ error: 'connection_failed' }, 503);
    }
  };
}
