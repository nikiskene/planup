import { describe, it, expect, vi } from 'vitest';
import { validateCampaign } from './campaign-data';
import { createPipeline } from '../../../src/lib/campaignPipeline';
import { createCampaignHandler } from './campaign-handler';
const user = '11111111-1111-4111-8111-111111111111',
  workspace = '22222222-2222-4222-8222-222222222222',
  id = '33333333-3333-4333-8333-333333333333',
  recipient = '44444444-4444-4444-8444-444444444444';
const base = {
  id,
  workspace_id: workspace,
  created_by: user,
  name: 'Pipeline test',
  kind: 'sequence',
  steps: [
    { delay_days: 0, variants: [{ subject: 'First', body: 'Body' }] },
    { delay_days: 5, variants: [{ subject: 'Second', body: 'Body' }] },
  ],
  mailbox_id: null,
  sender_details: 'Example Company, postal address',
  status: 'paused',
  time_zone: 'UTC',
  window_start: 0,
  window_end: 24,
  weekdays: [1, 2, 3, 4, 5],
  daily_limit: 25,
  interval_minutes: 2,
};
describe('campaign pipeline boundaries', () => {
  it('builds a named, editable pipeline without changing the existing template content', () => {
    const pipeline = createPipeline(base.steps);
    const validated = validateCampaign({ ...base, ...pipeline });
    expect(validated.pipeline_stages).toHaveLength(4);
    expect(validated.steps[0].variants[0].subject).toBe('First');
    expect(validated.steps[1].delay_days).toBe(0);
    expect(validated.pipeline_stages?.[1].no_reply_days).toBe(5);
    expect(validated.steps[0].sent_stage_id).toBe(validated.pipeline_stages?.[1].id);
  });
  it('rejects dangling stage references, overlapping start stages, duplicate stage IDs and invalid timers', () => {
    const p = createPipeline(base.steps);
    for (const patch of [
      { initial_stage_id: crypto.randomUUID() },
      { pipeline_stages: [p.pipeline_stages[0], p.pipeline_stages[0]] },
      { steps: [p.steps[0], { ...p.steps[1], start_stage_ids: p.steps[0].start_stage_ids }] },
      { steps: [{ ...p.steps[0], sent_stage_id: p.steps[0].start_stage_ids?.[0] }, p.steps[1]] },
      { pipeline_stages: p.pipeline_stages.map((s, i) => (i === 1 ? { ...s, no_reply_days: 0 } : s)) },
    ])
      expect(() => validateCampaign({ ...base, ...p, ...patch })).toThrow('invalid_pipeline');
  });
  it('keeps linear campaigns compatible and uses stable email identities after validation', () => {
    expect(validateCampaign(base).pipeline_stages).toBeNull();
    const p = createPipeline(base.steps);
    expect(validateCampaign({ ...base, ...p }).steps.map((s) => s.id)).toEqual(p.steps.map((s) => s.id));
  });
  it('scopes a stage move to the verified owner and checks stale board state', async () => {
    const p = createPipeline(base.steps);
    const campaign = { ...base, ...p };
    const db = vi.fn(
      async <T>(path: string): Promise<T> =>
        (path.startsWith('workspace_members')
          ? [{ role: 'owner' }]
          : path.startsWith('wrxs_campaigns?id')
            ? [campaign]
            : path.startsWith('wrxs_campaign_recipients?id')
              ? [{ id: recipient, pipeline_stage_id: p.initial_stage_id, status: 'parked' }]
              : []) as T,
    );
    const auth = vi.fn(async () => Response.json({ id: user, email_confirmed_at: 'date' }));
    const handle = createCampaignHandler(
      { base: 'https://db.example', anon: 'anon', appUrl: 'https://wrxs.cc', enabled: true },
      db,
      auth,
    );
    const post = (expected: string) =>
      new Request('https://db.example/functions/v1/wrxs-campaigns', {
        method: 'POST',
        headers: { Authorization: 'Bearer session' },
        body: JSON.stringify({
          workspace_id: workspace,
          id,
          action: 'move_stage',
          user_id: 'foreign',
          recipient_id: recipient,
          expected_stage: expected,
          stage_id: p.pipeline_stages[1].id,
        }),
      });
    expect((await handle(post(p.initial_stage_id))).status).toBe(200);
    const call = db.mock.calls.find(([path]) => path === 'rpc/wrxs_campaign_move') as unknown as [
      string,
      RequestInit,
    ];
    expect(JSON.parse(call[1].body as string)).toMatchObject({
      p_user: user,
      p_campaign: id,
      p_recipient: recipient,
      p_expected: p.initial_stage_id,
      p_send: false,
    });
    expect((await handle(post(crypto.randomUUID()))).status).toBe(400);
    expect(db.mock.calls.filter(([path]) => path === 'rpc/wrxs_campaign_move')).toHaveLength(1);
  });
});
