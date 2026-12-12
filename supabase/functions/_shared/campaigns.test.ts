import { describe, it, expect, vi } from 'vitest';
import { validateCampaign, render, inWindow, mimeMessage, type Campaign } from './campaign-data';
import { createCampaignHandler } from './campaign-handler';
import { createCampaignWorker, classifyReply, type CampaignDb } from './campaign-worker';
import { cleanSignature, messageText } from './signature-html';
import { encryptionKey, seal } from './mailbox-crypto';
import { MailboxError, type MicrosoftClient } from './mailbox-service';
const user = '11111111-1111-4111-8111-111111111111',
  workspace = '22222222-2222-4222-8222-222222222222',
  mid = '33333333-3333-4333-8333-333333333333',
  cid = '44444444-4444-4444-8444-444444444444',
  rid = '55555555-5555-4555-8555-555555555555',
  did = '66666666-6666-4666-8666-666666666666';
const campaign: Campaign = {
  id: cid,
  workspace_id: workspace,
  created_by: user,
  name: 'QA',
  kind: 'regular',
  mailbox_id: mid,
  steps: [{ delay_days: 0, variants: [{ subject: 'Hi {{first_name}}', body: 'Hello {{name}}' }] }],
  sender_details: 'Example Company, postal address',
  status: 'draft',
  start_at: '2026-01-01T00:00:00Z',
  time_zone: 'Europe/Vienna',
  window_start: 9,
  window_end: 17,
  weekdays: [1, 2, 3, 4, 5],
  daily_limit: 25,
  interval_minutes: 2,
  created_at: '2026-01-01T00:00:00Z',
};
describe('campaign message and signature boundaries', () => {
  it('validates all campaign kinds, bounded limits, message templates and sending windows', () => {
    expect(validateCampaign(campaign as unknown as Record<string, unknown>).steps).toHaveLength(1);
    for (const patch of [
      { steps: [] },
      { after_send_add_tags: ['not-a-uuid'] },
      { after_send_add_tags: [rid], after_send_remove_tags: [rid] },
      { exclude_tag_ids: Array(21).fill(rid) },
      { daily_limit: 101 },
      { window_start: 20, window_end: 9 },
      { time_zone: 'invented' },
      { steps: [{ delay_days: 0, variants: [{ subject: 'Header\r\nBcc: other', body: 'body' }] }] },
      { steps: [{ delay_days: 0, variants: [{ subject: 'Hi {{secret}}', body: 'body' }] }] },
    ])
      expect(() => validateCampaign({ ...campaign, ...patch })).toThrow();
    expect(() =>
      validateCampaign({ ...campaign, steps: [{ delay_days: 0, variants: [{ subject: '', body: '' }] }] }, true),
    ).not.toThrow();
    expect(
      validateCampaign({
        ...campaign,
        after_send_add_tags: [rid, rid],
        after_send_remove_tags: [did],
      }),
    ).toMatchObject({
      after_send_add_tags: [rid],
      after_send_remove_tags: [did],
      exclude_tag_ids: [],
    });
    expect(() => validateCampaign({ ...campaign, kind: 'ab' })).toThrow();
    expect(
      validateCampaign({
        ...campaign,
        kind: 'ab',
        steps: [
          {
            delay_days: 0,
            variants: [
              { subject: 'A', body: 'A' },
              { subject: 'B', body: 'B' },
            ],
          },
        ],
      }).kind,
    ).toBe('ab');
  });
  it('renders only supported placeholders and respects the explicit time zone through DST', () => {
    expect(render('Hi {{ first_name }} / {{company}}', { first_name: 'Alex', company: 'Team' })).toBe('Hi Alex / Team');
    expect(inWindow(campaign, new Date('2026-12-11T08:30:00Z'))).toBe(true);
    expect(inWindow(campaign, new Date('2026-12-11T07:30:00Z'))).toBe(false);
    expect(inWindow(campaign, new Date('2026-07-10T07:30:00Z'))).toBe(true);
  });
  it('keeps secure signature images/formatting and removes scripts, events, javascript URLs and unsafe CSS', () => {
    const html = cleanSignature(
      '<p><b>Alex</b><img src="https://example.com/logo.png" onerror="alert(1)"><script>alert(1)</script><a href="javascript:alert(1)">X</a><img src="data:image/svg+xml,bad"><span style="color:#123456;background:url(https://evil.invalid)">Text</span></p>',
    );
    expect(html).toContain('https://example.com/logo.png');
    expect(html).toContain('<b>Alex</b>');
    for (const v of ['<script', 'onerror', 'javascript:', 'data:', 'background:']) expect(html).not.toContain(v);
    expect(html).toContain('color:#123456');
  });
  it('sanitizes linked copy and keeps the URL in the plain-text alternative',()=>{
    const html=cleanSignature('<p>View <a href="https://example.com/tour" onclick="alert(1)">the tour</a><script>alert(1)</script></p>');
    expect(html).not.toContain('onclick');expect(html).not.toContain('<script');expect(messageText(html)).toContain('the tour (https://example.com/tour)');
    expect(validateCampaign({...campaign,steps:[{delay_days:0,variants:[{subject:'Tour',body:'View the tour',body_html:html}]}]}).steps[0].variants[0].body_html).toContain('the tour');
  });
  it('builds Unicode multipart MIME with a deterministic delivery ID, unsubscribe headers and rich signature images', () => {
    const result = atob(
      mimeMessage(
        'sender@example.com',
        'alex@example.com',
        'Grüße',
        'Plain',
        'delivery@wrxs.cc',
        'https://api.example/unsubscribe',
        '<b>Alex</b><img src="https://example.com/logo.png">',
      ),
    );
    expect(result).toContain('Message-ID: <delivery@wrxs.cc>');
    expect(result).toContain('multipart/alternative');
    expect(result).toContain('List-Unsubscribe-Post: List-Unsubscribe=One-Click');
    expect(result).toContain('Content-Type: text/html');
    expect(() => mimeMessage('sender\r\nBcc: bad', 'to', 'subject', 'body', 'id', 'https://url')).toThrow();
  });
});
describe('campaign HTTP authorization', () => {
  const post = (body: unknown, origin = 'https://wrxs.cc') =>
    new Request('https://db.example/functions/v1/wrxs-campaigns', {
      method: 'POST',
      headers: { Origin: origin, Authorization: 'Bearer session' },
      body: JSON.stringify({ workspace_id: workspace, ...(body as object) }),
    });
  function fixture() {
    const db = vi.fn(async <T>(path: string): Promise<T> => {
      if (path.startsWith('workspace_members')) return [{ role: 'owner' }] as T;
      if (path.startsWith('wrxs_campaigns?id')) return [campaign] as T;
      return [] as T;
    });
    const fetcher = vi.fn(async () => Response.json({ id: user, email_confirmed_at: 'date' }));
    return {
      db,
      fetcher,
      handle: createCampaignHandler(
        { base: 'https://db.example', anon: 'anon', appUrl: 'https://wrxs.cc', enabled: true },
        db,
        fetcher,
      ),
    };
  }
  it('requires confirmed identity and workspace write access before campaign operations', async () => {
    const f = fixture();
    f.fetcher.mockResolvedValueOnce(Response.json({ id: user }));
    expect((await f.handle(post({ action: 'list' }))).status).toBe(403);
    f.db.mockResolvedValueOnce([{ role: 'viewer' }]);
    expect((await f.handle(post({ action: 'create' }))).status).toBe(403);
    expect(f.db.mock.calls.some(([p]) => p === 'wrxs_campaigns')).toBe(false);
  });
  it('scopes every private campaign read to its creator and workspace, and never returns unsubscribe tokens', async () => {
    const f = fixture();
    expect((await f.handle(post({ action: 'get', id: cid, user_id: 'other' }))).status).toBe(200);
    expect(f.db.mock.calls.find(([p]) => p.startsWith('wrxs_campaigns?id'))?.[0]).toContain(`created_by=eq.${user}`);
    expect(f.db.mock.calls.find(([p]) => p.startsWith('wrxs_campaign_recipients'))?.[0]).not.toContain(
      'unsubscribe_token',
    );
  });
  it('accepts unsubscribe tokens without sign-in, gives no address information, and blocks foreign browser origins', async () => {
    const f = fixture();
    const result = await f.handle(post({ action: 'unsubscribe', token: rid }));
    expect(await result.json()).toEqual({ unsubscribed: true });
    expect(f.fetcher).not.toHaveBeenCalled();
    expect(f.db.mock.calls[0][0]).toBe('rpc/wrxs_campaign_unsubscribe');
    expect((await f.handle(post({ action: 'list' }, 'https://evil.invalid'))).status).toBe(403);
  });
  it('filters archived/deleted campaigns before pagination and keeps lifecycle actions scoped', async () => {
    const f = fixture();
    const list = await f.handle(post({action: 'list', archived: true, status: 'paused', q: 'CES', offset: 50}));
    expect(list.status).toBe(200);
    expect(f.db.mock.calls.find(([path]) => path.startsWith('wrxs_campaigns?'))?.[0]).toContain('deleted_at=is.null&archived_at=not.is.null&status=eq.paused&name=ilike.*CES*');
    expect(f.db.mock.calls.find(([path]) => path.startsWith('wrxs_campaigns?'))?.[0]).toContain('limit=51&offset=50');
    expect((await f.handle(post({action: 'archive', id: cid, user_id: 'other'}))).status).toBe(200);
    const call = f.db.mock.calls.find(([path]) => path === 'rpc/wrxs_campaign_lifecycle');
    expect(JSON.parse((call as unknown as [string, RequestInit])[1].body as string)).toEqual({p_id: cid, p_workspace: workspace, p_user: user, p_action: 'archive'});
  });
  it('blocks archived mutation and running edits, but saves paused settings through the atomic RPC', async () => {
    const f = fixture();
    f.db.mockImplementation(async <T>(path: string): Promise<T> => {
      if (path.startsWith('workspace_members')) return [{role:'owner'}] as T;
      if (path.startsWith('wrxs_campaigns?id')) return [{...campaign, status:'paused'}] as T;
      if (path.startsWith('wrxs_mailboxes')) return [{id:mid}] as T;
      if (path === 'rpc/wrxs_campaign_save') return {campaign:{...campaign,status:'paused'}} as T;
      return [] as T;
    });
    const saved = await f.handle(post({action:'save', id:cid, campaign}));
    expect(saved.status).toBe(200);
    expect((await saved.json()).campaign.status).toBe('paused');
    expect(f.db.mock.calls.some(([path]) => path === 'rpc/wrxs_campaign_control')).toBe(false);
    f.db.mockImplementation(async <T>(path: string): Promise<T> => (path.startsWith('workspace_members') ? [{role:'owner'}] : [{...campaign,status:'running'}]) as T);
    expect((await f.handle(post({action:'save',id:cid,campaign}))).status).toBe(400);
    f.db.mockImplementation(async <T>(path: string): Promise<T> => (path.startsWith('workspace_members') ? [{role:'owner'}] : [{...campaign,status:'paused',archived_at:'date'}]) as T);
    expect((await f.handle(post({action:'resume',id:cid}))).status).toBe(400);
  });
  it('does not expose raw database/provider messages', async () => {
    const f = fixture();
    f.db.mockRejectedValueOnce(new Error('private credential'));
    const result = await f.handle(post({ action: 'list' }));
    expect(await result.text()).toBe('{"error":"campaign_request_failed"}');
  });
});
async function workerFixture() {
  const keyValue = btoa('k'.repeat(32)),
    key = await encryptionKey(keyValue);
  const mailbox = {
    id: mid,
    user_id: user,
    account_id: 'account',
    email: 'sender@example.invalid',
    signature_html: '<b>Signature</b><img src="https://example.com/logo.png">',
    encrypted_cache: await seal('cache', key, `cache:${user}:account`),
  };
  const calls: { path: string; init?: RequestInit }[] = [];
  let stopped = false;
  let claim = true;
  const db: CampaignDb = vi.fn(async <T>(path: string, init?: RequestInit): Promise<T> => {
    calls.push({ path, init });
    if (
      path === 'rpc/wrxs_campaign_mailboxes' ||
      path === 'rpc/wrxs_claim_mailbox' ||
      path.startsWith('wrxs_mailboxes?')
    )
      return [mailbox] as T;
    if (path.startsWith('wrxs_campaigns?mailbox_id')) return [campaign] as T;
    if (path.startsWith('wrxs_campaign_recipients?campaign_id'))
      return [{ id: rid, email: 'alex@example.invalid', first_sent_at: '2026-01-01T00:00:00Z' }] as T;
    if (path.startsWith('wrxs_campaign_deliveries?campaign_id')) return [] as T;
    if (path.startsWith('wrxs_campaign_sync?') && !init?.method)
      return [{ since_at: '2026-01-01T00:00:00Z', cursor: null, cutoff_at: null }] as T;
    if (path === 'rpc/wrxs_campaign_feedback_batch') {
      stopped = true;
      return null as T;
    }
    if (path === 'rpc/wrxs_campaign_prepare') return {token:did,opens:true,clicks:true,links:[]} as T;
    if (path === 'rpc/wrxs_campaign_claim')
      return (
        claim && !stopped
          ? {
              campaign: { ...campaign, status: 'running' },
              recipient: {
                id: rid,
                email: 'alex@example.invalid',
                data: { first_name: 'Alex', name: 'Alex' },
                step: 0,
                variant: 0,
                unsubscribe_token: rid,
              },
              delivery: { id: did, message_id: 'unique@wrxs.cc' },
            }
          : null
      ) as T;
    if (path.startsWith('wrxs_campaigns?id') || path.startsWith('wrxs_campaign_recipients?id'))
      return [{ status: 'active' }] as T;
    return null as T;
  });
  const client: MicrosoftClient = {
    authorize: vi.fn(),
    redeem: vi.fn(),
    refresh: vi.fn(async () => ({ accessToken: 'token', cache: 'rotated' })),
  };
  const fetcher = vi.fn(async (url: RequestInfo | URL) =>
    String(url).endsWith('/sendMail') ? new Response(null, { status: 202 }) : Response.json({ value: [] }),
  );
  const handle = createCampaignWorker(
    { secret: 'private-worker', enabled: true, appUrl: 'https://wrxs.cc', base: 'https://db.example', keyValue },
    db,
    () => client,
    fetcher,
  );
  return {
    handle,
    db,
    calls,
    fetcher,
    client,
    noClaim: () => {
      claim = false;
    },
  };
}
const tick = (secret = 'private-worker') =>
  new Request('https://db.example/worker', { method: 'POST', headers: { 'x-wrxs-worker': secret } });
describe('scheduled campaign sending (mocked transport; no emails sent)', () => {
  it('rejects unauthorized scheduler calls before database/mailbox access', async () => {
    const f = await workerFixture();
    expect((await f.handle(tick('wrong'))).status).toBe(401);
    expect(f.db).not.toHaveBeenCalled();
  });
  it('refreshes/saves credentials, scans replies first, and sends one personalised message with the selected mailbox signature', async () => {
    const f = await workerFixture();
    expect(await (await f.handle(tick())).json()).toEqual({ processed: 1 });
    expect(f.fetcher.mock.calls).toHaveLength(2);
    expect(String(f.fetcher.mock.calls[0][0])).toContain('/messages?');
    const send = f.fetcher.mock.calls[1] as unknown as [string, RequestInit];
    expect(send[0]).toContain('/sendMail');
    const mime = atob(String(send[1].body));
    expect(mime).toContain('To: alex@example.invalid');
    expect(mime).toContain('Content-Type: text/html');
    expect(
      f.calls.some((c) => c.path === 'rpc/wrxs_campaign_finish' && String(c.init?.body).includes('accepted')),
    ).toBe(true);
    expect(f.calls.at(-1)?.init?.body).toContain('"lease_id":null');
  });
  it('does not send if a reply is observed during the pre-send sync', async () => {
    const f = await workerFixture();
    f.fetcher.mockResolvedValueOnce(
      Response.json({
        value: [
          {
            id: 'reply-fixture-id',
            internetMessageId: '<reply-fixture@example.invalid>',
            from: { emailAddress: { address: 'alex@example.invalid' } },
            receivedDateTime: '2026-12-11T08:00:00Z',
            subject: 'Thanks',
          },
        ],
      }),
    );
    expect(await (await f.handle(tick())).json()).toEqual({ processed: 0 });
    expect(f.fetcher.mock.calls.some(([url]) => String(url).endsWith('/sendMail'))).toBe(false);
  });
  it('waits for complete inbox pagination before sending', async () => {
    const f = await workerFixture();
    f.fetcher.mockImplementation(async () =>
      Response.json({ value: [], '@odata.nextLink': 'https://graph.microsoft.com/v1.0/me/messages?next=1' }),
    );
    expect(await (await f.handle(tick())).json()).toEqual({ processed: 0, sync_pending: true });
    expect(f.calls.some((c) => c.path === 'rpc/wrxs_campaign_claim')).toBe(false);
  });
  it('holds an ambiguous send instead of automatically retrying it', async () => {
    const f = await workerFixture();
    const original = f.fetcher.getMockImplementation()!;
    f.fetcher.mockImplementation(async (url) => {
      if (String(url).endsWith('/sendMail')) throw new Error('timeout');
      return original(url);
    });
    await f.handle(tick());
    expect(
      f.calls.some(
        (c) => c.path === 'rpc/wrxs_campaign_finish' && String(c.init?.body).includes('"p_status":"unknown"'),
      ),
    ).toBe(true);
    expect(f.fetcher.mock.calls.filter(([url]) => String(url).endsWith('/sendMail'))).toHaveLength(1);
  });
  it('backs off a definite Microsoft rate-limit rejection without advancing the stage', async () => {
    const f = await workerFixture();
    const original = f.fetcher.getMockImplementation()!;
    f.fetcher.mockImplementation(async (url) =>
      String(url).endsWith('/sendMail')
        ? new Response(null, { status: 429, headers: { 'Retry-After': '120' } })
        : original(url),
    );
    expect(await (await f.handle(tick())).json()).toEqual({ processed: 0, backoff: true });
    expect(f.calls.some((c) => c.path === 'rpc/wrxs_campaign_backoff' && String(c.init?.body).includes('120'))).toBe(
      true,
    );
    expect(f.calls.some((c) => c.path === 'rpc/wrxs_campaign_finish')).toBe(false);
  });
  it('pauses revoked connections and distinguishes automatic replies from human replies', async () => {
    const f = await workerFixture();
    vi.mocked(f.client.refresh).mockRejectedValue(new MailboxError('reconnect_required', 409));
    await f.handle(tick());
    expect(f.fetcher).not.toHaveBeenCalled();
    expect(f.calls.some((c) => String(c.init?.body).includes('reconnect_required'))).toBe(true);
    expect(classifyReply({ subject: 'Automatic reply: hello' })).toBe('auto_reply');
    expect(classifyReply({ subject: 'Re: hello' })).toBe('replied');
  });
});
