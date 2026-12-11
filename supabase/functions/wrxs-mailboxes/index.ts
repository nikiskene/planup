import { microsoftClient } from '../_shared/microsoft-client.ts';
import { createMailboxHandler } from '../_shared/mailbox-handler.ts';
import { encryptionKey } from '../_shared/mailbox-crypto.ts';
import { mailboxService, type MailboxStore } from '../_shared/mailbox-service.ts';
const base = (Deno.env.get('SUPABASE_URL') || '').replace(/\/$/, '');
const anon = Deno.env.get('SUPABASE_ANON_KEY') || '';
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
const appUrl = (Deno.env.get('WRXS_APP_URL') || 'https://wrxs.cc').replace(/\/$/, '');
const clientId = Deno.env.get('WRXS_MICROSOFT_CLIENT_ID') || '';
const clientSecret = Deno.env.get('WRXS_MICROSOFT_CLIENT_SECRET') || '';
const keyValue = Deno.env.get('WRXS_MAILBOX_ENCRYPTION_KEY') || '';
const enabled = Deno.env.get('WRXS_MAILBOXES_ENABLED') === 'true';
const redirectUri = `${appUrl}/mailboxes/microsoft/callback`;
// Deliberately separate from the existing application-permission capture integration.

const db: MailboxStore = async <T>(path: string, init: RequestInit = {}): Promise<T> => {
  const response = await fetch(`${base}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error('mailbox_database_unavailable');
  const text = await response.text();
  return (text ? JSON.parse(text) : null) as T;
};
Deno.serve(
  createMailboxHandler({ base, anon, appUrl, enabled, clientId, clientSecret, keyValue }, db, async () =>
    mailboxService(db, microsoftClient({ clientId, clientSecret, redirectUri }), await encryptionKey(keyValue)),
  ),
);
