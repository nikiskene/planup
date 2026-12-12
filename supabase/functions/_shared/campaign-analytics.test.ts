import { describe, it, expect, vi } from 'vitest';
import { createTrackingHandler, messageLinks, trackedContent, automatedAgent } from './campaign-tracking';
import { replyIntent, replyExcerpt, copyFeatures, wilson, redact } from './campaign-insights';
import { modelEvidence, analyzeCampaigns } from './campaign-analytics';
import type { Snapshot } from './campaign-analytics-types';
import { createCampaignHandler } from './campaign-handler';
import type { CampaignDb } from './campaign-worker';
const token = '11111111-1111-4111-8111-111111111111',
  link = '22222222-2222-4222-8222-222222222222',
  workspace = '33333333-3333-4333-8333-333333333333';
const snapshot = {
  campaigns: [
    {
      id: token,
      name: 'CES',
      kind: 'ab',
      status: 'draft',
      experiment_brief: 'Offer test',
      metrics: { sent: 0 },
      variants: [],
      steps: [
        {
          delay_days: 0,
          variants: [
            {
              subject: 'Hi {{first_name}}',
              body: 'Email private@example.invalid and see https://example.com/private',
            },
          ],
        },
      ],
    },
  ],
  cohorts: [],
  cohorts_total: 0,
  intent_totals: [],
  feedback: [
    {
      kind: 'replied',
      excerpt: 'Yes, private@example.invalid, https://private.invalid +43123456789',
      intent: 'interested',
      reviewed: false,
      attribution: 'thread',
    },
  ],
  feedback_total: 1,
  lessons: [],
  quality: {},
  ambiguous_replies: 0,
} as unknown as Snapshot;
describe('campaign engagement boundaries', () => {
  it('links plain URLs and signature anchors while preserving parentheses and punctuation', () => {
    const message = 'See https://example.com/wiki_(CES). Or https://example.com/tour?x=1&y=2.';
    const links = messageLinks(message, '<a href="https://example.com/about?a=1&amp;b=2">About</a>');
    expect(links).toEqual([
      'https://example.com/wiki_(CES)',
      'https://example.com/tour?x=1&y=2',
      'https://example.com/about?a=1&b=2',
    ]);
    expect(
      messageLinks('https://user:password@example.com https://wrxs.cc/unsubscribe?token=secret', ''),
    ).toEqual([]);
    const content = trackedContent(
      message,
      '<a href="https://example.com/about?a=1&amp;b=2">About</a>',
      { token, opens: true, clicks: true, links: [{ id: link, target: links[0] }] },
      'https://db.example',
    );
    expect(content.html).toContain(`/click?t=${link}`);
    expect(content.html).toContain(`/open?t=${token}`);
    expect(content.html).toContain('x=1&amp;y=2');
    expect(content.text).toContain(`/click?t=${link}.`);
  });
  it('returns an image without exposing recipient data and ignores malformed tokens', async () => {
    const db = vi.fn(async () => null) as CampaignDb;
    const handle = createTrackingHandler(db);
    const image = await handle(new Request(`https://db.example/open?t=${token}`));
    expect(image.headers.get('Content-Type')).toBe('image/gif');
    expect((await image.arrayBuffer()).byteLength).toBeGreaterThan(20);
    expect((await handle(new Request('https://db.example/open?t=bad'))).status).toBe(404);
    expect(vi.mocked(db).mock.calls).toHaveLength(1);
  });
  it('resolves only stored targets, rejects unsafe redirects and records HEAD as non-events', async () => {
    const db = vi.fn(async () => 'https://example.com/tour') as CampaignDb;
    const handle = createTrackingHandler(db);
    const response = await handle(
      new Request(`https://db.example/click?t=${link}&url=https://evil.invalid`, { method: 'HEAD' }),
    );
    expect(response.headers.get('Location')).toBe('https://example.com/tour');
    expect(JSON.parse(vi.mocked(db).mock.calls[0][1]!.body as string).p_record).toBe(false);
    vi.mocked(db).mockResolvedValueOnce('javascript:alert(1)');
    expect((await handle(new Request(`https://db.example/click?t=${link}`))).status).toBe(404);
    expect(automatedAgent('Proofpoint URL Scanner')).toBe(true);
    expect(automatedAgent('Mozilla/5.0 Safari')).toBe(false);
  });
});
describe('rich text campaign links',()=>{
 it('preserves a readable link label while rewriting its destination for tracking',()=>{
  const result=trackedContent('View the tour (https://example.com/tour)','',{token,opens:true,clicks:true,links:[{id:link,target:'https://example.com/tour'}]},'https://db.example','<p>Read <a href="https://example.com/tour">the tour</a>.</p>');
  expect(result.html).toContain(`href="https://db.example/functions/v1/wrxs-campaign-track/click?t=${link}">the tour</a>`);
  expect(result.text).toContain('View the tour');
 });
});
describe('campaign learning and model privacy', () => {
  it('keeps negative intent ahead of interest and excludes quoted mail from heuristic analysis', () => {
    expect(replyIntent('Not interested, no thanks.')).toBe('not_interested');
    expect(replyIntent('Please remove me')).toBe('unsubscribe');
    expect(replyIntent('Can we discuss next quarter?')).toBe('timing');
    expect(replyExcerpt('No thanks\nOn Monday Alex wrote:\nInterested?')).toBe('No thanks');
    expect(copyFeatures('Hi {{first_name}}?', 'Please reply if interested.')).toMatchObject({
      personalized: true,
      questionSubject: true,
      cta: 'reply',
    });
    expect(wilson(0, 0)).toBeNull();
    expect(wilson(5, 10)![0]).toBeLessThan(0.5);
    expect(wilson(5, 10)![1]).toBeGreaterThan(0.5);
  });
  it('shares no reply text by default and redacts contact patterns when explicitly included', () => {
    const plain = JSON.stringify(modelEvidence(snapshot, false));
    expect(plain).not.toContain('private@example.invalid');
    expect(plain).not.toContain('Yes,');
    const withReplies = JSON.stringify(modelEvidence(snapshot, true));
    expect(withReplies).toContain('Yes,');
    expect(withReplies).not.toContain('private@example.invalid');
    expect(withReplies).not.toContain('https://private.invalid');
    expect(redact('+43123456789')).toBe('[phone]');
  });
  it('uses a bounded structured response without retaining provider-side stored responses', async () => {
    const report = {
      summary: 'No sends yet.',
      recommendations: [],
      copy_notes: ['Test a clearer CTA.'],
      limitations: ['No observed outcomes.'],
    };
    const request = vi.fn(async () =>
      Response.json({ output: [{ content: [{ type: 'output_text', text: JSON.stringify(report) }] }] }),
    );
    expect(await analyzeCampaigns('test-key', 'gpt-4.1-mini', snapshot, false, request)).toEqual(report);
    const payload = JSON.parse(request.mock.calls[0][1]!.body as string);
    expect(payload.store).toBe(false);
    expect(payload.text.format.type).toBe('json_schema');
    expect(payload.input).not.toContain('private@example.invalid');
  });
});
describe('analytics API scope', () => {
  const post = (body: Record<string, unknown>) =>
    new Request('https://db.example/functions/v1/wrxs-campaigns', {
      method: 'POST',
      headers: { Authorization: 'Bearer session', Origin: 'https://wrxs.cc' },
      body: JSON.stringify({ workspace_id: workspace, ...body }),
    });
  it('derives analytics user identity from auth rather than request input', async () => {
    const db = vi.fn(
      async <T>(path: string): Promise<T> =>
        (path.startsWith('workspace_members') ? [{ role: 'owner' }] : snapshot) as T,
    );
    const request = vi.fn(async () => Response.json({ id: token, email_confirmed_at: 'date' }));
    const handle = createCampaignHandler(
      { base: 'https://db.example', anon: 'anon', appUrl: 'https://wrxs.cc', enabled: true },
      db,
      request,
    );
    expect((await handle(post({ action: 'analytics', user_id: 'foreign' }))).status).toBe(200);
    const call = db.mock.calls.find(([p]) => p === 'rpc/wrxs_campaign_analytics') as unknown as [
      string,
      RequestInit,
    ];
    expect(JSON.parse(call[1].body as string)).toMatchObject({ p_user: token, p_workspace: workspace });
    expect((await handle(post({ action: 'analyze' }))).status).toBe(503);
    expect(request).toHaveBeenCalledTimes(2);
  });
});
