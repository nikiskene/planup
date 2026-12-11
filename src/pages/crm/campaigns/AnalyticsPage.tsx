import { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { BarChart3, Download, RefreshCw, Sparkles } from 'lucide-react';
import { useWorkspace } from '../../../contexts/WorkspaceContext';
import { campaignRequest } from '../../../lib/campaigns';
import {
  copyFeatures,
  intents,
  redact,
  wilson,
} from '../../../../supabase/functions/_shared/campaign-insights';
import type {
  AnalyticsCampaign,
  Feedback,
  Metrics,
  Snapshot,
} from '../../../../supabase/functions/_shared/campaign-analytics-types';
const field = 'w-full rounded-xl border border-gray-300 bg-white px-3 py-2 text-sm';
const button =
  'inline-flex items-center justify-center gap-2 rounded-xl border border-gray-300 bg-white px-4 py-2 text-sm font-medium disabled:opacity-40';
const card = 'rounded-2xl border border-gray-200 bg-white p-5';
const percent = (n: number, d: number) => (d ? `${((100 * n) / d).toFixed(1)}%` : '—');
const human = (value: string) => value.replace(/_/g, ' ');
const stamp = (value: string | null) => (value ? new Date(value).toLocaleString() : 'Not available yet');
function metric(m: Partial<Metrics>, key: keyof Metrics) {
  return Number(m[key] || 0);
}
function csvCell(value: unknown) {
  const s = String(value ?? '');
  return '"' + (/^[=+@-]/.test(s) ? "'" : '') + s.replace(/"/g, '""') + '"';
}
function exportData(data: Snapshot) {
  const rows = [
    [
      'Campaign',
      'Type',
      'Status',
      'Recipients',
      'Sent recipients',
      'Recorded opens',
      'Tracked open coverage',
      'Recorded clicks',
      'Tracked click coverage',
      'Attributed replies',
      'Bounced recipients',
      'Unsubscribed',
      'Meetings',
      'Conversions',
    ],
    ...data.campaigns.map((c) => [
      c.name,
      c.kind,
      c.status,
      ...(
        [
          'recipients',
          'sent',
          'opened',
          'opens_covered',
          'clicked',
          'clicks_covered',
          'replied',
          'bounced',
          'unsubscribed',
          'meetings',
          'converted',
        ] as const
      ).map((k) => metric(c.metrics, k)),
    ]),
  ];
  const url = URL.createObjectURL(
    new Blob(['\uFEFF' + rows.map((row) => row.map(csvCell).join(',')).join('\r\n')], {
      type: 'text/csv;charset=utf-8',
    }),
  );
  const a = document.createElement('a');
  a.href = url;
  a.download = 'wrxs-campaign-analytics.csv';
  a.click();
  URL.revokeObjectURL(url);
}
function Trend({ days: observed }: { days: Snapshot['daily'] }) {
  const days: Snapshot['daily'] = [];
  if (observed.length) {
    const lookup = new Map(observed.map((day) => [day.day, day]));
    const start = new Date(observed[0].day + 'T00:00:00Z').getTime(),
      end = new Date(observed[observed.length - 1].day + 'T00:00:00Z').getTime();
    for (let at = start; at <= end; at += 86400000) {
      const day = new Date(at).toISOString().slice(0, 10);
      days.push(lookup.get(day) || { day, sent: 0, opens: 0, clicks: 0, replies: 0 });
    }
  }

  const max = Math.max(1, ...days.flatMap((d) => [d.sent || 0, d.opens || 0, d.clicks || 0, d.replies || 0]));
  const colors = ['#2563eb', '#a855f7', '#0891b2', '#16a34a'];
  return (
    <div className={card}>
      <h2 className="font-semibold">Activity over time</h2>
      <p className="mt-1 text-xs text-gray-500">
        Email and event counts by UTC day · last 90 days. Opens/clicks can repeat; known automated requests
        excluded.
      </p>
      {days.length ? (
        <>
          <svg
            viewBox="0 0 760 170"
            role="img"
            aria-label="Daily sent messages, recorded opens, clicks and replies"
            className="mt-4 h-44 w-full"
          >
            <line x1="20" y1="145" x2="740" y2="145" stroke="#e5e7eb" />
            {(['sent', 'opens', 'clicks', 'replies'] as const).map((key, i) => (
              <polyline
                key={key}
                fill="none"
                stroke={colors[i]}
                strokeWidth="3"
                points={days
                  .map(
                    (d, j) =>
                      `${20 + (j * 720) / Math.max(days.length - 1, 1)},${145 - (125 * Number(d[key] || 0)) / max}`,
                  )
                  .join(' ')}
              />
            ))}
            {days.length === 1 && (
              <circle cx="20" cy={145 - (125 * Number(days[0].sent || 0)) / max} r="4" fill={colors[0]} />
            )}
          </svg>
          <div className="mb-3 flex justify-between text-xs text-gray-500">
            <span>{days[0]?.day}</span>
            <span>{days[days.length - 1]?.day}</span>
          </div>
          <div className="flex flex-wrap gap-4 text-xs">
            {['Sent', 'Recorded opens', 'Recorded clicks', 'Replies'].map((name, i) => (
              <span key={name} style={{ color: colors[i] }}>
                {name}
              </span>
            ))}
          </div>
          <details className="mt-4 text-sm">
            <summary>View daily numbers</summary>
            <div className="mt-3 overflow-x-auto">
              <table className="w-full text-left text-xs">
                <thead>
                  <tr>
                    {['UTC date', 'Sent', 'Open requests', 'Click requests', 'Replies'].map((x) => (
                      <th key={x} className="p-2">
                        {x}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {days.map((d) => (
                    <tr key={d.day}>
                      <td className="p-2">{d.day}</td>
                      {(['sent', 'opens', 'clicks', 'replies'] as const).map((k) => (
                        <td className="p-2" key={k}>
                          {d[k] || 0}
                        </td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </details>
        </>
      ) : (
        <p className="mt-6 text-sm text-gray-500">No send or engagement events yet.</p>
      )}
    </div>
  );
}
function ABComparison({ campaign }: { campaign: AnalyticsCampaign }) {
  const [goal, setGoal] = useState<'replied' | 'clicked' | 'converted'>('replied');
  const rows = [0, 1].map((variant) => campaign.variants.find((v) => v.variant === variant));
  return (
    <section className={card}>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 className="font-semibold">A/B comparison · {campaign.name}</h2>
        <select
          aria-label={`Comparison metric for ${campaign.name}`}
          value={goal}
          onChange={(event) => setGoal(event.target.value as typeof goal)}
          className="rounded-lg border px-3 py-2 text-sm"
        >
          <option value="replied">Attributed reply rate</option>
          <option value="clicked">Recorded click rate</option>
          <option value="converted">Confirmed conversion rate</option>
        </select>
      </div>
      <div className="mt-4 grid gap-3 sm:grid-cols-2">
        {rows.map((m, i) => {
          const n = m ? metric(m, goal === 'clicked' ? 'clicks_covered' : 'sent') : 0,
            k = m ? metric(m, goal) : 0,
            interval = wilson(k, n);
          return (
            <div key={i} className="rounded-xl bg-gray-50 p-4">
              <h3 className="font-semibold">Variant {i ? 'B' : 'A'}</h3>
              <p className="mt-2 text-3xl font-semibold">{percent(k, n)}</p>
              <p className="mt-2 text-sm text-gray-600">
                {k} / {n} {goal === 'clicked' ? 'click-tracked' : 'sent'} recipients
              </p>
              <p className="mt-1 text-xs text-gray-500">
                95% Wilson interval:{' '}
                {interval ? `${percent(interval[0], 1)}–${percent(interval[1], 1)}` : 'not enough data'}
              </p>
              <p className="mt-3 text-xs text-gray-600">
                Assigned {m?.recipients || 0} · sent {m?.sent || 0} · opens {m?.opened || 0} · clicks{' '}
                {m?.clicked || 0} · replies {m?.replied || 0} · bounces {m?.bounced || 0}
              </p>
            </div>
          );
        })}
      </div>
      <p className="mt-3 text-xs leading-5 text-gray-500">
        Provisional comparison, not an automatic winner. Allow comparable response time after both groups
        finish sending. Small samples and repeated checks can mislead; click tracking also includes
        unidentified scanners.
      </p>
    </section>
  );
}
function ReplyCard({
  feedback,
  campaignName,
  busy,
  onReview,
}: {
  feedback: Feedback;
  campaignName: string;
  busy: boolean;
  onReview: (feedback: Feedback, intent: string) => void;
}) {
  const [intent, setIntent] = useState(feedback.intent);
  useEffect(() => setIntent(feedback.intent), [feedback.intent]);
  return (
    <article className="rounded-xl border p-4">
      <p className="text-xs text-gray-500">
        {campaignName} · {stamp(feedback.occurred_at)} · {human(feedback.attribution)}
      </p>
      <p className="mt-3 whitespace-pre-wrap break-words text-sm text-gray-700">
        {feedback.excerpt || 'No preview available.'}
      </p>
      <div className="mt-3 flex flex-wrap items-center gap-2">
        <select
          aria-label="Reply intent"
          className="rounded-lg border px-2 py-2 text-sm"
          value={intent}
          onChange={(e) => setIntent(e.target.value)}
        >
          {intents.map((v) => (
            <option key={v} value={v}>
              {human(v)}
            </option>
          ))}
        </select>
        <button className={button} disabled={busy} onClick={() => onReview(feedback, intent)}>
          Confirm intent
        </button>
        <span className="text-xs text-gray-500">
          {feedback.reviewed ? 'Human reviewed' : 'Rule-based suggestion · review before relying on it'}
        </span>
      </div>
    </article>
  );
}
function Outcome({
  contact,
  busy,
  onSave,
}: {
  contact: Snapshot['contacts'][number];
  busy: boolean;
  onSave: (id: string, outcome: string, note: string) => void;
}) {
  const [outcome, setOutcome] = useState(contact.outcome),
    [note, setNote] = useState(contact.note);
  return (
    <div className="grid items-start gap-2 border-b py-3 last:border-0 sm:grid-cols-[1fr_180px_1fr_auto]">
      <p className="break-all text-sm">
        {contact.email}
        <span className="mt-1 block text-xs text-gray-500">
          {contact.sent ? 'Email submitted' : 'No campaign send yet'}
        </span>
      </p>
      <select
        aria-label={`Outcome for ${contact.email}`}
        disabled={!contact.sent || busy}
        value={outcome}
        onChange={(e) => setOutcome(e.target.value)}
        className={field}
      >
        {['none', 'interested', 'meeting_booked', 'converted', 'not_interested', 'later'].map((v) => (
          <option key={v} value={v}>
            {human(v)}
          </option>
        ))}
      </select>
      <input
        aria-label={`Outcome note for ${contact.email}`}
        maxLength={2000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
        placeholder="Evidence / outcome note"
        className={field}
      />
      <button
        className={button}
        disabled={!contact.sent || busy}
        onClick={() => onSave(contact.id, outcome, note)}
      >
        Save
      </button>
    </div>
  );
}
export default function AnalyticsPage() {
  const { activeWorkspaceId } = useWorkspace();
  const [params, setParams] = useSearchParams();
  const campaign = params.get('campaign') || '';
  const [period, setPeriod] = useState('all'),
    [tab, setTab] = useState('overview'),
    [data, setData] = useState<Snapshot | null>(null),
    [options, setOptions] = useState<AnalyticsCampaign[]>([]),
    [loading, setLoading] = useState(true),
    [error, setError] = useState(''),
    [notice, setNotice] = useState(''),
    [busy, setBusy] = useState(''),
    [revision, setRevision] = useState(0),
    [includeExcerpts, setIncludeExcerpts] = useState(false),
    [hypothesis, setHypothesis] = useState(''),
    [observation, setObservation] = useState(''),
    [nextTest, setNextTest] = useState(''),
    [outcomeQuery, setOutcomeQuery] = useState('');
  useEffect(() => {
    setHypothesis('');
    setObservation('');
    setNextTest('');
    setOutcomeQuery('');
    setIncludeExcerpts(false);
    setNotice('');
  }, [campaign, activeWorkspaceId]);
  useEffect(() => {
    setOptions([]);
    setData(null);
  }, [activeWorkspaceId]);
  const since = useMemo(
    () =>
      period === 'all' || campaign ? null : new Date(Date.now() - Number(period) * 86400000).toISOString(),
    [period, campaign],
  );
  useEffect(() => {
    if (!activeWorkspaceId) return;
    let cancelled = false;
    setLoading(true);
    setData(null);
    setError('');
    campaignRequest<Snapshot>(activeWorkspaceId, {
      action: 'analytics',
      campaign_id: campaign || null,
      since,
    })
      .then((value) => {
        if (!cancelled) {
          setData(value);
          if (!campaign) setOptions(value.campaigns);
          else
            setOptions((previous) => [
              ...previous.filter((c) => c.id !== value.campaigns[0]?.id),
              ...value.campaigns,
            ]);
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
  }, [activeWorkspaceId, campaign, since, revision]);
  async function act(action: string, extra: Record<string, unknown> = {}) {
    if (!activeWorkspaceId || busy) return;
    setBusy(action);
    setError('');
    setNotice('');
    try {
      await campaignRequest(activeWorkspaceId, { action, ...extra });
      setNotice(
        action === 'analyze' ? 'Analysis saved. Review the evidence and suggestions below.' : 'Saved.',
      );
      setRevision((v) => v + 1);
      if (action === 'save_lesson') {
        setHypothesis('');
        setObservation('');
        setNextTest('');
      }
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Unable to update analytics.');
    } finally {
      setBusy('');
    }
  }
  const totals = useMemo(() => {
    const t: Partial<Metrics> = {};
    for (const c of data?.campaigns || [])
      for (const [key, value] of Object.entries(c.metrics))
        if (typeof value === 'number') t[key as keyof Metrics] = (t[key as keyof Metrics] || 0) + value;
    return t;
  }, [data]);
  const names = new Map((data?.campaigns || []).map((c) => [c.id, c.name]));
  const features = useMemo(() => {
    const groups = new Map<string, { sent: number; replied: number; clicked: number }>();
    for (const c of data?.cohorts || []) {
      if (!c.body_template) continue;
      const f = copyFeatures(c.subject_template || '', c.body_template);
      for (const label of [
        f.lengthBand,
        `CTA: ${f.cta}`,
        f.questionSubject ? 'Question subject' : 'Statement subject',
        f.personalized ? 'Uses personalization' : 'No personalization token',
      ]) {
        const current = groups.get(label) || { sent: 0, replied: 0, clicked: 0 };
        current.sent += c.sent;
        current.replied += c.replied;
        current.clicked += c.clicked;
        groups.set(label, current);
      }
    }
    return [...groups.entries()];
  }, [data]);
  const current = data?.campaigns.find((c) => c.id === campaign);
  const reports = data?.analyses.filter((a) => a.status === 'complete' && a.result) || [];
  return (
    <div className="mx-auto max-w-7xl pb-12">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <p className="text-xs font-medium uppercase tracking-widest text-blue-700">CRM</p>
          <h1 className="mt-2 flex items-center gap-3 text-3xl font-semibold">
            <BarChart3 />
            Campaign analytics
          </h1>
          <p className="mt-2 text-sm text-gray-600">
            Measure outcomes, understand replies, and design a better next experiment.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Link className={button} to="/crm/campaigns">
            Campaigns
          </Link>
          <button className={button} disabled={loading} onClick={() => setRevision((v) => v + 1)}>
            <RefreshCw size={16} />
            Refresh
          </button>
          <button className={button} disabled={!data || loading} onClick={() => data && exportData(data)}>
            <Download size={16} />
            Export CSV
          </button>
        </div>
      </header>
      <div className="my-5 grid gap-3 sm:grid-cols-2">
        <select
          aria-label="Analytics campaign"
          className={field}
          value={campaign}
          onChange={(e) => {
            setParams(e.target.value ? { campaign: e.target.value } : {});
            setIncludeExcerpts(false);
          }}
        >
          <option value="">All campaigns</option>
          {options.map((c) => (
            <option key={c.id} value={c.id}>
              {c.name}
              {c.archived_at ? ' · archived' : ''}
            </option>
          ))}
        </select>
        <select
          aria-label="Campaign creation period"
          disabled={Boolean(campaign)}
          className={field}
          value={period}
          onChange={(e) => setPeriod(e.target.value)}
        >
          <option value="all">Campaigns created at any time · lifetime results</option>
          <option value="30">Created in the last 30 days · lifetime results</option>
          <option value="90">Created in the last 90 days · lifetime results</option>
        </select>
      </div>
      <nav className="mb-5 flex flex-wrap gap-2" aria-label="Analytics sections">
        {[
          ['overview', 'Performance'],
          ['content', 'Copy & patterns'],
          ['replies', 'Replies & outcomes'],
          ['learning', 'Learning & AI'],
        ].map(([value, label]) => (
          <button
            key={value}
            aria-pressed={tab === value}
            className={
              tab === value ? 'rounded-xl bg-gray-900 px-4 py-2 text-sm font-medium text-white' : button
            }
            onClick={() => setTab(value)}
          >
            {label}
          </button>
        ))}
      </nav>
      {error && (
        <p role="alert" className="mb-4 rounded-xl bg-red-50 p-4 text-sm text-red-800">
          {error}
        </p>
      )}
      {notice && (
        <p role="status" className="mb-4 rounded-xl bg-blue-50 p-4 text-sm text-blue-900">
          {notice}
        </p>
      )}
      {loading ? (
        <p className="p-6 text-gray-500">Loading campaign analytics…</p>
      ) : !data ? (
        <p className={card}>Analytics could not be loaded. Refresh to retry.</p>
      ) : (
        <>
          <div className="mb-5 rounded-xl border border-blue-100 bg-blue-50 p-4 text-xs leading-5 text-blue-950">
            Accepted means submitted to Microsoft, not confirmed inbox delivery. Recorded opens can be
            affected by image blocking and privacy proxies; recorded clicks can include unidentified security
            scanners. Known automated requests are excluded from engagement counts. Tracking applies only to
            newly prepared sends; earlier opens/clicks cannot be recovered. Rates use campaign recipients, not
            unique people across campaigns.{' '}
            <a
              className="underline"
              href="https://support.apple.com/en-ie/guide/iphone/iphf084865c7/ios"
              target="_blank"
              rel="noreferrer"
            >
              About Mail Privacy Protection
            </a>
          </div>
          {tab === 'overview' && (
            <div className="space-y-5">
              <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
                {[
                  ['Sent recipients', 'sent', 'recipients'],
                  ['Recorded opens', 'opened', 'opens_covered'],
                  ['Recorded clicks', 'clicked', 'clicks_covered'],
                  ['Attributed replies', 'replied', 'sent'],
                  ['Bounced recipients', 'bounced', 'sent'],
                  ['Unsubscribed', 'unsubscribed', 'sent'],
                  ['Meetings recorded', 'meetings', 'sent'],
                  ['Conversions recorded', 'converted', 'sent'],
                ].map(([label, key, denominator]) => (
                  <div key={key} className={card}>
                    <p className="text-xs text-gray-500">{label}</p>
                    <p className="mt-2 text-3xl font-semibold">{metric(totals, key as keyof Metrics)}</p>
                    <p className="mt-2 text-xs text-gray-500">
                      {percent(
                        metric(totals, key as keyof Metrics),
                        metric(totals, denominator as keyof Metrics),
                      )}{' '}
                      · {metric(totals, denominator as keyof Metrics)}{' '}
                      {denominator.endsWith('covered')
                        ? 'tracked recipients'
                        : denominator === 'recipients'
                          ? 'assigned recipients'
                          : 'sent recipients'}
                    </p>
                  </div>
                ))}
              </div>
              <div className={card}>
                <h2 className="font-semibold">Data coverage and health</h2>
                <p className="mt-2 text-sm text-gray-600">
                  Reply records: {data.quality.thread_replies || 0} thread-matched /{' '}
                  {data.quality.address_replies || 0} address-only. Median time to reply:{' '}
                  {data.quality.median_reply_hours == null
                    ? 'not available'
                    : `${data.quality.median_reply_hours.toFixed(1)} hours`}
                  .
                </p>
                <div className="mt-3 grid gap-2 text-sm text-gray-600 sm:grid-cols-2">
                  <p>
                    Open tracking: {metric(totals, 'opens_covered')} / {metric(totals, 'sent')} sent
                    recipients
                  </p>
                  <p>
                    Click tracking: {metric(totals, 'clicks_covered')} / {metric(totals, 'sent')} sent
                    recipients
                  </p>
                  <p>
                    Auto replies: {metric(totals, 'auto_replies')} · needs review:{' '}
                    {metric(totals, 'needs_review')}
                  </p>
                  <p>
                    Failed attempts: {data.campaigns.reduce((n, c) => n + c.failed_messages, 0)} · uncertain
                    outcomes: {data.campaigns.reduce((n, c) => n + c.unknown_messages, 0)}
                  </p>
                  <p>Known automated requests: {data.quality.automated_requests} (excluded)</p>
                  <p>Mailbox-level ambiguous reply records: {data.ambiguous_replies}</p>
                  <p>
                    Unattributed / legacy reply signals: {metric(totals, 'unattributed_reply_signals')}{' '}
                    (excluded from attributed reply rate)
                  </p>
                  <p>Latest mailbox sync: {stamp(data.quality.last_mailbox_sync)}</p>
                </div>
                <p className="mt-3 text-xs text-gray-500">
                  Tracking began: {stamp(data.quality.tracking_started_at)}. Refresh for current results.
                  Meetings and conversions are manually recorded, not inferred from opens.
                </p>
              </div>
              <Trend days={data.daily} />
              {data.campaigns
                .filter((c) => c.kind === 'ab')
                .map((c) => (
                  <ABComparison key={c.id} campaign={c} />
                ))}
              <div className={card}>
                <h2 className="font-semibold">Campaign comparison</h2>
                <div className="mt-3 overflow-x-auto">
                  <table className="w-full text-left text-sm">
                    <thead>
                      <tr>
                        {[
                          'Campaign',
                          'Sent',
                          'Replies',
                          'Reply rate',
                          'Clicks',
                          'Bounces',
                          'Conversions',
                        ].map((t) => (
                          <th key={t} className="whitespace-nowrap p-2 text-xs text-gray-500">
                            {t}
                          </th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>
                      {data.campaigns.map((c) => (
                        <tr key={c.id} className="border-t">
                          <td className="min-w-40 p-2">
                            <button
                              className="text-left text-blue-700"
                              onClick={() => setParams({ campaign: c.id })}
                            >
                              {c.name}
                            </button>
                            <p className="text-xs text-gray-500">
                              {c.kind} · {c.status}
                              {c.archived_at ? ' · archived' : ''}
                            </p>
                          </td>
                          {(['sent', 'replied'] as const).map((k) => (
                            <td className="p-2" key={k}>
                              {metric(c.metrics, k)}
                            </td>
                          ))}
                          <td className="p-2">
                            {percent(metric(c.metrics, 'replied'), metric(c.metrics, 'sent'))}
                          </td>
                          {(['clicked', 'bounced', 'converted'] as const).map((k) => (
                            <td className="p-2" key={k}>
                              {metric(c.metrics, k)}
                            </td>
                          ))}
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                {!data.campaigns.length && (
                  <p className="mt-4 text-sm text-gray-500">
                    No campaigns in this view. Create a draft to start an experiment.
                  </p>
                )}
              </div>
              <div className="grid gap-5 lg:grid-cols-2">
                <section className={card}>
                  <h2 className="font-semibold">Link performance</h2>
                  <p className="mt-1 text-xs text-gray-500">
                    Top 30 destinations. Known automated requests shown separately.
                  </p>
                  {data.links.map((link) => (
                    <div key={link.target} className="mt-3 border-t pt-3">
                      <p className="break-all text-xs">{link.target}</p>
                      <p className="mt-1 text-sm text-gray-600">
                        {link.recipients} recipients · {link.clicks} recorded requests · {link.automated}{' '}
                        known automated
                      </p>
                    </div>
                  ))}
                  {!data.links.length && (
                    <p className="mt-4 text-sm text-gray-500">No recorded link clicks yet.</p>
                  )}
                </section>
                <section className={card}>
                  <h2 className="font-semibold">Send-time patterns</h2>
                  <p className="mt-1 text-xs text-gray-500">
                    Top 12 send-time buckets in each campaign’s sending time zone. Observational: audience and
                    sample size can explain differences.
                  </p>
                  {[...data.timing]
                    .sort((a, b) => b.sent - a.sent)
                    .slice(0, 12)
                    .map((t) => (
                      <p key={`${t.weekday}-${t.hour}`} className="mt-3 text-sm text-gray-600">
                        {['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday]}{' '}
                        {String(t.hour).padStart(2, '0')}:00 · {t.sent} messages · {t.replied} replies (
                        {percent(t.replied, t.sent)})
                      </p>
                    ))}
                  {!data.timing.length && (
                    <p className="mt-4 text-sm text-gray-500">No send-time evidence yet.</p>
                  )}
                </section>
              </div>
            </div>
          )}
          {tab === 'content' && (
            <div className="space-y-5">
              <section className={card}>
                <h2 className="font-semibold">Wording patterns</h2>
                <p className="mt-2 text-xs leading-5 text-gray-500">
                  Descriptive comparisons from the newest {data.cohorts.length} of {data.cohorts_total} sent
                  revisions. Messages can contribute to several feature groups. These are associations, not
                  proof that a wording choice caused a result; stages and audiences differ.
                </p>
                <div className="mt-4 overflow-x-auto">
                  <table className="w-full text-left text-sm">
                    <thead>
                      <tr>
                        {[
                          'Copy feature',
                          'Sent messages',
                          'Attributed replies',
                          'Reply/message rate',
                          'Clicked messages',
                        ].map((t) => (
                          <th className="p-2 text-xs text-gray-500" key={t}>
                            {t}
                          </th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>
                      {features.map(([label, m]) => (
                        <tr key={label} className="border-t">
                          <td className="p-2">{label}</td>
                          <td className="p-2">{m.sent}</td>
                          <td className="p-2">{m.replied}</td>
                          <td className="p-2">{percent(m.replied, m.sent)}</td>
                          <td className="p-2">{m.clicked}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                {!features.length && (
                  <p className="mt-4 text-sm text-gray-500">
                    Wording comparisons appear after newly prepared emails are sent.
                  </p>
                )}
              </section>
              {current?.steps && (
                <section className={card}>
                  <h2 className="font-semibold">Current campaign copy · {current.name}</h2>
                  <p className="mt-1 text-xs text-gray-500">
                    This is the current copy, which may differ from earlier sends.
                  </p>
                  {current.steps.flatMap((step, i) =>
                    step.variants.map((v, j) => {
                      const f = copyFeatures(v.subject, v.body);
                      return (
                        <article className="mt-4 rounded-xl bg-gray-50 p-4" key={`${i}-${j}`}>
                          <h3 className="text-sm font-semibold">
                            Stage {i + 1} · {current.kind === 'ab' ? `Variant ${j ? 'B' : 'A'}` : 'Message'}
                          </h3>
                          <p className="mt-2 font-medium">{v.subject || '(empty subject)'}</p>
                          <p className="mt-2 whitespace-pre-wrap text-sm text-gray-600">
                            {v.body || '(empty message)'}
                          </p>
                          <p className="mt-3 text-xs text-gray-500">
                            {f.words} words · subject {f.subjectLength} characters · CTA: {f.cta} ·{' '}
                            {f.personalized ? 'personalization present' : 'no personalization token'}
                          </p>
                          {f.cta === 'unclear' && (
                            <p className="mt-2 text-xs text-amber-800">
                              Rule-based observation: no explicit reply, link or meeting call-to-action
                              detected. Review this before drawing a conclusion.
                            </p>
                          )}
                        </article>
                      );
                    }),
                  )}
                </section>
              )}
              <section className={card}>
                <h2 className="font-semibold">Sent revisions and stage performance</h2>
                <p className="mt-1 text-xs text-gray-500">
                  Immutable snapshots preserve what was sent. Historical messages without a captured template
                  are explicitly marked.
                </p>
                {data.cohorts.map((c, i) => (
                  <details
                    key={`${c.campaign_id}-${c.step}-${c.variant}-${c.version}-${i}`}
                    className="mt-3 rounded-xl border p-4"
                  >
                    <summary className="cursor-pointer text-sm font-medium">
                      {names.get(c.campaign_id) || 'Campaign'} · Stage {c.step + 1} · Variant{' '}
                      {c.variant ? 'B' : 'A'} · {c.sent} sent / {c.replied} replies / {c.clicked} clicked
                    </summary>
                    <p className="mt-3 text-xs text-gray-500">
                      {stamp(c.first_sent)} – {stamp(c.last_sent)} · revision{' '}
                      {c.version?.slice(0, 8) || 'not captured'}
                    </p>
                    <p className="mt-3 font-medium">
                      {c.subject_template || 'Historical template not captured'}
                    </p>
                    <p className="mt-2 whitespace-pre-wrap text-sm text-gray-600">
                      {c.body_template ||
                        'The original template cannot be reconstructed reliably from the current campaign.'}
                    </p>
                  </details>
                ))}
                {!data.cohorts.length && <p className="mt-4 text-sm text-gray-500">No accepted sends yet.</p>}
              </section>
            </div>
          )}
          {tab === 'replies' && (
            <div className="space-y-5">
              <section className={card}>
                <h2 className="font-semibold">Reply themes and intent</h2>
                <p className="mt-2 text-xs text-gray-500">
                  Intent suggestions use English/German phrase rules, not a confirmed understanding of the
                  reply. Review them. Thread matching gives stronger attribution than address-only matching;
                  ambiguous messages are not credited to a campaign.
                </p>
                <div className="mt-3 flex flex-wrap gap-2">
                  {data.intent_totals.map((t) => (
                    <span
                      key={`${t.intent}-${t.reviewed}`}
                      className="rounded-full bg-gray-100 px-3 py-2 text-xs"
                    >
                      {human(t.intent)}: {t.n} · {t.reviewed ? 'reviewed' : 'suggested'}
                    </span>
                  ))}
                </div>
                <p className="mt-4 text-xs text-gray-500">
                  Newest {data.feedback.length} of {data.feedback_total} attributed feedback records. Reply
                  previews may be incomplete.
                </p>
                <div className="mt-4 space-y-3">
                  {data.feedback.map((f) => (
                    <ReplyCard
                      key={f.id}
                      feedback={f}
                      campaignName={names.get(f.campaign_id) || 'Campaign'}
                      busy={Boolean(busy)}
                      onReview={(reply, intent) =>
                        void act('review_intent', { id: reply.campaign_id, feedback_id: reply.id, intent })
                      }
                    />
                  ))}
                </div>
                {!data.feedback.length && (
                  <p className="mt-4 text-sm text-gray-500">No attributed replies or bounce records yet.</p>
                )}
              </section>
              <section className={card}>
                <h2 className="font-semibold">Record real outcomes</h2>
                <p className="mt-2 text-xs text-gray-500">
                  Meetings, interest and conversions require a recorded outcome. They are never inferred from
                  an open or click.
                </p>
                {campaign ? (
                  <>
                    <input
                      aria-label="Search outcome recipients"
                      className={`${field} mt-4`}
                      value={outcomeQuery}
                      onChange={(e) => setOutcomeQuery(e.target.value)}
                      placeholder="Find a recipient…"
                    />
                    {data.contacts
                      .filter((c) => c.email.toLowerCase().includes(outcomeQuery.toLowerCase()))
                      .map((c) => (
                        <Outcome
                          key={`${c.id}-${c.outcome}-${c.note}`}
                          contact={c}
                          busy={Boolean(busy)}
                          onSave={(id, outcome, note) =>
                            void act('save_outcome', { id: campaign, recipient_id: id, outcome, note })
                          }
                        />
                      ))}
                  </>
                ) : (
                  <p className="mt-4 text-sm text-gray-500">
                    Select a campaign above to record recipient outcomes.
                  </p>
                )}
              </section>
            </div>
          )}
          {tab === 'learning' && (
            <div className="space-y-5">
              <section className={card}>
                <h2 className="flex items-center gap-2 font-semibold">
                  <Sparkles size={18} />
                  AI campaign review
                </h2>
                <p className="mt-2 text-sm leading-6 text-gray-600">
                  Analyze the offer, wording, call-to-action and response patterns. Reports use current
                  templates, captured sent revisions, aggregate metrics, reviewed/suggested intent totals and
                  saved lessons. Suggestions are hypotheses to test; they do not edit or send campaigns.
                </p>
                <label className="mt-4 flex items-start gap-2 text-sm">
                  <input
                    className="mt-1"
                    type="checkbox"
                    checked={includeExcerpts}
                    onChange={(e) => setIncludeExcerpts(e.target.checked)}
                  />
                  Include up to 20 reply previews in this OpenAI request (optional)
                </label>
                {includeExcerpts && (
                  <details className="mt-3 rounded-xl border p-3 text-xs">
                    <summary className="cursor-pointer">Preview excerpts sent to OpenAI</summary>
                    <p className="my-3 text-amber-800">
                      Email addresses, links and phone patterns are removed. Names or other personal details
                      may remain. Uncheck the option if these excerpts should stay in WRXS.
                    </p>
                    {data.feedback
                      .filter((f) => f.kind === 'replied')
                      .slice(0, 20)
                      .map((f) => (
                        <p className="mb-3 whitespace-pre-wrap break-words" key={f.id}>
                          {redact(f.excerpt).slice(0, 1500)}
                        </p>
                      ))}
                  </details>
                )}
                <button
                  className={`${button} mt-4`}
                  disabled={Boolean(busy) || !data.ai_available || !data.campaigns.length}
                  onClick={() =>
                    void act('analyze', {
                      campaign_id: campaign || null,
                      since,
                      include_excerpts: includeExcerpts,
                    })
                  }
                >
                  <Sparkles size={16} />
                  {busy === 'analyze' ? 'Analyzing…' : 'Generate learning report'}
                </button>
                <p className="mt-2 text-xs text-gray-500">
                  {data.ai_available
                    ? 'Uses OpenAI · saved reports · max 10 per user per day, one per minute. By default, no raw reply excerpts are shared.'
                    : 'OpenAI analysis is not configured. Add OPENAI_API_KEY in Supabase Secrets.'}
                </p>
                {data.analyses.some((a) => a.status === 'failed') && (
                  <p className="mt-2 text-xs text-amber-800">
                    A previous analysis did not complete. The last successful report remains below.
                  </p>
                )}
              </section>
              {reports.slice(0, 3).map((a) => (
                <section className={card} key={a.id}>
                  <p className="text-xs text-gray-500">
                    AI review · {stamp(a.created_at)} · {a.result!.model}
                  </p>
                  <h2 className="mt-3 text-lg font-semibold">{a.result!.report.summary}</h2>
                  <p className="mt-2 text-xs text-gray-500">{a.result!.basis}</p>
                  <div className="mt-4 space-y-3">
                    {a.result!.report.recommendations.map((item, i) => (
                      <article key={i} className="rounded-xl bg-gray-50 p-4">
                        <h3 className="font-medium">{item.finding}</h3>
                        <p className="mt-2 text-sm text-gray-600">Evidence: {item.evidence}</p>
                        <p className="mt-2 text-sm">Next test: {item.next_test}</p>
                        <p className="mt-2 text-xs text-gray-500">
                          AI confidence: {item.confidence} · review before acting
                        </p>
                        <button
                          className={`${button} mt-3`}
                          disabled={!campaign}
                          onClick={() => {
                            setHypothesis(item.finding);
                            setObservation(item.evidence);
                            setNextTest(item.next_test);
                            setNotice('Suggestion copied into the experiment form. Review it before saving.');
                          }}
                        >
                          Use in experiment notebook
                        </button>
                      </article>
                    ))}
                  </div>
                  <ul className="mt-4 list-disc space-y-2 pl-5 text-sm text-gray-600">
                    {a.result!.report.copy_notes.map((note, i) => (
                      <li key={i}>{note}</li>
                    ))}
                  </ul>
                  <div className="mt-4 rounded-xl bg-amber-50 p-4 text-xs leading-5 text-amber-900">
                    {a.result!.report.limitations.map((note, i) => (
                      <p key={i}>{note}</p>
                    ))}
                  </div>
                </section>
              ))}
              <section className={card}>
                <h2 className="font-semibold">Experiment notebook</h2>
                <p className="mt-2 text-sm text-gray-600">
                  Save what you expected, what happened, and the next change to test. These lessons inform
                  future AI reviews.
                </p>
                {campaign ? (
                  <form
                    className="mt-4 space-y-3"
                    onSubmit={(e) => {
                      e.preventDefault();
                      void act('save_lesson', { id: campaign, hypothesis, observation, next_test: nextTest });
                    }}
                  >
                    <label className="block text-sm">
                      Hypothesis
                      <textarea
                        aria-label="Experiment hypothesis"
                        maxLength={3000}
                        required
                        className={`${field} mt-2`}
                        value={hypothesis}
                        onChange={(e) => setHypothesis(e.target.value)}
                      />
                    </label>
                    <label className="block text-sm">
                      Observation / evidence
                      <textarea
                        aria-label="Experiment evidence"
                        maxLength={3000}
                        className={`${field} mt-2`}
                        value={observation}
                        onChange={(e) => setObservation(e.target.value)}
                      />
                    </label>
                    <label className="block text-sm">
                      Next experiment
                      <textarea
                        aria-label="Next experiment"
                        required
                        maxLength={3000}
                        className={`${field} mt-2`}
                        value={nextTest}
                        onChange={(e) => setNextTest(e.target.value)}
                      />
                    </label>
                    <button className={button} disabled={Boolean(busy)}>
                      Save lesson
                    </button>
                  </form>
                ) : (
                  <p className="mt-4 text-sm text-gray-500">
                    Select a campaign to save an experiment. Prior lessons from all campaigns appear below.
                  </p>
                )}
                {data.lessons.map((l) => (
                  <article key={l.id} className="mt-4 border-t pt-4">
                    <p className="text-xs text-gray-500">
                      {names.get(l.campaign_id) || 'Campaign'} · {stamp(l.created_at)}
                    </p>
                    <h3 className="mt-2 font-medium">{l.hypothesis}</h3>
                    <p className="mt-2 whitespace-pre-wrap text-sm text-gray-600">{l.observation}</p>
                    <p className="mt-2 whitespace-pre-wrap text-sm">Next: {l.next_test}</p>
                  </article>
                ))}
              </section>
            </div>
          )}
        </>
      )}
    </div>
  );
}
