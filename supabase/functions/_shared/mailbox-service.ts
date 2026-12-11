import { cleanSignature } from './signature-html.ts';
import { digest, randomSecret, seal, unseal } from './mailbox-crypto.ts';
export const MAILBOX_SCOPES = [
  'https://graph.microsoft.com/User.Read',
  'https://graph.microsoft.com/Mail.Send',
  'https://graph.microsoft.com/Mail.Read',
];
export type Mailbox = {
  id: string;
  user_id: string;
  account_id: string;
  email: string;
  encrypted_cache: string;
  status: string;
  signature_html?: string;
};
export type MailboxStore = <T>(path: string, init?: RequestInit) => Promise<T>;
export type MicrosoftClient = {
  authorize: (state: string, challenge: string) => Promise<string>;
  redeem: (
    code: string,
    verifier: string,
  ) => Promise<{ accountId: string; accessToken: string; scopes: string[]; cache: string }>;
  refresh: (cache: string, accountId: string) => Promise<{ accessToken: string; cache: string }>;
};
export class MailboxError extends Error {
  constructor(
    public readonly code: string,
    public readonly status = 400,
  ) {
    super(code);
  }
}
const json = (body: unknown, method = 'POST'): RequestInit => ({ method, body: JSON.stringify(body) });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PUBLIC_FIELDS = 'id,provider,email,display_name,status,connected_at,last_test_at';
export function mailboxService(
  db: MailboxStore,
  microsoft: MicrosoftClient,
  key: CryptoKey,
  request: typeof fetch = fetch,
) {
  async function graph(token: string, path: string, init?: RequestInit) {
    const result = await request(`https://graph.microsoft.com/v1.0/me${path}`, {
      ...init,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      signal: AbortSignal.timeout(15000),
    });
    if (!result.ok)
      throw new MailboxError(
        result.status === 401
          ? 'reconnect_required'
          : result.status === 429
            ? 'microsoft_busy'
            : 'microsoft_unavailable',
        503,
      );
    return result;
  }
  return async (user: string, body: Record<string, unknown>) => {
    const userQuery = `user_id=eq.${encodeURIComponent(user)}`;
    switch (body.action) {
      case 'list':
        return { mailboxes: await db(`wrxs_mailboxes?${userQuery}&select=${PUBLIC_FIELDS}&order=connected_at.desc`) };
      case 'connect': {
        await db('wrxs_mailbox_oauth_states?expires_at=lt.' + encodeURIComponent(new Date().toISOString()), {
          method: 'DELETE',
        });
        await db(`wrxs_mailbox_oauth_states?${userQuery}`, { method: 'DELETE' });
        const state = randomSecret(),
          verifier = randomSecret();
        const url = await microsoft.authorize(state, await digest(verifier));
        await db(
          'wrxs_mailbox_oauth_states',
          json({
            state_hash: await digest(state),
            user_id: user,
            encrypted_verifier: await seal(verifier, key, `oauth:${user}`),
          }),
        );
        return { url, state };
      }
      case 'complete': {
        if (
          typeof body.state !== 'string' ||
          body.state.length !== 43 ||
          typeof body.code !== 'string' ||
          !body.code ||
          body.code.length > 10000
        )
          throw new MailboxError('invalid_callback');
        const states = await db<{ encrypted_verifier: string }[]>(
          'rpc/wrxs_consume_mailbox_state',
          json({ p_hash: await digest(body.state), p_user: user }),
        );
        if (!states[0]) throw new MailboxError('expired_connection');
        const verifier = await unseal(states[0].encrypted_verifier, key, `oauth:${user}`);
        const token = await microsoft.redeem(body.code, verifier);
        if (
          !token.accountId ||
          !MAILBOX_SCOPES.every((scope) =>
            token.scopes.some(
              (granted) =>
                granted.toLowerCase() === scope.toLowerCase() ||
                granted.toLowerCase() === scope.split('/').pop()!.toLowerCase(),
            ),
          )
        )
          throw new MailboxError('missing_permissions');
        const profile = (await (
          await graph(token.accessToken, '?$select=mail,userPrincipalName,displayName')
        ).json()) as { mail?: string; userPrincipalName?: string; displayName?: string };
        const email = (profile.mail || profile.userPrincipalName || '').trim().toLowerCase();
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new MailboxError('mailbox_unavailable');
        await graph(token.accessToken, '/mailFolders/inbox?$select=id');
        await db('wrxs_mailboxes?on_conflict=user_id,provider,account_id', {
          ...json({
            user_id: user,
            provider: 'microsoft',
            account_id: token.accountId,
            email,
            display_name: profile.displayName || email,
            encrypted_cache: await seal(token.cache, key, `cache:${user}:${token.accountId}`),
            status: 'connected',
            connected_at: new Date().toISOString(),
            lease_id: null,
            lease_until: null,
          }),
          headers: { Prefer: 'resolution=merge-duplicates' },
        });
        return { connected: true };
      }
      case 'disconnect':
        if (typeof body.id !== 'string' || !UUID.test(body.id)) throw new MailboxError('invalid_mailbox');
        await db(`wrxs_mailboxes?id=eq.${body.id}&${userQuery}`, { method: 'DELETE' });
        return { disconnected: true };
      case 'test': {
        if (typeof body.id !== 'string' || !UUID.test(body.id)) throw new MailboxError('invalid_mailbox');
        const lease = crypto.randomUUID();
        const rows = await db<Mailbox[]>(
          'rpc/wrxs_claim_mailbox',
          json({ p_id: body.id, p_user: user, p_lease: lease, p_test: true }),
        );
        const row = rows[0];
        if (!row) throw new MailboxError('mailbox_busy_or_unavailable', 409);
        const owned = `wrxs_mailboxes?id=eq.${body.id}&${userQuery}&lease_id=eq.${lease}`;
        try {
          const token = await microsoft.refresh(
            await unseal(row.encrypted_cache, key, `cache:${user}:${row.account_id}`),
            row.account_id,
          );
          // Persist rotated credentials without upsert: disconnect must not resurrect a mailbox.
          const updated = await db<Mailbox[]>(owned, {
            ...json({ encrypted_cache: await seal(token.cache, key, `cache:${user}:${row.account_id}`) }, 'PATCH'),
            headers: { Prefer: 'return=representation' },
          });
          if (!updated[0]) throw new MailboxError('mailbox_unavailable');
          await graph(
            token.accessToken,
            '/sendMail',
            json({
              message: {
                subject: 'Your WRXS mailbox connection works',
                body: {
                  contentType: 'HTML',
                  content:
                    '<p>This is the connection test you requested in WRXS. Your Microsoft mailbox is connected for sending.</p>' +
                    cleanSignature(row.signature_html || ''),
                },
                toRecipients: [{ emailAddress: { address: row.email } }],
              },
              saveToSentItems: true,
            }),
          );
          return { accepted: true };
        } catch (error) {
          if (error instanceof MailboxError && error.code === 'reconnect_required')
            await db(owned, json({ status: 'reconnect_required' }, 'PATCH'));
          throw error;
        } finally {
          await db(owned, json({ lease_id: null, lease_until: null }, 'PATCH'));
        }
      }
      default:
        throw new MailboxError('invalid_action');
    }
  };
}
