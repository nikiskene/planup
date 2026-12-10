import { ConfidentialClientApplication, InteractionRequiredAuthError } from 'npm:@azure/msal-node@7.2.4';
import { createMailboxHandler } from '../_shared/mailbox-handler.ts';
import { encryptionKey } from '../_shared/mailbox-crypto.ts';
import { MAILBOX_SCOPES, MailboxError, mailboxService, type MailboxStore, type MicrosoftClient } from '../_shared/mailbox-service.ts';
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
function microsoft(): MicrosoftClient {
 const app = new ConfidentialClientApplication({ auth: { clientId, clientSecret, authority: 'https://login.microsoftonline.com/common' },
  system: { loggerOptions: { piiLoggingEnabled: false, loggerCallback: () => {} }, networkClient: {
   async sendGetRequestAsync<T>(url: string, options?: { headers?: Record<string, string> }) {
    const response = await fetch(url, { headers: options?.headers, signal: AbortSignal.timeout(15000) });
    return { headers: Object.fromEntries(response.headers), status: response.status, body: await response.json() as T };
   },
   async sendPostRequestAsync<T>(url: string, options?: { headers?: Record<string, string>; body?: string }) {
    const response = await fetch(url, { method: 'POST', headers: options?.headers, body: options?.body, signal: AbortSignal.timeout(15000) });
    return { headers: Object.fromEntries(response.headers), status: response.status, body: await response.json() as T };
   },
  } },
 });
 return {
  authorize: (state, challenge) => app.getAuthCodeUrl({ scopes: [...MAILBOX_SCOPES, 'offline_access'], redirectUri, state,
   codeChallenge: challenge, codeChallengeMethod: 'S256', prompt: 'select_account' }),
  async redeem(code, verifier) {
   const token = await app.acquireTokenByCode({ code, codeVerifier: verifier, scopes: [...MAILBOX_SCOPES, 'offline_access'], redirectUri });
   if (!token?.account || !token.accessToken) throw new MailboxError('connection_failed');
   return { accountId: token.account.homeAccountId, accessToken: token.accessToken, scopes: token.scopes, cache: app.getTokenCache().serialize() };
  },
  async refresh(cache, accountId) {
   app.getTokenCache().deserialize(cache);
   const account = await app.getTokenCache().getAccountByHomeId(accountId);
   if (!account) throw new MailboxError('reconnect_required', 409);
   try {
    const token = await app.acquireTokenSilent({ account, scopes: MAILBOX_SCOPES });
    if (!token?.accessToken) throw new MailboxError('reconnect_required', 409);
    return { accessToken: token.accessToken, cache: app.getTokenCache().serialize() };
   } catch (error) {
    if (error instanceof InteractionRequiredAuthError || (error && typeof error === 'object' && 'errorCode' in error && error.errorCode === 'invalid_grant')) throw new MailboxError('reconnect_required', 409);
    throw error;
   }
  },
 };
}
const db: MailboxStore = async <T>(path: string, init: RequestInit = {}): Promise<T> => {
 const response = await fetch(`${base}/rest/v1/${path}`, { ...init, headers: { apikey: service, Authorization: `Bearer ${service}`,
  'Content-Type': 'application/json', ...(init.headers || {}) }, signal: AbortSignal.timeout(15000) });
 if (!response.ok) throw new Error('mailbox_database_unavailable');
 const text = await response.text(); return (text ? JSON.parse(text) : null) as T;
};
Deno.serve(createMailboxHandler({ base, anon, appUrl, enabled, clientId, clientSecret, keyValue }, db,
 async () => mailboxService(db, microsoft(), await encryptionKey(keyValue))));
