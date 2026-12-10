import { describe, expect, it, vi } from 'vitest';
import { digest, encryptionKey, randomSecret, seal, unseal } from './mailbox-crypto';
import { MAILBOX_SCOPES, MailboxError, mailboxService, type MailboxStore, type MicrosoftClient, type Mailbox } from './mailbox-service';
const user = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
const id = '33333333-3333-4333-8333-333333333333';
async function fixture() {
 const key = await encryptionKey(btoa('k'.repeat(32)));
 const calls: { path: string; init?: RequestInit }[] = [];
 const states = new Map<string, { user_id: string; encrypted_verifier: string }>();
 let stored: Mailbox | null = null;
 const db: MailboxStore = async <T>(path: string, init?: RequestInit): Promise<T> => {
  calls.push({ path, init });
  const body = init?.body ? JSON.parse(String(init.body)) : {};
  if (path === 'wrxs_mailbox_oauth_states' && init?.method === 'POST') states.set(body.state_hash, body);
  if (path === 'rpc/wrxs_consume_mailbox_state') {
   const state = states.get(body.p_hash);
   if (!state || state.user_id !== body.p_user) return [] as T;
   states.delete(body.p_hash); return [state] as T;
  }
  if (path.startsWith('wrxs_mailboxes?on_conflict')) stored = { ...body, id };
  if (path === 'rpc/wrxs_claim_mailbox') return (stored?.user_id === body.p_user ? [stored] : []) as T;
  if (path.startsWith('wrxs_mailboxes?id=') && init?.method === 'PATCH') return (stored ? [stored] : []) as T;
  return [] as T;
 };
 const microsoft: MicrosoftClient = {
  authorize: vi.fn(async () => 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize'),
  redeem: vi.fn(async () => ({ accountId: 'account.tenant', accessToken: 'secret-access', scopes: MAILBOX_SCOPES, cache: 'secret-cache' })),
  refresh: vi.fn(async () => ({ accessToken: 'refreshed-access', cache: 'refreshed-cache' })),
 };
 const fetcher = vi.fn(async (url: RequestInfo | URL) => String(url).endsWith('/sendMail') ? new Response(null, { status: 202 }) : Response.json({ mail: 'updates@example.com', displayName: 'Updates', id: 'folder' }));
 const handle = mailboxService(db, microsoft, key, fetcher);
 async function connect() {
  const started = await handle(user, { action: 'connect' }) as { state: string };
  await handle(user, { action: 'complete', state: started.state, code: 'code' });
  return started;
 }
 return { key, calls, states, microsoft, fetcher, handle, connect, stored: () => stored, disconnect: () => { stored = null; } };
}
describe('mailbox credential encryption', () => {
 it('encrypts large caches with random IVs and rejects tampering, wrong owners and purposes', async () => {
  const key = await encryptionKey(btoa('k'.repeat(32)));
  const text = 'private'.repeat(30000);
  const encrypted = await seal(text, key, 'cache:user:account');
  expect(encrypted).not.toContain('private');
  expect(await seal(text, key, 'cache:user:account')).not.toBe(encrypted);
  expect(await unseal(encrypted, key, 'cache:user:account')).toBe(text);
  await expect(unseal(encrypted, key, 'cache:other:account')).rejects.toThrow();
  await expect(unseal(encrypted, key, 'oauth:user')).rejects.toThrow();
  await expect(unseal(encrypted.slice(0, -4) + 'AAAA', key, 'cache:user:account')).rejects.toThrow();
  await expect(encryptionKey(btoa('short'))).rejects.toThrow();
 });
 it('generates URL-safe high-entropy states and SHA256 PKCE challenges', async () => {
  const secret = randomSecret();
  expect(secret).toMatch(/^[a-zA-Z0-9_-]{43}$/);
  expect(randomSecret()).not.toBe(secret);
  expect(await digest('abc')).toBe('ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0');
 });
});
describe('per-user Microsoft mailbox connections', () => {
 it('stores hashed single-use state and encrypted PKCE, rejects another user and callback replay', async () => {
  const f = await fixture();
  const started = await f.handle(user, { action: 'connect' }) as { state: string };
  expect(f.states.has(started.state)).toBe(false);
  const state = f.states.get(await digest(started.state))!;
  const verifier = await unseal(state.encrypted_verifier, f.key, `oauth:${user}`);
  expect(f.microsoft.authorize).toHaveBeenCalledWith(started.state, await digest(verifier));
  await expect(f.handle(other, { action: 'complete', state: started.state, code: 'code' })).rejects.toMatchObject({ code: 'expired_connection' });
  expect(f.microsoft.redeem).not.toHaveBeenCalled();
  const result = await f.handle(user, { action: 'complete', state: started.state, code: 'code' });
  expect(result).toEqual({ connected: true });
  expect(JSON.stringify(result)).not.toContain('secret');
  expect(f.stored()?.encrypted_cache).not.toContain('secret-cache');
  expect(await unseal(f.stored()!.encrypted_cache, f.key, `cache:${user}:account.tenant`)).toBe('secret-cache');
  await expect(f.handle(user, { action: 'complete', state: started.state, code: 'code' })).rejects.toMatchObject({ code: 'expired_connection' });
 });
 it('rejects missing mail scopes before storing a connection', async () => {
  const f = await fixture();
  vi.mocked(f.microsoft.redeem).mockResolvedValue({ accountId: 'account', accessToken: 'access', scopes: ['User.Read'], cache: 'cache' });
  await expect(f.connect()).rejects.toMatchObject({ code: 'missing_permissions' });
  expect(f.stored()).toBeNull();
 });
 it('requires an actual Exchange mailbox rather than only a Microsoft profile', async () => {
  const f = await fixture();
  f.fetcher.mockImplementation(async url => String(url).includes('mailFolders') ? new Response(null, { status: 404 }) : Response.json({ mail: 'updates@example.com' }));
  await expect(f.connect()).rejects.toMatchObject({ code: 'microsoft_unavailable' });
  expect(f.stored()).toBeNull();
 });
 it('lists only owner metadata and scopes disconnect to the authenticated user', async () => {
  const f = await fixture();
  await f.handle(other, { action: 'list' });
  await f.handle(other, { action: 'disconnect', id });
  expect(f.calls[0].path).toContain(`user_id=eq.${other}`);
  expect(f.calls[0].path).not.toMatch(/encrypted_cache|account_id/);
  expect(f.calls[1].path).toContain(`user_id=eq.${other}`);
  await expect(f.handle(user, { action: 'disconnect', id: 'x&user_id=neq.other' })).rejects.toThrow();
 });
 it('does not refresh or send when another user cannot claim the connection', async () => {
  const f = await fixture(); await f.connect(); f.fetcher.mockClear();
  await expect(f.handle(other, { action: 'test', id })).rejects.toMatchObject({ code: 'mailbox_busy_or_unavailable' });
  expect(f.microsoft.refresh).not.toHaveBeenCalled();
  expect(f.fetcher).not.toHaveBeenCalled();
 });
 it('saves refreshed credentials first and sends only to the connected mailbox, ignoring supplied recipients', async () => {
  const f = await fixture(); await f.connect(); f.fetcher.mockClear();
  expect(await f.handle(user, { action: 'test', id, to: 'attacker@example.com' })).toEqual({ accepted: true });
  const send = f.fetcher.mock.calls[0];
  expect(send[0]).toBe('https://graph.microsoft.com/v1.0/me/sendMail');
  const init = (send as unknown as [string, RequestInit])[1];
  const body = JSON.parse(String(init.body));
  expect(body.message.toRecipients).toEqual([{ emailAddress: { address: 'updates@example.com' } }]);
  expect(body.saveToSentItems).toBe(true);
  const patch = f.calls.find(call => call.init?.method === 'PATCH' && String(call.init.body).includes('encrypted_cache'))!;
  expect(patch.path).toContain('lease_id=eq.');
  expect(await unseal(JSON.parse(String(patch.init?.body)).encrypted_cache, f.key, `cache:${user}:account.tenant`)).toBe('refreshed-cache');
  expect(f.calls.at(-1)?.init?.body).toContain('"lease_id":null');
 });
 it('does not recreate a mailbox disconnected during refresh or send afterward', async () => {
  const f = await fixture(); await f.connect(); f.fetcher.mockClear();
  vi.mocked(f.microsoft.refresh).mockImplementation(async () => { f.disconnect(); return { accessToken: 'access', cache: 'rotated' }; });
  await expect(f.handle(user, { action: 'test', id })).rejects.toMatchObject({ code: 'mailbox_unavailable' });
  expect(f.fetcher).not.toHaveBeenCalled();
  expect(f.stored()).toBeNull();
 });
 it('marks a revoked connection for reconnection and releases the refresh lease', async () => {
  const f = await fixture(); await f.connect();
  vi.mocked(f.microsoft.refresh).mockRejectedValue(new MailboxError('reconnect_required', 409));
  await expect(f.handle(user, { action: 'test', id })).rejects.toMatchObject({ code: 'reconnect_required' });
  expect(f.calls.some(call => call.init?.body === '{"status":"reconnect_required"}')).toBe(true);
  expect(f.calls.at(-1)?.init?.body).toContain('"lease_id":null');
 });
});
