import { createPipeline } from './campaign-pipeline.ts';
import { cleanSignature, messageText } from './signature-html.ts';
import { analyzeCampaigns, loadAnalytics, modelEvidence } from './campaign-analytics.ts';
import { intents } from './campaign-insights.ts';
import { CampaignError, uuid, validateCampaign, type Campaign } from './campaign-data.ts';
import type { CampaignDb } from './campaign-worker.ts';
const json = (body: unknown, method = 'POST'): RequestInit => ({ method, body: JSON.stringify(body) });
const recipientFields =
  'id,campaign_id,contact_id,email,data,variant,step,status,next_at,first_sent_at,last_sent_at,error_code,pipeline_stage_id,stage_entered_at';
export function createCampaignHandler(
  config: { base: string; anon: string; appUrl: string; enabled: boolean; aiKey?: string; aiModel?: string },
  db: CampaignDb,
  request: typeof fetch = fetch,
) {
  return async (req: Request) => {
    const origin = req.headers.get('Origin');
    const headers = {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      Vary: 'Origin',
      ...(origin === new URL(config.appUrl).origin
        ? {
            'Access-Control-Allow-Origin': origin,
            'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
            'Access-Control-Allow-Methods': 'POST, OPTIONS',
          }
        : {}),
    };
    const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (req.method !== 'POST') return reply({ error: 'method_not_allowed' }, 405);
    try {
      const oneClick = new URL(req.url).searchParams.get('unsubscribe');
      if (oneClick) {
        if (uuid(oneClick)) await db('rpc/wrxs_campaign_unsubscribe', json({ p_token: oneClick }));
        return reply({ unsubscribed: true });
      }
      if (origin && origin !== new URL(config.appUrl).origin) return reply({ error: 'origin_not_allowed' }, 403);
      const raw = await req.text();
      if (raw.length > 250000) return reply({ error: 'invalid_request' }, 400);
      let body: Record<string, unknown>;
      try {
        body = JSON.parse(raw);
      } catch {
        return reply({ error: 'invalid_request' }, 400);
      }
      if (!body || typeof body !== 'object' || Array.isArray(body)) return reply({ error: 'invalid_request' }, 400);
      if (body.action === 'unsubscribe') {
        if (uuid(body.token)) await db('rpc/wrxs_campaign_unsubscribe', json({ p_token: body.token }));
        return reply({ unsubscribed: true });
      }
      const authorization = req.headers.get('Authorization') || '';
      if (!authorization.startsWith('Bearer ')) return reply({ error: 'unauthorized' }, 401);
      const auth = await request(`${config.base}/auth/v1/user`, {
        headers: { apikey: config.anon, Authorization: authorization },
        signal: AbortSignal.timeout(15000),
      });
      if (!auth.ok) return reply({ error: 'unauthorized' }, 401);
      const user = (await auth.json()) as {
        id: string;
        email_confirmed_at?: string;
      };
      if (!user.id || !user.email_confirmed_at) return reply({ error: 'confirm_email' }, 403);
      if (!uuid(body.workspace_id)) return reply({ error: 'invalid_workspace' }, 400);
      const workspace = body.workspace_id;
      const members = await db<{ role: string; only_shopping: boolean; shopping_only: boolean }[]>(
        `workspace_members?workspace_id=eq.${workspace}&user_id=eq.${user.id}&select=role,only_shopping,shopping_only`,
      );
      const member = members[0];
      if (
        !member ||
        !['owner', 'admin', 'contributor'].includes(member.role) ||
        member.only_shopping ||
        member.shopping_only
      )
        return reply({ error: 'workspace_access_required' }, 403);
      const scope = `workspace_id=eq.${workspace}&created_by=eq.${user.id}`;
      if (body.action === 'analytics' || body.action === 'analyze') {
        if (body.campaign_id !== undefined && body.campaign_id !== null && !uuid(body.campaign_id))
          throw new CampaignError('invalid_campaign');
        const campaignId = uuid(body.campaign_id) ? body.campaign_id : null;
        let since: string | null = null;
        if (typeof body.since === 'string') {
          const value = new Date(body.since);
          if (!Number.isFinite(value.getTime())) throw new CampaignError('invalid_schedule');
          since = value.toISOString();
        }
        const data = await loadAnalytics(db, workspace, user.id, campaignId, since);
        if (campaignId && !data.campaigns.length) throw new CampaignError('campaign_not_found', 404);
        if (body.action === 'analytics') return reply({ ...data, ai_available: Boolean(config.aiKey) });
        if (!config.aiKey) throw new CampaignError('ai_not_configured', 503);
        if (!data.campaigns.length) throw new CampaignError('analytics_empty');
        const reportId = await db<string | null>(
          'rpc/wrxs_campaign_analysis_claim',
          json({
            p_workspace: workspace,
            p_user: user.id,
            p_campaign: campaignId,
            p_excerpts: body.include_excerpts === true,
          }),
        );
        if (!reportId) throw new CampaignError('analysis_limit', 429);
        try {
          if (campaignId) {
            const previous = await loadAnalytics(db, workspace, user.id, null, null);
            data.history = {
              campaigns: previous.campaigns.filter((c) => c.id !== campaignId),
              cohorts: previous.cohorts.filter((c) => c.campaign_id !== campaignId),
            };
            data.lessons = previous.lessons;
          }
          if (!campaignId) {
            const ids = data.campaigns.slice(0, 20).map((c) => c.id);
            const copies = await db<{ id: string; steps: Campaign['steps'] }[]>(
              `wrxs_campaigns?${scope}&id=in.(${ids.join(',')})&select=id,steps`,
            );
            for (const campaign of data.campaigns)
              campaign.steps = copies.find((c) => c.id === campaign.id)?.steps || null;
          }
          const model = config.aiModel || 'gpt-4.1-mini';
          const report = await analyzeCampaigns(
            config.aiKey,
            model,
            data,
            body.include_excerpts === true,
            request,
          );
          const evidenceScope = modelEvidence(data, body.include_excerpts === true).scope;
          const result = {
            report,
            model,
            basis: `${data.campaigns.length} campaigns; newest ${evidenceScope.campaigns_in_model} campaign breakdowns and ${evidenceScope.sent_revisions_in_model} sent revisions analyzed. ${body.include_excerpts === true ? 'Up to 20 redacted reply excerpts included.' : 'No raw reply excerpts shared.'} ${campaignId ? 'Prior campaign results and workspace lessons were included for comparison.' : ''}`,
          };
          await db(
            `wrxs_campaign_analyses?id=eq.${reportId}&created_by=eq.${user.id}`,
            json({ status: 'complete', result }, 'PATCH'),
          );
          return reply({ report: result });
        } catch {
          await db(
            `wrxs_campaign_analyses?id=eq.${reportId}&created_by=eq.${user.id}`,
            json({ status: 'failed' }, 'PATCH'),
          );
          throw new CampaignError('ai_provider_unavailable', 503);
        }
      }
      if (body.action === 'list') {
        const offset = Number.isInteger(body.offset) ? Math.max(0, Math.min(Number(body.offset), 100000)) : 0;
        const q =
          typeof body.q === 'string'
            ? body.q
                .replace(/[^\p{L}\p{N} _-]/gu, '')
                .slice(0, 80)
                .trim()
            : '';
        const status = ['draft', 'running', 'paused', 'completed', 'cancelled'].includes(String(body.status))
          ? String(body.status)
          : '';
        const campaigns = await db<Campaign[]>(
          `wrxs_campaigns?${scope}&deleted_at=is.null&archived_at=${body.archived === true ? 'not.is.null' : 'is.null'}${status ? `&status=eq.${status}` : ''}${q ? '&name=ilike.' + encodeURIComponent('*' + q + '*') : ''}&order=created_at.desc,id.desc&limit=51&offset=${offset}`,
        );
        return reply({
          enabled: config.enabled,
          campaigns: campaigns.slice(0, 50),
          has_more: campaigns.length > 50,
        });
      }
      if (body.action === 'config') {
        const [mailboxes, tags] = await Promise.all([
          db(`wrxs_mailboxes?user_id=eq.${user.id}&status=eq.connected&select=id,email,signature_html`),
          db(`crm_tags?workspace_id=eq.${workspace}&select=id,name&order=name`),
        ]);
        return reply({ enabled: config.enabled, mailboxes, tags });
      }
      if (body.action === 'contacts') {
        const q = typeof body.q === 'string' ? body.q.replace(/[^\p{L}\p{N}@ +_-]/gu, '').slice(0, 80) : '';
        const offset = Number.isInteger(body.offset) ? Math.max(0, Math.min(Number(body.offset), 100000)) : 0;
        const filter = q
          ? '&or=' + encodeURIComponent(`(first_name.ilike.*${q}*,last_name.ilike.*${q}*,email.ilike.*${q}*)`)
          : '';
        return reply({
          contacts: await db(
            `crm_contacts?workspace_id=eq.${workspace}&is_active=eq.true&email=not.is.null&select=id,first_name,last_name,email&order=last_name.asc.nullslast,id&limit=50&offset=${offset}${filter}`,
          ),
        });
      }
      if (body.action === 'create') {
        const kind = ['regular', 'ab', 'sequence'].includes(String(body.kind)) ? String(body.kind) : 'regular';
        const rows = await db<Campaign[]>('wrxs_campaigns', {
          ...json({
            workspace_id: workspace,
            created_by: user.id,
            name: 'New campaign',
            kind,
            steps: [
              {
                delay_days: 0,
                variants: Array.from({ length: kind === 'ab' ? 2 : 1 }, () => ({ subject: '', body: '' })),
              },
            ],
            ...(kind === 'sequence'
              ? createPipeline([{ delay_days: 0, variants: [{ subject: '', body: '' }] }])
              : {}),
          }),
          headers: { Prefer: 'return=representation' },
        });
        return reply({ campaign: rows[0] });
      }
      if (!uuid(body.id)) return reply({ error: 'invalid_campaign' }, 400);
      const rows = await db<Campaign[]>(
        `wrxs_campaigns?id=eq.${body.id}&${scope}&deleted_at=is.null&select=*`,
      );
      const campaign = rows[0];
      if (!campaign) return reply({ error: 'campaign_not_found' }, 404);
      if (['archive', 'restore', 'delete'].includes(String(body.action))) {
        await db(
          'rpc/wrxs_campaign_lifecycle',
          json({ p_id: campaign.id, p_workspace: workspace, p_user: user.id, p_action: body.action }),
        );
        return reply({ ok: true });
      }
      if (
        campaign.archived_at &&
        !['get', 'save_lesson', 'review_intent', 'save_outcome'].includes(String(body.action))
      )
        throw new CampaignError('campaign_archived');
      if (body.action === 'move_stage' || body.action === 'queue_stage_email') {
        if (
          !uuid(body.recipient_id) ||
          !uuid(body.stage_id) ||
          (body.expected_stage !== null && !uuid(body.expected_stage))
        )
          throw new CampaignError('invalid_pipeline');
        const rr = await db<{ id: string; pipeline_stage_id: string | null; status: string }[]>(
          `wrxs_campaign_recipients?id=eq.${body.recipient_id}&campaign_id=eq.${campaign.id}&select=id,pipeline_stage_id,status`,
        );
        if (!rr[0]) throw new CampaignError('invalid_recipient');
        if (rr[0].pipeline_stage_id !== body.expected_stage) throw new CampaignError('pipeline_stale');
        if (rr[0].status === 'needs_review') throw new CampaignError('pending_campaign_send');
        await db(
          'rpc/wrxs_campaign_move',
          json({
            p_campaign: campaign.id,
            p_user: user.id,
            p_recipient: body.recipient_id,
            p_expected: body.expected_stage,
            p_stage: body.stage_id,
            p_send: body.action === 'queue_stage_email',
          }),
        );
        return reply({ ok: true });
      }
      if (body.action === 'save_lesson') {
        const text = (key: string) =>
          typeof body[key] === 'string' ? (body[key] as string).trim().slice(0, 3000) : '';
        const hypothesis = text('hypothesis'),
          observation = text('observation'),
          next_test = text('next_test');
        if (!hypothesis || !next_test) throw new CampaignError('invalid_lesson');
        await db(
          'wrxs_campaign_lessons',
          json({ campaign_id: campaign.id, created_by: user.id, hypothesis, observation, next_test }),
        );
        return reply({ ok: true });
      }
      if (body.action === 'review_intent') {
        if (!uuid(body.feedback_id) || !intents.includes(body.intent as (typeof intents)[number]))
          throw new CampaignError('invalid_intent');
        const rows = await db<{ id: string }[]>(
          `wrxs_campaign_feedback?id=eq.${body.feedback_id}&campaign_id=eq.${campaign.id}&select=id`,
        );
        if (!rows[0]) throw new CampaignError('invalid_feedback');
        await db(
          `wrxs_campaign_feedback?id=eq.${rows[0].id}&campaign_id=eq.${campaign.id}`,
          json({ intent: body.intent, reviewed: true }, 'PATCH'),
        );
        await db('rpc/wrxs_pipeline_reply', json({ p_feedback: rows[0].id, p_reviewed: true }));
        return reply({ ok: true });
      }
      if (body.action === 'save_outcome') {
        if (
          !uuid(body.recipient_id) ||
          !['interested', 'meeting_booked', 'converted', 'not_interested', 'later', 'none'].includes(
            String(body.outcome),
          )
        )
          throw new CampaignError('invalid_outcome');
        const rr = await db<{ id: string; first_sent_at: string | null }[]>(
          `wrxs_campaign_recipients?id=eq.${body.recipient_id}&campaign_id=eq.${campaign.id}&select=id,first_sent_at`,
        );
        if (!rr[0]) throw new CampaignError('invalid_recipient');
        if (!rr[0].first_sent_at) throw new CampaignError('outcome_requires_send');
        await db(
          'rpc/wrxs_campaign_outcome',
          json({
            p_recipient: rr[0].id,
            p_outcome: body.outcome,
            p_note: typeof body.note === 'string' ? body.note.slice(0, 2000) : '',
          }),
        );
        return reply({ ok: true });
      }
      if (body.action === 'get') {
        const [recipients, deliveries] = await Promise.all([
          db(`wrxs_campaign_recipients?campaign_id=eq.${campaign.id}&select=${recipientFields}&order=email&limit=500`),
          db(
            `wrxs_campaign_deliveries?campaign_id=eq.${campaign.id}&select=id,recipient_id,step,status,error_code,created_at,accepted_at&order=created_at.desc&limit=5000`,
          ),
        ]);
        const pipeline_events = campaign.pipeline_stages
          ? await db(
              `wrxs_campaign_stage_events?campaign_id=eq.${campaign.id}&select=id,recipient_id,from_stage,to_stage,reason,created_at&order=created_at.desc&limit=100`,
            )
          : [];
        const report = await loadAnalytics(db, workspace, user.id, campaign.id, null);
        return reply({
          campaign,
          recipients,
          deliveries,
          pipeline_events,
          analytics_summary: report?.campaigns?.[0] || null,
        });
      }
      if (body.action === 'save') {
        if (!['draft', 'paused'].includes(campaign.status)) throw new CampaignError('pause_before_editing');
        const values = validateCampaign(body.campaign as Record<string, unknown>, true);
        for (const step of values.steps)
          for (const variant of step.variants)
            if (variant.body_html) {
              variant.body_html = cleanSignature(variant.body_html);
              variant.body = messageText(variant.body_html);
            }
        if (
          values.mailbox_id &&
          !(
            await db<unknown[]>(
              `wrxs_mailboxes?id=eq.${values.mailbox_id}&user_id=eq.${user.id}&status=eq.connected&select=id`,
            )
          )[0]
        )
          throw new CampaignError('mailbox_unavailable');
        const tagIds = [
          ...new Set([
            ...(values.after_send_add_tags || []),
            ...(values.after_send_remove_tags || []),
            ...(values.exclude_tag_ids || []),
          ]),
        ];
        if (tagIds.length) {
          const tags = await db<{ id: string }[]>(
            `crm_tags?workspace_id=eq.${workspace}&id=in.(${tagIds.join(',')})&select=id`,
          );
          if (tags.length !== tagIds.length) throw new CampaignError('invalid_campaign_tags');
        }
        const result = await db<{ campaign?: Campaign; error?: string }>(
          'rpc/wrxs_campaign_save',
          json({ p_id: campaign.id, p_workspace: workspace, p_user: user.id, p_values: values }),
        );
        if (result.error) throw new CampaignError(result.error);
        return reply(result);
      }
      if (body.action === 'add') {
        if (body.tag_id !== undefined && !uuid(body.tag_id)) throw new CampaignError('invalid_category');
        if (
          body.contact_ids !== undefined &&
          (!Array.isArray(body.contact_ids) || body.contact_ids.length > 500 || !body.contact_ids.every(uuid))
        )
          throw new CampaignError('invalid_contacts');
        const added = await db<number>(
          'rpc/wrxs_campaign_add',
          json({
            p_id: campaign.id,
            p_user: user.id,
            p_contacts: body.contact_ids || null,
            p_tag: body.tag_id || null,
          }),
        );
        return reply({ added });
      }
      if (body.action === 'remove') {
        if (campaign.status !== 'draft' || !uuid(body.recipient_id)) throw new CampaignError('edit_draft_only');
        await db(`wrxs_campaign_recipients?id=eq.${body.recipient_id}&campaign_id=eq.${campaign.id}`, {
          method: 'DELETE',
        });
        return reply({ removed: true });
      }
      if (['launch', 'pause', 'resume', 'cancel'].includes(String(body.action))) {
        if ((body.action === 'launch' || body.action === 'resume') && !config.enabled)
          throw new CampaignError('sending_not_ready', 503);
        if (body.action === 'launch' || body.action === 'resume') {
          if (campaign.error_code === 'tag_deleted_review_settings')
            throw new CampaignError('tag_deleted_review_settings');
          validateCampaign(campaign as unknown as Record<string, unknown>);
        }
        await db(
          'rpc/wrxs_campaign_control',
          json({ p_id: campaign.id, p_user: user.id, p_action: body.action }),
        );
        return reply({ ok: true });
      }
      if (body.action === 'stop' || body.action === 'review') {
        if (!uuid(body.recipient_id)) throw new CampaignError('invalid_recipient');
        const rr = await db<{ id: string; status: string; step: number }[]>(
          `wrxs_campaign_recipients?id=eq.${body.recipient_id}&campaign_id=eq.${campaign.id}&select=id,status,step`,
        );
        if (!rr[0]) throw new CampaignError('invalid_recipient');
        if (body.action === 'stop') {
          await db(`wrxs_campaign_recipients?id=eq.${rr[0].id}`, json({ status: 'stopped' }, 'PATCH'));
          return reply({ ok: true });
        }
        if (body.resolution === 'sent') {
          const dd = await db<{ id: string }[]>(
            `wrxs_campaign_deliveries?recipient_id=eq.${rr[0].id}&status=eq.unknown&select=id`,
          );
          if (!dd[0]) throw new CampaignError('nothing_to_review');
          await db('rpc/wrxs_campaign_finish', json({ p_delivery: dd[0].id, p_status: 'accepted' }));
        } else if (body.resolution === 'retry_rejected') {
          const dd = await db<{ id: string }[]>(
            `wrxs_campaign_deliveries?recipient_id=eq.${rr[0].id}&status=eq.failed&select=id`,
          );
          if (!dd[0]) throw new CampaignError('unknown_send_cannot_retry');
          await db(`wrxs_campaign_deliveries?id=eq.${dd[0].id}&status=eq.failed`, { method: 'DELETE' });
          await db(
            `wrxs_campaign_recipients?id=eq.${rr[0].id}&status=eq.needs_review`,
            json({ status: 'active', error_code: null, next_at: new Date().toISOString() }, 'PATCH'),
          );
        } else if (body.resolution === 'resume_auto_reply' && rr[0].status === 'auto_reply') {
          await db(
            `wrxs_campaign_recipients?id=eq.${rr[0].id}&status=eq.auto_reply`,
            json(
              {
                status: campaign.pipeline_stages
                  ? 'parked'
                  : rr[0].step < campaign.steps.length
                    ? 'active'
                    : 'completed',
                next_at: new Date().toISOString(),
              },
              'PATCH',
            ),
          );
          if (campaign.pipeline_stages)
            await db(
              'rpc/wrxs_pipeline_queue',
              json({ p_campaign: campaign.id, p_recipient: rr[0].id, p_force: false }),
            );
        } else throw new CampaignError('invalid_resolution');
        return reply({ ok: true });
      }
      throw new CampaignError('invalid_action');
    } catch (error) {
      if (error instanceof CampaignError) return reply({ error: error.code }, error.status);
      return reply({ error: 'campaign_request_failed' }, 503);
    }
  };
}
