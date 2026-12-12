import { useState } from 'react';
import type {
  Campaign,
  CampaignRecipient,
  Delivery,
  PipelineStage,
  Step,
  PipelineEvent,
} from '../../../lib/campaigns';
import { createPipeline } from '../../../lib/campaignPipeline';
const button = 'rounded-lg border bg-white px-3 py-2 text-xs font-medium disabled:opacity-40';
export function PipelineSettings({
  campaign,
  disabled,
  onChange,
}: {
  campaign: Campaign;
  disabled: boolean;
  onChange: (changes: Partial<Campaign>) => void;
}) {
  const stages = campaign.pipeline_stages;
  if (!stages)
    return (
      <section className="mt-5 rounded-2xl border bg-white p-5">
        <h2 className="font-semibold">Campaign pipeline</h2>
        <p className="mt-2 text-sm text-gray-600">
          Use individually named columns, drag-and-drop leads, automatic sending stages and parking stages.
          Existing sent history is preserved.
        </p>
        <button
          disabled={disabled}
          type="button"
          className={`${button} mt-4`}
          onClick={() => onChange(createPipeline(campaign.steps))}
        >
          Set up pipeline
        </button>
      </section>
    );
  const update = (id: string, changes: Partial<PipelineStage>) =>
    onChange({ pipeline_stages: stages.map((s) => (s.id === id ? { ...s, ...changes } : s)) });
  return (
    <fieldset disabled={disabled} className="mt-5 rounded-2xl border bg-white p-5">
      <legend className="px-2 font-semibold">Pipeline stages</legend>
      <p className="text-sm text-gray-600">
        Names and order belong to this campaign. Automatic stages queue their email; parking stages wait for a
        manual action or a configured transition. Sent means accepted by Microsoft.
      </p>
      <label className="mt-4 block text-sm">
        New leads enter
        <select
          aria-label="Initial pipeline stage"
          value={campaign.initial_stage_id || ''}
          onChange={(e) => onChange({ initial_stage_id: e.target.value })}
          className="ml-3 max-w-full rounded-lg border px-3 py-2"
        >
          {stages.map((s) => (
            <option key={s.id} value={s.id}>
              {s.name}
            </option>
          ))}
        </select>
      </label>
      <div className="mt-4 grid gap-3 lg:grid-cols-2">
        {stages.map((s, i) => (
          <div key={s.id} className="rounded-xl border bg-gray-50 p-4">
            <div className="flex gap-2">
              <input
                aria-label={`Stage ${i + 1} name`}
                value={s.name}
                maxLength={80}
                onChange={(e) => update(s.id, { name: e.target.value })}
                className="min-w-0 flex-1 rounded-lg border px-3 py-2 text-sm"
              />
              <button
                type="button"
                aria-label={`Move stage ${i + 1} left`}
                disabled={disabled || i === 0}
                className={button}
                onClick={() => {
                  const next = [...stages];
                  [next[i - 1], next[i]] = [next[i], next[i - 1]];
                  onChange({ pipeline_stages: next });
                }}
              >
                ←
              </button>
              <button
                type="button"
                aria-label={`Move stage ${i + 1} right`}
                disabled={disabled || i === stages.length - 1}
                className={button}
                onClick={() => {
                  const next = [...stages];
                  [next[i], next[i + 1]] = [next[i + 1], next[i]];
                  onChange({ pipeline_stages: next });
                }}
              >
                →
              </button>
            </div>
            <div className="mt-3 flex flex-wrap gap-3 text-xs">
              <label className="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={s.automatic}
                  onChange={(e) =>
                    update(s.id, {
                      automatic: e.target.checked,
                      terminal: e.target.checked ? false : s.terminal,
                    })
                  }
                />
                Automatically queue email
              </label>
              <label className="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={Boolean(s.terminal)}
                  onChange={(e) =>
                    update(s.id, {
                      terminal: e.target.checked,
                      automatic: e.target.checked ? false : s.automatic,
                    })
                  }
                />
                Final stage
              </label>
            </div>
            {!s.automatic && !s.terminal && (
              <div className="mt-3 space-y-3">
                <label className="block text-xs">
                  On reply, move to
                  <select
                    aria-label={`Reply destination for ${s.name}`}
                    value={s.reply_stage_id || ''}
                    onChange={(e) => update(s.id, { reply_stage_id: e.target.value || null })}
                    className="mt-1 w-full rounded-lg border px-2 py-2"
                  >
                    <option value="">Stay here / handle reply manually</option>
                    {stages
                      .filter((t) => t.id !== s.id)
                      .map((t) => (
                        <option key={t.id} value={t.id}>
                          {t.name}
                        </option>
                      ))}
                  </select>
                </label>
                {s.reply_stage_id && (
                  <select
                    aria-label={`Reply policy for ${s.name}`}
                    value={s.reply_policy || 'reviewed'}
                    onChange={(e) => update(s.id, { reply_policy: e.target.value as 'any' | 'reviewed' })}
                    className="w-full rounded-lg border px-2 py-2 text-xs"
                  >
                    <option value="reviewed">After I confirm the reply is interested</option>
                    <option value="any">Any human reply, except opt-outs / detected rejections</option>
                  </select>
                )}
                <label className="block text-xs">
                  With no reply, move to
                  <select
                    aria-label={`No reply destination for ${s.name}`}
                    value={s.no_reply_stage_id || ''}
                    onChange={(e) =>
                      update(s.id, {
                        no_reply_stage_id: e.target.value || null,
                        no_reply_days: s.no_reply_days || 5,
                      })
                    }
                    className="mt-1 w-full rounded-lg border px-2 py-2"
                  >
                    <option value="">No timed transition</option>
                    {stages
                      .filter((t) => t.id !== s.id)
                      .map((t) => (
                        <option key={t.id} value={t.id}>
                          {t.name}
                        </option>
                      ))}
                  </select>
                </label>
                {s.no_reply_stage_id && (
                  <label className="flex items-center gap-2 text-xs">
                    After
                    <input
                      aria-label={`No reply days for ${s.name}`}
                      type="number"
                      min={1}
                      max={90}
                      value={s.no_reply_days || 5}
                      onChange={(e) => update(s.id, { no_reply_days: Number(e.target.value) })}
                      className="w-16 rounded-lg border px-2 py-2"
                    />
                    days in this stage without a human reply
                  </label>
                )}
              </div>
            )}
            <button
              type="button"
              className={`${button} mt-3 text-red-700`}
              disabled={disabled || stages.length <= 1}
              onClick={() => onChange({ pipeline_stages: stages.filter((t) => t.id !== s.id) })}
            >
              Remove stage
            </button>
          </div>
        ))}
      </div>
      <button
        type="button"
        disabled={disabled || stages.length >= 20}
        className={`${button} mt-4`}
        onClick={() =>
          onChange({
            pipeline_stages: [
              ...stages,
              { id: crypto.randomUUID(), name: `Stage ${stages.length + 1}`, automatic: false },
            ],
          })
        }
      >
        Add stage
      </button>
      <p className="mt-3 text-xs text-gray-500">
        Move leads out of a stage and remove its email/transition references before deleting it. Automatic
        replies do not advance stages. Reply intent suggestions require review for the approval policy.
      </p>
    </fieldset>
  );
}
export function EmailRouting({
  campaign,
  step,
  index,
  disabled,
  onChange,
}: {
  campaign: Campaign;
  step: Step;
  index: number;
  disabled: boolean;
  onChange: (step: Step) => void;
}) {
  if (!campaign.pipeline_stages) return null;
  return (
    <fieldset disabled={disabled} className="mb-4 space-y-3 rounded-xl border bg-white p-3">
      <label className="block text-xs">
        Email name
        <input
          aria-label={`Email ${index + 1} name`}
          value={step.name || `Email ${index + 1}`}
          onChange={(e) => onChange({ ...step, name: e.target.value })}
          maxLength={100}
          className="mt-1 w-full rounded-lg border px-3 py-2"
        />
      </label>
      <div>
        <p className="text-xs font-medium">Starts in these stages</p>
        <div
          role="group"
          aria-label={`Email ${index + 1} start stages`}
          className="mt-2 flex flex-wrap gap-3"
        >
          {campaign.pipeline_stages
            .filter((s) => !s.terminal)
            .map((s) => (
              <label key={s.id} className="flex items-center gap-2 text-xs">
                <input
                  type="checkbox"
                  checked={step.start_stage_ids?.includes(s.id) || false}
                  onChange={(e) =>
                    onChange({
                      ...step,
                      start_stage_ids: e.target.checked
                        ? [...(step.start_stage_ids || []), s.id]
                        : (step.start_stage_ids || []).filter((id) => id !== s.id),
                    })
                  }
                />
                {s.name}
              </label>
            ))}
        </div>
      </div>
      <label className="block text-xs">
        After successful send, move to
        <select
          aria-label={`Email ${index + 1} sent destination`}
          value={step.sent_stage_id || ''}
          onChange={(e) => onChange({ ...step, sent_stage_id: e.target.value })}
          className="mt-1 w-full rounded-lg border px-3 py-2"
        >
          <option value="">Choose stage</option>
          {campaign.pipeline_stages.map((s) => (
            <option key={s.id} value={s.id}>
              {s.name}
            </option>
          ))}
        </select>
      </label>
      <label className="flex items-center gap-2 text-xs">
        Wait
        <input
          aria-label={`Email ${index + 1} entry delay`}
          type="number"
          min={0}
          max={90}
          value={step.delay_days}
          onChange={(e) => onChange({ ...step, delay_days: Number(e.target.value) })}
          className="w-16 rounded-lg border px-2 py-2"
        />
        days after entering its start stage
      </label>
      <p className="text-xs text-gray-500">
        A stage can start one email rule. Parking stages require the lead’s “Queue email” action. Each email
        sends at most once to a campaign recipient.
      </p>
    </fieldset>
  );
}
export default function PipelineBoard({
  campaign,
  events,
  recipients,
  deliveries,
  disabled,
  onMove,
}: {
  campaign: Campaign;
  events?: PipelineEvent[];
  recipients: CampaignRecipient[];
  deliveries: Delivery[];
  disabled: boolean;
  onMove: (recipient: CampaignRecipient, stage: string, send?: boolean) => void;
}) {
  const [query, setQuery] = useState(''),
    [dragged, setDragged] = useState<string | null>(null);
  const stages = campaign.pipeline_stages || [];
  function move(r: CampaignRecipient, id: string, send = false) {
    const stage = stages.find((s) => s.id === id);
    const index = campaign.steps.findIndex((e) => e.start_stage_ids?.includes(id));
    const sent = deliveries.some(
      (d) => d.recipient_id === r.id && d.step === index && d.status === 'accepted',
    );
    if (
      (send || stage?.automatic) &&
      index >= 0 &&
      !sent &&
      !['unsubscribed', 'bounced'].includes(r.status)
    ) {
      if (
        !window.confirm(
          `Queue “${campaign.steps[index].name || `Email ${index + 1}`}” for ${r.email}? It will send while the campaign is running, within its sending window and mailbox limits.`,
        )
      )
        return;
    }
    onMove(r, id, send);
  }
  return (
    <section className="my-5 rounded-2xl border bg-white p-4 sm:p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="font-semibold">Campaign pipeline</h2>
          <p className="mt-1 text-xs text-gray-500">
            Drag a lead card or use Move to. Entering an automatic stage can queue an email. Moving backwards
            never resends an accepted email.
          </p>
        </div>
        <input
          aria-label="Search pipeline leads"
          placeholder="Find a lead…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          className="rounded-lg border px-3 py-2 text-sm"
        />
      </div>
      {disabled && (
        <p className="mt-3 rounded-lg bg-amber-50 p-3 text-xs text-amber-900">
          Save any edited settings before moving leads. Archived or cancelled campaigns are read-only.
        </p>
      )}
      <div className="mt-4 flex gap-2 overflow-x-auto pb-3" aria-label="Campaign stage board">
        {stages.map((stage, index) => {
          const rows = recipients.filter(
            (r) =>
              (r.pipeline_stage_id || campaign.initial_stage_id) === stage.id &&
              ((r.data.name || '') + ' ' + r.email).toLowerCase().includes(query.toLowerCase()),
          );
          const ruleIndex = campaign.steps.findIndex((e) => e.start_stage_ids?.includes(stage.id));
          return (
            <section
              key={stage.id}
              aria-label={`Pipeline stage ${stage.name}`}
              onDragOver={(e) => {
                if (!disabled) e.preventDefault();
              }}
              onDrop={(e) => {
                e.preventDefault();
                const id = e.dataTransfer.getData('text/plain') || dragged;
                const r = recipients.find((r) => r.id === id);
                if (r && !disabled) move(r, stage.id);
                setDragged(null);
              }}
              className={`min-h-72 w-64 shrink-0 rounded-xl bg-gray-50 p-3 ${dragged ? 'ring-1 ring-blue-100' : ''}`}
            >
              <header
                className="mb-3 bg-gray-200/70 p-3 pr-6"
                style={{ clipPath: 'polygon(0 0, 94% 0, 100% 50%, 94% 100%, 0 100%)' }}
              >
                <h3 className="break-words text-sm font-semibold">{stage.name}</h3>
                <p className="mt-1 text-xs text-gray-600">
                  {rows.length} leads ·{' '}
                  {stage.terminal ? 'Final' : stage.automatic ? 'Automatic email' : 'Parking'}
                </p>
                <p className="mt-1 text-xs text-gray-500">
                  {stage.automatic
                    ? ruleIndex >= 0
                      ? campaign.steps[ruleIndex].name || `Email ${ruleIndex + 1}`
                      : 'No email rule selected'
                    : stage.no_reply_stage_id
                      ? `No reply after ${stage.no_reply_days || 5} days → ${stages.find((s) => s.id === stage.no_reply_stage_id)?.name || 'stage'}`
                      : stage.reply_stage_id
                        ? `Reply → ${stages.find((s) => s.id === stage.reply_stage_id)?.name || 'stage'}`
                        : 'Manual moves'}
                </p>
              </header>
              <div className="space-y-2">
                {rows.map((r) => {
                  const accepted = deliveries.some(
                    (d) => d.recipient_id === r.id && d.step === ruleIndex && d.status === 'accepted',
                  );
                  const blocked = r.status === 'needs_review';
                  return (
                    <article
                      key={r.id}
                      draggable={!disabled && !blocked}
                      onDragStart={(e) => {
                        e.dataTransfer.setData('text/plain', r.id);
                        setDragged(r.id);
                      }}
                      onDragEnd={() => setDragged(null)}
                      className="rounded-xl border bg-white p-3 shadow-sm"
                    >
                      <p className="break-words text-sm font-medium">
                        {r.data.name ||
                          [r.data.first_name, r.data.last_name].filter(Boolean).join(' ') ||
                          r.email}
                      </p>
                      <p className="mt-1 break-all text-xs text-gray-500">{r.email}</p>
                      <p className="mt-2 text-xs text-gray-600">
                        {r.status.replace(/_/g, ' ')}
                        {r.status === 'active' && r.next_at
                          ? ` · due ${new Date(r.next_at).toLocaleString()}`
                          : ''}
                      </p>
                      {r.error_code && (
                        <p className="mt-2 text-xs text-amber-800">
                          {r.error_code === 'email_already_sent'
                            ? 'This email was already sent. The lead is parked.'
                            : r.error_code.replace(/_/g, ' ')}
                        </p>
                      )}
                      <select
                        aria-label={`Move ${r.email} to stage`}
                        disabled={disabled || blocked}
                        value={stage.id}
                        onChange={(e) => move(r, e.target.value)}
                        className="mt-3 w-full rounded-lg border px-2 py-2 text-xs"
                      >
                        {stages.map((s, i) => (
                          <option key={s.id} value={s.id}>
                            {i + 1}. {s.name}
                          </option>
                        ))}
                      </select>
                      {!stage.automatic && !stage.terminal && ruleIndex >= 0 && !accepted && (
                        <button
                          type="button"
                          disabled={
                            disabled ||
                            blocked ||
                            ['unsubscribed', 'bounced', 'auto_reply', 'stopped'].includes(r.status)
                          }
                          className={`${button} mt-2 w-full`}
                          onClick={() => move(r, stage.id, true)}
                        >
                          Queue {campaign.steps[ruleIndex].name || `Email ${ruleIndex + 1}`}
                        </button>
                      )}
                    </article>
                  );
                })}
                {!rows.length && <p className="py-8 text-center text-xs text-gray-400">Drop leads here</p>}
              </div>
              <p className="mt-3 text-xs text-gray-400">Stage {index + 1}</p>
            </section>
          );
        })}
      </div>
      {!!events?.length && (
        <details className="mt-3 border-t pt-3">
          <summary className="cursor-pointer text-sm font-medium">Recent stage moves</summary>
          <p className="mt-2 text-xs text-gray-500">
            Latest 100 moves. Sent moves appear after Microsoft accepts the email.
          </p>
          <div className="mt-3 max-h-60 space-y-2 overflow-y-auto">
            {events.map((event) => (
              <p key={event.id} className="break-words text-xs text-gray-600">
                {recipients.find((r) => r.id === event.recipient_id)?.email || 'Lead'} ·{' '}
                {event.from_stage
                  ? stages.find((s) => s.id === event.from_stage)?.name || 'Earlier stage'
                  : 'Added'}{' '}
                → {stages.find((s) => s.id === event.to_stage)?.name || 'Earlier stage'} ·{' '}
                {(
                  {
                    manual: 'Manual move',
                    sent: 'Email accepted',
                    reply: 'Reply condition',
                    no_reply_timer: 'No-reply timer',
                    enrolled: 'Enrollment',
                  } as Record<string, string>
                )[event.reason] || event.reason}{' '}
                · {new Date(event.created_at).toLocaleString()}
              </p>
            ))}
          </div>
        </details>
      )}
    </section>
  );
}
