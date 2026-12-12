import PipelineBoard, { PipelineSettings, EmailRouting } from './PipelineBoard';
import MessageEditor from './MessageEditor';
import type { AnalyticsCampaign } from '../../../../supabase/functions/_shared/campaign-analytics-types';
import DOMPurify from 'dompurify';
import { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { Plus, Send, ArrowLeft, Trash2, Eye, RefreshCw, Archive, RotateCcw } from 'lucide-react';
import { useWorkspace } from '../../../contexts/WorkspaceContext';
import { useAuth } from '../../../contexts/AuthContext';
import {
  campaignRequest,
  type Campaign,
  type CampaignKind,
  type CampaignRecipient,
  type Delivery,
  type Step,
} from '../../../lib/campaigns';
import { render } from '../../../../supabase/functions/_shared/campaign-data';
type Config = {
  enabled: boolean;
  mailboxes: { id: string; email: string; signature_html?: string }[];
  tags: { id: string; name: string }[];
};
type Detail = {
  pipeline_events?: import('../../../lib/campaigns').PipelineEvent[];
  analytics_summary?: AnalyticsCampaign | null;
  campaign: Campaign;
  recipients: CampaignRecipient[];
  deliveries: Delivery[];
};
const field = 'w-full rounded-xl border border-gray-300 bg-white px-3 py-2 text-sm disabled:bg-gray-50';
const button = 'rounded-xl border border-gray-300 px-4 py-2 text-sm font-medium disabled:opacity-40';
const primary = 'rounded-xl bg-gray-950 px-4 py-2 text-sm font-medium text-white disabled:opacity-40';
const labels: Record<string, string> = { regular: 'Regular', ab: 'A/B test', sequence: 'Multistage' };
function LaunchDialog({
  campaign,
  count,
  sender,
  onClose,
  onLaunch,
  busy,
  error,
}: {
  campaign: Campaign;
  count: number;
  sender: string;
  onClose: () => void;
  onLaunch: () => void;
  busy: boolean;
  error: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    dialog.current?.showModal();
  }, []);
  return (
    <dialog
      ref={dialog}
      onCancel={(event) => {
        event.preventDefault();
        if (!busy) onClose();
      }}
      className="w-[calc(100%-2rem)] max-w-lg rounded-2xl border p-6 backdrop:bg-black/40"
    >
      <h2 className="text-xl font-semibold">Launch {campaign.name}?</h2>
      <dl className="mt-5 space-y-3 text-sm">
        <div>
          <dt className="text-gray-500">From</dt>
          <dd className="font-medium">{sender}</dd>
        </div>
        <div>
          <dt className="text-gray-500">Audience</dt>
          <dd>
            {count} recipients · {campaign.steps.length} stage
            {campaign.steps.length === 1 ? '' : 's'} · {labels[campaign.kind]}
          </dd>
        </div>
        <div>
          <dt className="text-gray-500">Schedule</dt>
          <dd>
            {new Date(campaign.start_at).toLocaleString()} or the next sending window, {campaign.window_start}:00–
            {campaign.window_end}:00 in {campaign.time_zone}
          </dd>
        </div>
        <div>
          <dt className="text-gray-500">Pacing</dt>
          <dd>
            Up to {campaign.daily_limit}/day, at least {campaign.interval_minutes} minutes apart
          </dd>
        </div>
      </dl>
      <p className="mt-4 text-sm text-gray-600">
        Launching authorises WRXS to send these messages through your connected mailbox. Replies, bounces and
        unsubscribes stop follow-ups.
      </p>
      {error && (
        <p role="alert" className="mt-4 text-sm text-red-700">
          {error}
        </p>
      )}
      <div className="mt-6 flex justify-end gap-3">
        <button className={button} disabled={busy} onClick={onClose}>
          Cancel
        </button>
        <button className={primary} disabled={busy} onClick={onLaunch}>
          {busy ? 'Launching…' : 'Launch campaign'}
        </button>
      </div>
    </dialog>
  );
}
function Editor({
  workspace,
  id,
  config,
  onBack,
}: {
  workspace: string;
  id: string;
  config: Config;
  onBack: () => void;
}) {
  const [detail, setDetail] = useState<Detail | null>(null),
    [draft, setDraft] = useState<Campaign | null>(null),
    [busy, setBusy] = useState(''),
    [error, setError] = useState(''),
    [notice, setNotice] = useState(''),
    [launch, setLaunch] = useState(false),
    [preview, setPreview] = useState(false),
    [previewVariant, setPreviewVariant] = useState(0),
    [revision, setRevision] = useState(0);
  const [contacts, setContacts] = useState<{ id: string; first_name: string; last_name: string; email: string }[]>([]),
    [query, setQuery] = useState(''),
    [offset, setOffset] = useState(0),
    [selected, setSelected] = useState<Set<string>>(new Set()),
    [tag, setTag] = useState('');
  useEffect(() => {
    let cancelled = false;
    campaignRequest<Detail>(workspace, { action: 'get', id })
      .then((value) => {
        if (!cancelled) {
          setDetail(value);
          setDraft(value.campaign);
        }
      })
      .catch((cause) => {
        if (!cancelled) setError(cause.message);
      });
    return () => {
      cancelled = true;
    };
  }, [workspace, id, revision]);
  const audienceStatus = detail?.campaign.status,
    audienceArchived = detail?.campaign.archived_at;
  useEffect(() => {
    if (!audienceStatus || !['draft', 'running', 'paused'].includes(audienceStatus) || audienceArchived)
      return;
    let cancelled = false;
    const timer = window.setTimeout(() => {
      campaignRequest<{ contacts: typeof contacts }>(workspace, { action: 'contacts', q: query, offset })
        .then((value) => {
          if (!cancelled) setContacts(value.contacts);
        })
        .catch((cause) => {
          if (!cancelled) setError(cause.message);
        });
    }, 200);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [workspace, query, offset, audienceStatus, audienceArchived]);
  async function act(action: string, extra: Record<string, unknown> = {}) {
    if (!draft || busy) return;
    setBusy(action);
    setError('');
    setNotice('');
    try {
      if (
        action === 'save' ||
        action === 'launch' ||
        (action === 'add' && draft.status !== 'running') ||
        action === 'resume'
      )
        await campaignRequest(workspace, {
          action: 'save',
          id,
          campaign: draft,
        });
      if (action !== 'save') await campaignRequest(workspace, { action, id, ...extra });
      setLaunch(false);
      setSelected(new Set());
      setRevision((v) => v + 1);
      setNotice(
        action === 'save'
          ? draft.status === 'paused'
            ? 'Changes saved. The campaign remains paused.'
            : 'Draft saved.'
          : action === 'launch'
            ? 'Campaign launched. The scheduler will send within its sending window.'
            : action === 'add'
              ? 'Eligible contacts added. Previously sent/tagged, duplicate, inactive and suppressed addresses are excluded.'
              : 'Campaign updated.',
      );
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Request failed.');
    } finally {
      setBusy('');
    }
  }
  if (!draft || !detail)
    return (
      <div className="p-6">
        {error || 'Loading campaign…'}
        <button onClick={onBack} className={`${button} ml-3`}>
          Back
        </button>
      </div>
    );
  const c = draft,
    editable = ['draft', 'paused'].includes(detail.campaign.status) && !detail.campaign.archived_at,
    draftAudience = detail.campaign.status === 'draft' && !detail.campaign.archived_at,
    canAddAudience =
      ['draft', 'running', 'paused'].includes(detail.campaign.status) && !detail.campaign.archived_at,
    recipients = detail.recipients,
    deliveries = detail.deliveries;
  const update = (values: Partial<Campaign>) => setDraft({ ...c, ...values });
  const updateStep = (index: number, step: Step) =>
    update({ steps: c.steps.map((value, i) => (i === index ? step : value)) });
  const sample = recipients[0]?.data || {
    first_name: 'Alex',
    last_name: 'Example',
    name: 'Alex Example',
    company: 'Example company',
    email: 'recipient@example.com',
  };
  const signature = config.mailboxes.find((m) => m.id === c.mailbox_id)?.signature_html || '';
  const sender = config.mailboxes.find((m) => m.id === c.mailbox_id)?.email || 'Mailbox not connected';
  const accepted = deliveries.filter((d) => d.status === 'accepted').length;
  const stats = (variant: number) => {
    const rr = recipients.filter((r) => r.variant === variant);
    return {
      audience: rr.length,
      accepted: rr.filter((r) => r.first_sent_at).length,
      replies:
        detail.analytics_summary?.variants.find((v) => v.variant === variant)?.replied ??
        rr.filter((r) => r.status === 'replied').length,
      bounces: rr.filter((r) => r.status === 'bounced').length,
    };
  };
  return (
    <div className={`mx-auto pb-10 ${c.pipeline_stages ? 'max-w-[1600px]' : 'max-w-6xl'}`}>
      <button onClick={onBack} className="mb-4 inline-flex items-center gap-2 text-sm text-gray-600">
        <ArrowLeft size={16} />
        All campaigns
      </button>
      <div className="mb-6 flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-3xl font-semibold">{c.name}</h1>
          <p className="mt-2 text-sm text-gray-500">
            {labels[c.kind]} · <span className="capitalize">{detail.campaign.status}</span> · {sender}
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Link className={button} to={`/crm/analytics?campaign=${id}`}>
            Analytics
          </Link>
          <button className={button} disabled={Boolean(busy)} onClick={() => setRevision((v) => v + 1)}>
            <RefreshCw size={16} />
            <span className="sr-only">Refresh campaign</span>
          </button>
          <button className={button} onClick={() => setPreview((v) => !v)}>
            <span className="inline-flex items-center gap-2">
              <Eye size={16} />
              Preview
            </span>
          </button>
          {editable ? (
            <>
              <button className={button} disabled={Boolean(busy)} onClick={() => void act('save')}>
                {draftAudience ? 'Save draft' : 'Save changes'}
              </button>
              <button
                className={primary}
                disabled={
                  Boolean(busy) ||
                  !config.enabled ||
                  !recipients.length ||
                  !c.mailbox_id ||
                  c.sender_details.trim().length < 10
                }
                onClick={() => (draftAudience ? setLaunch(true) : void act('resume'))}
              >
                {draftAudience ? 'Review launch' : 'Resume'}
              </button>
              {!draftAudience && (
                <button className={button} disabled={Boolean(busy)} onClick={() => void act('cancel')}>
                  Cancel campaign
                </button>
              )}
            </>
          ) : (
            <>
              {detail.campaign.status === 'running' && (
                <button className={button} disabled={Boolean(busy)} onClick={() => void act('pause')}>
                  Pause
                </button>
              )}
              {detail.campaign.status === 'paused' && !detail.campaign.archived_at && (
                <button
                  className={primary}
                  disabled={Boolean(busy) || !config.enabled}
                  onClick={() => void act('resume')}
                >
                  Resume
                </button>
              )}
              {!detail.campaign.archived_at && ['paused', 'running'].includes(detail.campaign.status) && (
                <button className={button} disabled={Boolean(busy)} onClick={() => void act('cancel')}>
                  Cancel campaign
                </button>
              )}
            </>
          )}
        </div>
      </div>
      {detail.campaign.archived_at && (
        <p className="mb-4 rounded-xl bg-gray-100 p-4 text-sm text-gray-700">
          Archived campaign. Restore it from the Archived list to edit or resume it. Restoring does not start
          sending.
        </p>
      )}
      {detail.campaign.status === 'running' && (
        <p className="mb-4 rounded-xl bg-blue-50 p-4 text-sm text-blue-900">
          Pause this campaign to edit messages, tags or sending settings.
        </p>
      )}
      {detail.campaign.status === 'paused' && !detail.campaign.archived_at && (
        <p className="mb-4 rounded-xl bg-blue-50 p-4 text-sm text-blue-900">
          You can edit messages, tags and sending settings. Save changes keeps the campaign paused; Resume
          saves and starts sending again. Changes affect future sends; earlier emails, tags and Interactions
          stay as recorded. The mailbox, stages and existing A/B assignments stay fixed. New Leads can be
          added in Audience.
        </p>
      )}
      {!config.enabled && (
        <p className="mb-4 rounded-xl bg-amber-50 p-4 text-sm text-amber-800">
          Campaign editing is available. Scheduled sending is awaiting activation.
        </p>
      )}
      {detail.campaign.error_code && (
        <p className="mb-4 rounded-xl bg-amber-50 p-4 text-sm text-amber-800">
          Sending needs attention:{' '}
          {detail.campaign.error_code === 'tag_deleted_review_settings'
            ? 'A tag used by this campaign was deleted. Review the tag settings and save before resuming.'
            : detail.campaign.error_code.replace(/_/g, ' ')}
          . Check the recipient details below before resuming.
        </p>
      )}
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
        {[
          ['Recipients', recipients.length],
          ['Accepted by Microsoft', accepted],
          [
            'Attributed replies',
            detail.analytics_summary?.metrics.replied ??
              recipients.filter((r) => r.status === 'replied').length,
          ],
          [
            'Stopped / unsubscribed',
            recipients.filter((r) => ['stopped', 'unsubscribed', 'bounced'].includes(r.status)).length,
          ],
        ].map(([label, n]) => (
          <div key={label} className="rounded-2xl border bg-white p-4">
            <p className="text-xs text-gray-500">{label}</p>
            <p className="mt-2 text-2xl font-semibold">{n}</p>
          </div>
        ))}
      </div>
      <p className="mb-5 text-xs text-gray-500">
        Acceptance is not confirmed delivery. Reply counts exclude detected automatic replies. Refresh to see the latest
        results.
      </p>
      {c.kind === 'ab' && (
        <section className="mb-5 grid gap-3 sm:grid-cols-2">
          {[0, 1].map((v) => {
            const s = stats(v);
            return (
              <div key={v} className="rounded-2xl border bg-white p-4">
                <h2 className="font-semibold">Variant {v === 0 ? 'A' : 'B'}</h2>
                <p className="mt-2 text-sm text-gray-600">
                  {s.audience} recipients · {s.accepted} accepted · {s.replies} replies · {s.bounces} bounces
                </p>
                <p className="mt-1 text-xs text-gray-500">
                  Random balanced allocation is fixed at launch. Compare results before choosing a winner.
                </p>
              </div>
            );
          })}
        </section>
      )}
      {c.pipeline_stages && (
        <PipelineBoard
          campaign={c}
          events={detail.pipeline_events || []}
          recipients={recipients}
          deliveries={deliveries}
          disabled={
            Boolean(busy) ||
            Boolean(c.archived_at) ||
            !['draft', 'running', 'paused', 'completed'].includes(detail.campaign.status) ||
            JSON.stringify([c.pipeline_stages, c.steps, c.initial_stage_id]) !==
              JSON.stringify([
                detail.campaign.pipeline_stages,
                detail.campaign.steps,
                detail.campaign.initial_stage_id,
              ])
          }
          onMove={(recipient, stage, send) =>
            void act(send ? 'queue_stage_email' : 'move_stage', {
              recipient_id: recipient.id,
              expected_stage: recipient.pipeline_stage_id || null,
              stage_id: stage,
            })
          }
        />
      )}
      <PipelineSettings campaign={c} disabled={!editable || Boolean(busy)} onChange={update} />
      <fieldset disabled={!editable || Boolean(busy)} className="rounded-2xl border bg-white p-5">
        <legend className="px-2 font-semibold">Campaign settings</legend>
        <div className="mb-5 space-y-3">
          <label className="block text-sm font-medium">
            Experiment / audience brief
            <textarea
              maxLength={3000}
              rows={3}
              value={c.experiment_brief || ''}
              onChange={(event) => update({ experiment_brief: event.target.value })}
              placeholder="Who is this for? What are you testing, and what outcome would count as success?"
              className={`${field} mt-2`}
            />
          </label>
          <div className="flex flex-wrap gap-4 text-sm">
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={c.track_opens !== false}
                onChange={(event) => update({ track_opens: event.target.checked })}
              />
              Record opens (privacy-proxy affected)
            </label>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={c.track_clicks !== false}
                onChange={(event) => update({ track_clicks: event.target.checked })}
              />
              Record link clicks (scanner affected)
            </label>
          </div>
          <p className="text-xs text-gray-500">
            Tracking applies to future sends and can be changed while paused. Analytics preserves each sent
            revision. No tracking IP addresses are stored.
          </p>
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="text-sm font-medium">
            Campaign name
            <input
              value={c.name}
              maxLength={120}
              onChange={(event) => update({ name: event.target.value })}
              className={`${field} mt-2`}
            />
          </label>
          <label className="text-sm font-medium">
            Send from
            <select
              value={c.mailbox_id || ''}
              disabled={!draftAudience}
              onChange={(event) => update({ mailbox_id: event.target.value || null })}
              className={`${field} mt-2`}
            >
              <option value="">Choose your connected mailbox</option>
              {config.mailboxes.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.email}
                </option>
              ))}
            </select>
          </label>
          <label className="text-sm font-medium">
            Start at (your local time)
            <input
              type="datetime-local"
              value={new Date(new Date(c.start_at).getTime() - new Date(c.start_at).getTimezoneOffset() * 60000)
                .toISOString()
                .slice(0, 16)}
              onChange={(event) => {
                if (event.target.value) update({ start_at: new Date(event.target.value).toISOString() });
              }}
              className={`${field} mt-2`}
            />
          </label>
          <label className="text-sm font-medium">
            Sending-window time zone
            <input
              value={c.time_zone}
              onChange={(event) => update({ time_zone: event.target.value })}
              className={`${field} mt-2`}
              placeholder="Europe/Vienna"
            />
          </label>
          <div className="grid grid-cols-2 gap-3">
            <label className="text-sm font-medium">
              From hour
              <input
                type="number"
                min={0}
                max={23}
                value={c.window_start}
                onChange={(event) => update({ window_start: Number(event.target.value) })}
                className={`${field} mt-2`}
              />
            </label>
            <label className="text-sm font-medium">
              Until hour
              <input
                type="number"
                min={1}
                max={24}
                value={c.window_end}
                onChange={(event) => update({ window_end: Number(event.target.value) })}
                className={`${field} mt-2`}
              />
            </label>
          </div>
          <div className="grid grid-cols-2 gap-3">
            <label className="text-sm font-medium">
              Daily mailbox cap
              <input
                type="number"
                min={1}
                max={100}
                value={c.daily_limit}
                onChange={(event) => update({ daily_limit: Number(event.target.value) })}
                className={`${field} mt-2`}
              />
            </label>
            <label className="text-sm font-medium">
              Minutes apart
              <input
                type="number"
                min={2}
                max={1440}
                value={c.interval_minutes}
                onChange={(event) => update({ interval_minutes: Number(event.target.value) })}
                className={`${field} mt-2`}
              />
            </label>
          </div>
          <div className="sm:col-span-2">
            <p className="text-sm font-medium">Sending days</p>
            <div className="mt-2 flex flex-wrap gap-3">
              {['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((day, i) => (
                <label key={day} className="flex items-center gap-1 text-sm">
                  <input
                    type="checkbox"
                    checked={c.weekdays.includes(i)}
                    onChange={(event) =>
                      update({
                        weekdays: event.target.checked ? [...c.weekdays, i] : c.weekdays.filter((v) => v !== i),
                      })
                    }
                  />
                  {day}
                </label>
              ))}
            </div>
            <p className="mt-3 text-xs leading-5 text-gray-500">
              The strictest running campaign cap applies across this mailbox; the day resets at 00:00 UTC. Microsoft
              sending limits also apply.{' '}
              <Link to="/settings/mail" className="text-blue-700">
                Connect a mailbox and edit its signature in Mail settings.
              </Link>
            </p>
          </div>
          <label className="text-sm font-medium sm:col-span-2">
            Sender identity and postal address
            <textarea
              value={c.sender_details}
              onChange={(event) => update({ sender_details: event.target.value })}
              maxLength={1000}
              rows={3}
              className={`${field} mt-2`}
              placeholder="Your company / name and postal address"
            />
            <span className="mt-1 block text-xs font-normal text-gray-500">
              Included in every message with an unsubscribe link.
            </span>
          </label>
        </div>
      </fieldset>
      <fieldset disabled={!editable || Boolean(busy)} className="mt-5 rounded-2xl border bg-white p-5">
        <legend className="px-2 font-semibold">After sending and duplicate protection</legend>
        <p className="text-sm text-gray-600">
          After Microsoft accepts the first email, record it in the lead’s Interactions and apply these tag
          changes. Failed or uncertain sends keep their tags unchanged. Multistage follow-ups continue
          normally.
        </p>
        <div className="mt-4 grid gap-4 md:grid-cols-3">
          {(
            [
              ['after_send_add_tags', 'Add tags after sending'],
              ['after_send_remove_tags', 'Remove tags after sending'],
              ['exclude_tag_ids', 'Also exclude leads with these tags'],
            ] as const
          ).map(([key, label]) => (
            <CampaignTagPicker
              key={key}
              label={label}
              tags={config.tags}
              selected={c[key] || []}
              onChange={(ids) => update({ [key]: ids })}
            />
          ))}
        </div>
        <p className="mt-4 rounded-xl bg-blue-50 p-3 text-xs leading-5 text-blue-900">
          Tags added after sending also prevent repeat sends across campaigns in this workspace. Use the same
          sent tag on every related campaign, for example “CES Campaign sent”. Protection is checked when
          adding recipients and again before sending, by email address. New leads must be added to a draft
          campaign; tag lists are not continuously imported.
        </p>
      </fieldset>
      <section className="mt-5 rounded-2xl border bg-white p-5">
        <h2 className="font-semibold">
          {c.pipeline_stages ? 'Campaign emails' : c.kind === 'sequence' ? 'Stages' : 'Message'}
        </h2>
        <p className="mt-2 text-xs text-gray-500">
          Personalisation: {'{{first_name}}'}, {'{{last_name}}'}, {'{{name}}'}, {'{{company}}'}, {'{{email}}'}. Missing
          values become empty text; check your preview. The message text is combined with your mailbox’s rich-text
          signature.
        </p>
        <fieldset disabled={!editable || Boolean(busy)} className="mt-4 space-y-5">
          {c.steps.map((step, i) => (
            <div key={i} className="rounded-xl border bg-gray-50 p-4">
              <div className="mb-3 flex items-center justify-between gap-3">
                <h3 className="text-sm font-semibold">
                  {c.pipeline_stages
                    ? step.name || `Email ${i + 1}`
                    : i === 0
                      ? 'Initial email'
                      : `Stage ${i + 1}`}
                </h3>
                {c.pipeline_stages && draftAudience && i > 0 && (
                  <button
                    type="button"
                    disabled={Boolean(busy)}
                    onClick={() => update({ steps: c.steps.filter((_, index) => index !== i) })}
                    className="text-xs text-red-700"
                  >
                    Remove email
                  </button>
                )}
                {i > 0 && !c.pipeline_stages && (
                  <div className="flex items-center gap-2 text-sm">
                    <label>
                      Wait{' '}
                      <input
                        aria-label={`Stage ${i + 1} delay days`}
                        type="number"
                        min={1}
                        max={90}
                        value={step.delay_days}
                        onChange={(event) => updateStep(i, { ...step, delay_days: Number(event.target.value) })}
                        className="w-16 rounded-lg border px-2 py-1"
                      />{' '}
                      days after the previous email
                    </label>
                    <button
                      disabled={!draftAudience}
                      aria-label={`Remove stage ${i + 1}`}
                      onClick={() => update({ steps: c.steps.filter((_, index) => index !== i) })}
                    >
                      <Trash2 size={16} />
                    </button>
                  </div>
                )}
              </div>
              <EmailRouting
                campaign={c}
                step={step}
                index={i}
                disabled={!editable || Boolean(busy)}
                onChange={(value) => updateStep(i, value)}
              />
              <div className={`grid gap-4 ${step.variants.length > 1 ? 'md:grid-cols-2' : ''}`}>
                {step.variants.map((variant, v) => (
                  <div key={v}>
                    {step.variants.length > 1 && (
                      <p className="mb-2 text-sm font-medium">Variant {v === 0 ? 'A' : 'B'}</p>
                    )}
                    <label className="text-sm font-medium">
                      Subject
                      <input
                        value={variant.subject}
                        maxLength={200}
                        onChange={(event) =>
                          updateStep(i, {
                            ...step,
                            variants: step.variants.map((old, j) =>
                              j === v ? { ...old, subject: event.target.value } : old,
                            ),
                          })
                        }
                        className={`${field} mt-2`}
                      />
                    </label>
                    <MessageEditor
                      label={`Message stage ${i + 1} variant ${v === 0 ? 'A' : 'B'}`}
                      body={variant.body}
                      html={variant.body_html}
                      disabled={!editable || Boolean(busy)}
                      onChange={(body, body_html) =>
                        updateStep(i, {
                          ...step,
                          variants: step.variants.map((old, j) =>
                            j === v ? { ...old, body, body_html } : old,
                          ),
                        })
                      }
                    />
                  </div>
                ))}
              </div>
            </div>
          ))}
        </fieldset>
        {editable && c.kind === 'sequence' && (draftAudience || Boolean(c.pipeline_stages)) && (
          <button
            className={`${button} mt-4`}
            disabled={Boolean(busy) || c.steps.length >= 10}
            onClick={() =>
              update({
                steps: [
                  ...c.steps,
                  {
                    delay_days: c.pipeline_stages ? 0 : 3,
                    variants: [{ subject: '', body: '' }],
                    ...(c.pipeline_stages
                      ? {
                          id: crypto.randomUUID(),
                          name: `Email ${c.steps.length + 1}`,
                          start_stage_ids: [],
                          sent_stage_id: '',
                        }
                      : {}),
                  },
                ],
              })
            }
          >
            {c.pipeline_stages ? 'Add email' : 'Add follow-up stage'}
          </button>
        )}
      </section>
      {preview && (
        <section className="mt-5 rounded-2xl border border-blue-100 bg-blue-50 p-5">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <h2 className="font-semibold">Message preview</h2>
            {c.kind === 'ab' && (
              <select
                aria-label="Preview variant"
                value={previewVariant}
                onChange={(event) => setPreviewVariant(Number(event.target.value))}
                className="rounded-lg border p-2"
              >
                <option value={0}>Variant A</option>
                <option value={1}>Variant B</option>
              </select>
            )}
          </div>
          {c.steps.map((step, i) => {
            const v = step.variants[c.kind === 'ab' ? previewVariant : 0];
            return (
              <div key={i} className="mt-4 rounded-xl border bg-white p-4">
                <p className="text-xs text-gray-500">
                  {c.pipeline_stages ? step.name || `Email ${i + 1}` : `Stage ${i + 1}`} · To: {sample.email}
                </p>
                <h3 className="mt-3 font-semibold">{render(v.subject, sample) || '(Subject)'}</h3>
                {v.body_html ? (
                  <div
                    className="mt-3 whitespace-pre-wrap break-words text-sm leading-6 [&_a]:text-blue-700 [&_a]:underline"
                    dangerouslySetInnerHTML={{
                      __html: DOMPurify.sanitize(
                        render(
                          v.body_html,
                          Object.fromEntries(
                            Object.entries(sample).map(([key, value]) => [
                              key,
                              String(value).replace(
                                /[&<>"']/g,
                                (c) =>
                                  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[
                                    c
                                  ]!,
                              ),
                            ]),
                          ),
                        ),
                      ),
                    }}
                  />
                ) : (
                  <pre className="mt-3 whitespace-pre-wrap break-words font-sans text-sm leading-6">
                    {render(v.body, sample) || '(Message)'}
                  </pre>
                )}
                {signature && (
                  <div
                    className="mt-4 text-sm [&_img]:max-w-full [&_ul]:list-disc [&_ul]:pl-5"
                    dangerouslySetInnerHTML={{ __html: DOMPurify.sanitize(signature) }}
                  />
                )}
                <pre className="mt-4 whitespace-pre-wrap font-sans text-sm leading-6">
                  {c.sender_details}
                  {'\n\n'}Unsubscribe: [personal unsubscribe link]
                </pre>
              </div>
            );
          })}
        </section>
      )}
      <section className="mt-5 rounded-2xl border bg-white p-5">
        <h2 className="font-semibold">Audience</h2>
        {canAddAudience && (
          <>
            <div className="mt-4 flex flex-wrap gap-3">
              <select
                aria-label="Audience category"
                value={tag}
                onChange={(event) => setTag(event.target.value)}
                className="min-w-0 flex-1 rounded-xl border px-3 py-2 text-sm"
              >
                <option value="">Choose a list / category (Lead tag)</option>
                {config.tags.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
              <button
                className={button}
                disabled={!tag || Boolean(busy)}
                onClick={() => void act('add', { tag_id: tag })}
              >
                Add category to audience
              </button>
            </div>
            <p className="mt-2 text-xs text-gray-500">
              Add active Leads with an email, up to 500 total campaign recipients. New additions start with
              the first email and follow the existing sending window, spacing and mailbox cap. Existing
              recipients and sent-tag exclusions are preserved.
            </p>
            <details className="mt-4">
              <summary className="cursor-pointer text-sm font-medium">Choose individual Leads</summary>
              <input
                aria-label="Search Leads for campaign"
                value={query}
                onChange={(event) => {
                  setQuery(event.target.value);
                  setOffset(0);
                  setSelected(new Set());
                }}
                placeholder="Search name or email"
                className={`${field} mt-3`}
              />
              <ul className="mt-3 max-h-64 divide-y overflow-y-auto rounded-xl border">
                {contacts.map((contact) => (
                  <li key={contact.id} className="p-3 text-sm">
                    <label className="flex items-start gap-2">
                      <input
                        type="checkbox"
                        checked={selected.has(contact.id)}
                        onChange={(event) =>
                          setSelected((current) => {
                            const n = new Set(current);
                            if (event.target.checked) n.add(contact.id);
                            else n.delete(contact.id);
                            return n;
                          })
                        }
                      />
                      <span>
                        {[contact.first_name, contact.last_name].filter(Boolean).join(' ')}
                        <span className="ml-2 break-all text-gray-500">{contact.email}</span>
                      </span>
                    </label>
                  </li>
                ))}
              </ul>
              <div className="mt-3 flex flex-wrap gap-2">
                <button
                  className={button}
                  disabled={!selected.size || Boolean(busy)}
                  onClick={() => void act('add', { contact_ids: [...selected] })}
                >
                  Add selected ({selected.size})
                </button>
                <button className={button} disabled={!offset} onClick={() => setOffset((v) => Math.max(0, v - 50))}>
                  Previous
                </button>
                <button className={button} disabled={contacts.length < 50} onClick={() => setOffset((v) => v + 50)}>
                  Next
                </button>
              </div>
            </details>
          </>
        )}
        <ul className="mt-5 divide-y border-t">
          {recipients.map((r) => {
            const rejected = deliveries.some((d) => d.recipient_id === r.id && d.status === 'failed'),
              unknown = deliveries.some((d) => d.recipient_id === r.id && d.status === 'unknown');
            return (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                <div className="min-w-0 text-sm">
                  <p className="break-all font-medium">{r.email}</p>
                  <p className="mt-1 text-xs text-gray-500">
                    {r.status.replace(/_/g, ' ')} ·{' '}
                    {c.pipeline_stages
                      ? c.pipeline_stages.find((s) => s.id === r.pipeline_stage_id)?.name || 'Not placed'
                      : `Stage ${Math.min(r.step + 1, c.steps.length)}`}
                    {c.kind === 'ab' ? ` · Variant ${r.variant === 0 ? 'A' : 'B'}` : ''}
                    {r.error_code ? ` · ${r.error_code.replace(/_/g, ' ')}` : ''}
                  </p>
                </div>
                <div className={detail.campaign.archived_at ? 'hidden' : 'flex flex-wrap gap-3 text-xs text-blue-700'}>
                  {draftAudience ? (
                    <button
                      disabled={Boolean(busy)}
                      onClick={() => void act('remove', { recipient_id: r.id })}
                    >
                      Remove
                    </button>
                  ) : (
                    <>
                      {r.status === 'needs_review' && unknown && (
                        <button
                          disabled={Boolean(busy)}
                          onClick={() => void act('review', { recipient_id: r.id, resolution: 'sent' })}
                        >
                          Mark as sent after checking Sent Items
                        </button>
                      )}
                      {r.status === 'needs_review' && rejected && (
                        <button
                          disabled={Boolean(busy)}
                          onClick={() => void act('review', { recipient_id: r.id, resolution: 'retry_rejected' })}
                        >
                          Retry rejected send
                        </button>
                      )}
                      {r.status === 'auto_reply' && r.step < c.steps.length && (
                        <button
                          disabled={Boolean(busy)}
                          onClick={() => void act('review', { recipient_id: r.id, resolution: 'resume_auto_reply' })}
                        >
                          Resume after automatic reply
                        </button>
                      )}
                      {['active', 'needs_review', 'auto_reply'].includes(r.status) && (
                        <button disabled={Boolean(busy)} onClick={() => void act('stop', { recipient_id: r.id })}>
                          Stop recipient
                        </button>
                      )}
                    </>
                  )}
                </div>
              </li>
            );
          })}
        </ul>
        {!recipients.length && (
          <p className="mt-4 text-sm text-gray-500">No recipients yet. Add a category or choose individual Leads.</p>
        )}
      </section>
      {notice && (
        <p role="status" className="mt-4 rounded-xl bg-blue-50 p-4 text-sm text-blue-800">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="mt-4 rounded-xl bg-red-50 p-4 text-sm text-red-700">
          {error}
        </p>
      )}
      {launch && (
        <LaunchDialog
          campaign={c}
          count={recipients.length}
          sender={sender}
          busy={Boolean(busy)}
          error={error}
          onClose={() => setLaunch(false)}
          onLaunch={() => void act('launch')}
        />
      )}
    </div>
  );
}
function Campaigns({ workspace }: { workspace: string }) {
  const [archived, setArchived] = useState(false),
    [status, setStatus] = useState(''),
    [query, setQuery] = useState(''),
    [page, setPage] = useState(0),
    [hasMore, setHasMore] = useState(false),
    [actionBusy, setActionBusy] = useState(''),
    [notice, setNotice] = useState('');
  const [campaigns, setCampaigns] = useState<Campaign[]>([]),
    [config, setConfig] = useState<Config>({ enabled: false, mailboxes: [], tags: [] }),
    [id, setId] = useState<string | null>(() => new URLSearchParams(window.location.search).get('campaign')),
    [error, setError] = useState(''),
    [busy, setBusy] = useState(false),
    [loading, setLoading] = useState(true),
    [revision, setRevision] = useState(0);
  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    Promise.all([
      campaignRequest<{ campaigns: Campaign[]; has_more?: boolean }>(workspace, {
        action: 'list',
        archived,
        status,
        q: query,
        offset: page * 50,
      }),
      campaignRequest<Config>(workspace, { action: 'config' }),
    ])
      .then(([list, cfg]) => {
        if (!cancelled) {
          setCampaigns(list.campaigns);
          setHasMore(Boolean(list.has_more));
          setConfig(cfg);
          setError('');
        }
      })
      .catch((cause) => {
        if (!cancelled) setError(cause.message);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [workspace, revision, archived, status, query, page]);
  async function changeCampaign(campaign: Campaign, action: 'archive' | 'restore' | 'delete') {
    if (actionBusy) return;
    if (
      action === 'delete' &&
      !window.confirm(
        `Delete “${campaign.name}”? It will disappear from your campaign lists and future sends will stop. Sent Interactions and duplicate-protection history are kept. This cannot be undone. An email already being sent cannot be recalled.`,
      )
    )
      return;
    if (
      action === 'archive' &&
      campaign.status === 'running' &&
      !window.confirm(
        `Archive “${campaign.name}” and pause future sends? An email already being sent cannot be recalled.`,
      )
    )
      return;
    setActionBusy(campaign.id);
    setError('');
    setNotice('');
    try {
      await campaignRequest(workspace, { action, id: campaign.id });
      setNotice(
        action === 'restore'
          ? 'Campaign restored. Sending has not resumed.'
          : action === 'archive'
            ? 'Campaign archived. Future sends are paused.'
            : 'Campaign deleted. Sent history and duplicate protection are retained.',
      );
      if (campaigns.length === 1 && page > 0) setPage((value) => value - 1);
      else setRevision((value) => value + 1);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Unable to update campaign.');
    } finally {
      setActionBusy('');
    }
  }
  async function create(kind: CampaignKind) {
    setBusy(true);
    setError('');
    try {
      const result = await campaignRequest<{ campaign: Campaign }>(workspace, { action: 'create', kind });
      setId(result.campaign.id);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Unable to create campaign.');
    } finally {
      setBusy(false);
    }
  }
  if (id)
    return (
      <Editor
        key={id}
        workspace={workspace}
        id={id}
        config={config}
        onBack={() => {
          setId(null);
          setRevision((v) => v + 1);
        }}
      />
    );
  return (
    <div className="mx-auto max-w-6xl">
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <p className="mb-2 text-xs font-medium uppercase tracking-widest text-blue-700">CRM</p>
          <h1 className="text-3xl font-semibold">Campaigns</h1>
          <p className="mt-2 text-sm text-gray-600">Reach your Leads from your connected Microsoft mailbox.</p>
        </div>
        <Link to="/crm/analytics" className={button}>
          Analytics
        </Link>
        <Link to="/crm/prospects" className={button}>
          Find prospects
        </Link>
      </div>
      <div className="my-6 grid gap-4 md:grid-cols-3">
        {(
          [
            ['regular', 'One message to your audience.'],
            ['ab', 'Compare two variants with a balanced audience split.'],
            ['sequence', 'Schedule follow-ups that stop on replies and unsubscribes.'],
          ] as const
        ).map(([kind, description]) => (
          <button
            key={kind}
            disabled={busy || loading}
            onClick={() => void create(kind)}
            className="rounded-2xl border bg-white p-5 text-left transition hover:border-gray-400 disabled:opacity-50"
          >
            <span className="flex items-center justify-between font-semibold">
              {labels[kind]}
              <Plus size={18} />
            </span>
            <span className="mt-3 block text-sm leading-6 text-gray-500">{description}</span>
          </button>
        ))}
      </div>
      <section className="rounded-2xl border bg-white p-5">
        <div className="flex items-center justify-between">
          <h2 className="font-semibold">Your campaigns</h2>
          <button className={button} onClick={() => setRevision((v) => v + 1)}>
            Refresh
          </button>
        </div>
        <div className="mt-4 flex flex-wrap gap-2" role="group" aria-label="Campaign view">
          {[false, true].map((value) => (
            <button
              key={String(value)}
              aria-pressed={archived === value}
              onClick={() => {
                setArchived(value);
                setPage(0);
                setNotice('');
              }}
              className={archived === value ? primary : button}
            >
              {value ? 'Archived' : 'Current'}
            </button>
          ))}
        </div>
        <div className="mt-4 grid gap-3 sm:grid-cols-2">
          <input
            aria-label="Search campaigns"
            placeholder="Search campaigns…"
            value={query}
            onChange={(event) => {
              setQuery(event.target.value);
              setPage(0);
            }}
            className={field}
          />
          <select
            aria-label="Filter campaigns by status"
            value={status}
            onChange={(event) => {
              setStatus(event.target.value);
              setPage(0);
            }}
            className={field}
          >
            <option value="">All statuses</option>
            {['running', 'draft', 'paused', 'completed', 'cancelled'].map((value) => (
              <option key={value} value={value}>
                {value[0].toUpperCase() + value.slice(1)}
              </option>
            ))}
          </select>
        </div>
        {loading ? (
          <p className="mt-4 text-sm text-gray-500">Loading campaigns…</p>
        ) : campaigns.length ? (
          <ul className="mt-4 divide-y">
            {campaigns.map((c) => (
              <li key={c.id} className="flex flex-wrap items-center justify-between gap-x-4">
                <button
                  onClick={() => setId(c.id)}
                  className="flex min-w-0 flex-1 items-center justify-between gap-3 py-4 text-left"
                >
                  <span className="flex items-center gap-3">
                    <Send size={17} className="text-gray-400" />
                    <span>
                      <span className="block break-words font-medium">{c.name}</span>
                      <span className="mt-1 block text-xs text-gray-500">{labels[c.kind]}</span>
                    </span>
                  </span>
                  <span className="rounded-full bg-gray-100 px-3 py-1 text-xs capitalize">{c.status}</span>
                </button>
                <div className="flex shrink-0 gap-2 pb-3 sm:pb-0">
                  <button
                    disabled={Boolean(actionBusy)}
                    onClick={() => void changeCampaign(c, archived ? 'restore' : 'archive')}
                    aria-label={`${archived ? 'Restore' : 'Archive'} ${c.name}`}
                    className={button}
                  >
                    {archived ? <RotateCcw size={16} /> : <Archive size={16} />}
                    <span className="sr-only">{archived ? 'Restore' : 'Archive'}</span>
                  </button>
                  <button
                    disabled={Boolean(actionBusy)}
                    onClick={() => void changeCampaign(c, 'delete')}
                    aria-label={`Delete ${c.name}`}
                    className={`${button} text-red-700`}
                  >
                    <Trash2 size={16} />
                    <span className="sr-only">Delete</span>
                  </button>
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <p className="mt-4 text-sm text-gray-500">
            {archived
              ? 'No archived campaigns match this view.'
              : 'No campaigns match this view. Create a campaign above or change your filters.'}
          </p>
        )}
        {(page > 0 || hasMore) && (
          <div className="mt-4 flex items-center justify-between gap-3">
            <button
              className={button}
              disabled={loading || page === 0}
              onClick={() => setPage((value) => value - 1)}
            >
              Previous
            </button>
            <span className="text-xs text-gray-500">Page {page + 1}</span>
            <button
              className={button}
              disabled={loading || !hasMore}
              onClick={() => setPage((value) => value + 1)}
            >
              Next
            </button>
          </div>
        )}
      </section>
      {notice && (
        <p role="status" className="mt-4 rounded-xl bg-blue-50 p-4 text-sm text-blue-800">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="mt-4 text-sm text-red-700">
          {error}
        </p>
      )}
    </div>
  );
}
export default function CampaignsPage() {
  const { activeWorkspaceId } = useWorkspace();
  const { user } = useAuth();
  return activeWorkspaceId ? (
    <Campaigns key={`${user?.id}:${activeWorkspaceId}`} workspace={activeWorkspaceId} />
  ) : null;
}

function CampaignTagPicker({
  label,
  tags,
  selected,
  onChange,
}: {
  label: string;
  tags: { id: string; name: string }[];
  selected: string[];
  onChange: (ids: string[]) => void;
}) {
  const [query, setQuery] = useState('');
  return (
    <div>
      <h3 className="text-sm font-medium">{label}</h3>
      <input
        aria-label={`Search ${label.toLowerCase()}`}
        placeholder="Search tags…"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
        className={`${field} mt-2`}
      />
      <div role="group" aria-label={label} className="mt-2 max-h-44 overflow-y-auto rounded-xl border p-2">
        {tags
          .filter((tag) => tag.name.toLowerCase().includes(query.trim().toLowerCase()))
          .map((tag) => (
            <label key={tag.id} className="flex items-center gap-2 p-2 text-sm">
              <input
                type="checkbox"
                checked={selected.includes(tag.id)}
                disabled={!selected.includes(tag.id) && selected.length >= 20}
                onChange={(event) =>
                  onChange(
                    event.target.checked ? [...selected, tag.id] : selected.filter((id) => id !== tag.id),
                  )
                }
              />
              {tag.name}
            </label>
          ))}
        {!tags.length && <p className="p-2 text-xs text-gray-500">Create Lead tags in Settings first.</p>}
      </div>
      <p className="mt-2 text-xs text-gray-500">
        {selected.length
          ? tags
              .filter((tag) => selected.includes(tag.id))
              .map((tag) => tag.name)
              .join(', ')
          : 'None selected'}
      </p>
    </div>
  );
}
