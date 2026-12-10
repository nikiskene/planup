import { describe, expect, it, vi } from 'vitest';
import { createMailboxHandler, type MailboxHandlerConfig } from './mailbox-handler';
import type { MailboxStore } from './mailbox-service';
const user = '11111111-1111-4111-8111-111111111111';
const config: MailboxHandlerConfig = { base: 'https://db.example', anon: 'anon', appUrl: 'https://wrxs.cc', enabled: true, clientId: 'id', clientSecret: 'secret', keyValue: 'key' };
function fixture(patch: Partial<MailboxHandlerConfig> = {}) {
 const db = vi.fn(async () => []) as unknown as MailboxStore;
 const provider = vi.fn(async () => ({ connected: true }));
 const factory = vi.fn(async () => provider);
 const fetcher = vi.fn(async () => Response.json({ id: user, email_confirmed_at: '2026-12-10' }));
 const handle = createMailboxHandler({ ...config, ...patch }, db, factory, fetcher);
 return { db, provider, factory, fetcher, handle };
}
function post(body: unknown = { action: 'connect' }, headers: Record<string, string> = {}) {
 return new Request('https://db.example/functions/v1/wrxs-mailboxes', { method: 'POST', headers: { Origin: 'https://wrxs.cc', Authorization: 'Bearer session', ...headers }, body: JSON.stringify(body) });
}
describe('mailbox HTTP security boundaries', () => {
 it('rejects foreign origins before authentication or credential access and permits preflight', async () => {
  const f = fixture();
  expect((await f.handle(post({}, { Origin: 'https://evil.example' }))).status).toBe(403);
  expect(f.fetcher).not.toHaveBeenCalled(); expect(f.db).not.toHaveBeenCalled();
  const preflight = await f.handle(new Request('https://db.example', { method: 'OPTIONS', headers: { Origin: 'https://wrxs.cc' } }));
  expect(preflight.status).toBe(204); expect(preflight.headers.get('Access-Control-Allow-Origin')).toBe('https://wrxs.cc');
 });
 it('rejects absent, invalid and unconfirmed sessions before provider access', async () => {
  const f = fixture();
  expect((await f.handle(post({}, { Authorization: '' }))).status).toBe(401);
  f.fetcher.mockResolvedValueOnce(new Response(null, { status: 401 }));
  expect((await f.handle(post())).status).toBe(401);
  f.fetcher.mockResolvedValueOnce(Response.json({ id: user }));
  expect((await f.handle(post())).status).toBe(403);
  expect(f.db).not.toHaveBeenCalled(); expect(f.factory).not.toHaveBeenCalled();
 });
 it('derives the owner from Supabase instead of supplied identity or workspace fields', async () => {
  const f = fixture(); const body = { action: 'connect', user_id: 'attacker', workspace_id: 'other' };
  expect((await f.handle(post(body))).status).toBe(200);
  expect(f.provider).toHaveBeenCalledWith(user, body);
 });
 it('allows listing and disconnecting while disabled, without encryption credentials', async () => {
  const f = fixture({ enabled: false, keyValue: '', clientSecret: '' });
  const listed = await f.handle(post({ action: 'list' }));
  expect(await listed.json()).toEqual({ mailboxes: [], available: false });
  expect(vi.mocked(f.db).mock.calls[0][0]).toContain(`user_id=eq.${user}`);
  expect(vi.mocked(f.db).mock.calls[0][0]).not.toMatch(/encrypted_cache|account_id/);
  expect((await f.handle(post({ action: 'disconnect', id: '22222222-2222-4222-8222-222222222222' }))).status).toBe(200);
  expect(vi.mocked(f.db).mock.calls[1][0]).toContain(`user_id=eq.${user}`);
  expect((await f.handle(post())).status).toBe(503);
  expect(f.factory).not.toHaveBeenCalled();
 });
 it('rejects malformed, oversized and unsupported requests', async () => {
  const f = fixture();
  expect((await f.handle(post(null))).status).toBe(400);
  expect((await f.handle(post([]))).status).toBe(400);
  expect((await f.handle(post({ code: 'x'.repeat(16000) }))).status).toBe(400);
  expect((await f.handle(new Request('https://db.example'))).status).toBe(405);
  expect(f.factory).not.toHaveBeenCalled();
 });
 it('never exposes provider tokens, client secrets or raw exception messages', async () => {
  const f = fixture(); f.provider.mockRejectedValue(new Error('secret-access-token'));
  const response = await f.handle(post());
  expect(response.status).toBe(503); expect(response.headers.get('Cache-Control')).toBe('no-store');
  expect(await response.text()).toBe('{"error":"connection_failed"}');
 });
});
