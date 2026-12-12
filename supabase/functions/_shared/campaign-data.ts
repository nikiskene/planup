export type CampaignKind = 'regular' | 'ab' | 'sequence';
export type Variant = { subject: string; body: string; body_html?: string };
export type PipelineStage = {
  id: string;
  name: string;
  automatic: boolean;
  terminal?: boolean;
  reply_stage_id?: string | null;
  reply_policy?: 'any' | 'reviewed';
  no_reply_stage_id?: string | null;
  no_reply_days?: number;
};
export type Step = {
  delay_days: number;
  variants: Variant[];
  id?: string;
  name?: string;
  start_stage_ids?: string[];
  sent_stage_id?: string;
};
export type Campaign = {
  id: string;
  workspace_id: string;
  created_by: string;
  name: string;
  kind: CampaignKind;
  mailbox_id: string | null;
  steps: Step[];
  pipeline_stages?: PipelineStage[] | null;
  initial_stage_id?: string | null;
  sender_details: string;
  track_opens?: boolean;
  track_clicks?: boolean;
  experiment_brief?: string;
  after_send_add_tags?: string[];
  after_send_remove_tags?: string[];
  exclude_tag_ids?: string[];
  status: string;
  start_at: string;
  time_zone: string;
  window_start: number;
  window_end: number;
  weekdays: number[];
  daily_limit: number;
  interval_minutes: number;
  created_at: string;
  error_code?: string | null;
  archived_at?: string | null;
  deleted_at?: string | null;
};
export type Recipient = {
  id: string;
  campaign_id: string;
  workspace_id: string;
  contact_id: string | null;
  email: string;
  data: Record<string, string>;
  variant: number;
  step: number;
  status: string;
  next_at: string | null;
  first_sent_at: string | null;
  last_sent_at: string | null;
  unsubscribe_token: string;
  error_code: string | null;
  pipeline_stage_id?: string | null;
  stage_entered_at?: string | null;
};
export const tokens = ['first_name', 'last_name', 'name', 'company', 'email'];
export const uuid = (v: unknown): v is string =>
  typeof v === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
export class CampaignError extends Error {
  constructor(
    public code: string,
    public status = 400,
    public retryAfter?: number,
  ) {
    super(code);
  }
}
export function render(template: string, data: Record<string, string>): string {
  return template.replace(/{{\s*([a-z_]+)\s*}}/g, (_, key: string) => data[key] || '');
}
export function validateCampaign(
  input: Record<string, unknown>,
  allowEmpty = false,
): Omit<Campaign, 'id' | 'workspace_id' | 'created_by' | 'created_at' | 'status'> {
  const name = typeof input.name === 'string' ? input.name.trim() : '';
  if (!name || name.length > 120) throw new CampaignError('invalid_name');
  const kind = input.kind as CampaignKind;
  if (!['regular', 'ab', 'sequence'].includes(kind)) throw new CampaignError('invalid_kind');
  if (!Array.isArray(input.steps) || input.steps.length < 1 || input.steps.length > (kind === 'sequence' ? 10 : 1))
    throw new CampaignError('invalid_steps');
  const steps = input.steps.map((raw, i) => {
    const s = raw as Step;
    if (
      !Number.isInteger(s.delay_days) ||
      s.delay_days < 0 ||
      s.delay_days > 90 ||
      (i > 0 && !Array.isArray(input.pipeline_stages) && s.delay_days < 1)
    )
      throw new CampaignError('invalid_delay');
    if (!Array.isArray(s.variants) || s.variants.length !== (kind === 'ab' ? 2 : 1))
      throw new CampaignError('invalid_variants');
    return {
      delay_days: i === 0 && !Array.isArray(input.pipeline_stages) ? 0 : s.delay_days,
      ...(Array.isArray(input.pipeline_stages)
        ? {
            id: s.id,
            name: typeof s.name === 'string' ? s.name.trim().slice(0, 100) : `Email ${i + 1}`,
            start_stage_ids: s.start_stage_ids,
            sent_stage_id: s.sent_stage_id,
          }
        : {}),
      variants: s.variants.map((v) => {
        if (
          typeof v.subject !== 'string' ||
          (!allowEmpty && !v.subject.trim()) ||
          v.subject.length > 200 ||
          /[\r\n]/.test(v.subject) ||
          typeof v.body !== 'string' ||
          (!allowEmpty && !v.body.trim()) ||
          v.body.length > 20000 ||
          (v.body_html !== undefined && (typeof v.body_html !== 'string' || v.body_html.length > 40000))
        )
          throw new CampaignError('invalid_message');
        for (const t of (v.subject + ' ' + v.body + ' ' + (v.body_html || '')).matchAll(/{{(.*?)}}/g))
          if (!tokens.includes(t[1].trim())) throw new CampaignError('unknown_placeholder');
        return {
          subject: v.subject.trim(),
          body: v.body.trim(),
          ...(v.body_html ? { body_html: v.body_html } : {}),
        };
      }),
    };
  });
  let pipeline_stages: PipelineStage[] | null = null;
  let initial_stage_id: string | null = null;
  if (input.pipeline_stages != null) {
    if (
      !Array.isArray(input.pipeline_stages) ||
      input.pipeline_stages.length < 1 ||
      input.pipeline_stages.length > 20
    )
      throw new CampaignError('invalid_pipeline');
    pipeline_stages = input.pipeline_stages.map((raw: PipelineStage) => {
      if (
        !raw ||
        typeof raw !== 'object' ||
        !uuid(raw.id) ||
        typeof raw.name !== 'string' ||
        !raw.name.trim() ||
        raw.name.length > 80 ||
        typeof raw.automatic !== 'boolean' ||
        (raw.terminal !== undefined && typeof raw.terminal !== 'boolean') ||
        (raw.terminal && raw.automatic)
      )
        throw new CampaignError('invalid_pipeline');
      if (raw.reply_policy !== undefined && !['any', 'reviewed'].includes(raw.reply_policy))
        throw new CampaignError('invalid_pipeline');
      if (
        raw.no_reply_stage_id &&
        (!Number.isInteger(raw.no_reply_days) ||
          Number(raw.no_reply_days) < 1 ||
          Number(raw.no_reply_days) > 90)
      )
        throw new CampaignError('invalid_pipeline');
      return {
        id: raw.id,
        name: raw.name.trim(),
        automatic: raw.automatic,
        terminal: Boolean(raw.terminal),
        reply_stage_id: raw.reply_stage_id || null,
        reply_policy: raw.reply_policy || 'reviewed',
        no_reply_stage_id: raw.no_reply_stage_id || null,
        no_reply_days: raw.no_reply_days || 5,
      };
    });
    const ids = pipeline_stages.map((s) => s.id),
      rules = new Set<string>(),
      starts = new Set<string>();
    if (
      new Set(ids).size !== ids.length ||
      !uuid(input.initial_stage_id) ||
      !ids.includes(input.initial_stage_id)
    )
      throw new CampaignError('invalid_pipeline');
    initial_stage_id = input.initial_stage_id;
    for (const stage of pipeline_stages)
      if (
        (stage.reply_stage_id && !ids.includes(stage.reply_stage_id)) ||
        (stage.no_reply_stage_id &&
          (!ids.includes(stage.no_reply_stage_id) || stage.no_reply_stage_id === stage.id))
      )
        throw new CampaignError('invalid_pipeline');
    for (const step of steps) {
      if (
        !uuid(step.id) ||
        rules.has(step.id) ||
        !step.start_stage_ids?.length ||
        !uuid(step.sent_stage_id) ||
        !ids.includes(step.sent_stage_id) ||
        step.start_stage_ids.includes(step.sent_stage_id)
      )
        throw new CampaignError('invalid_pipeline');
      rules.add(step.id);
      for (const id of step.start_stage_ids) {
        if (!ids.includes(id) || starts.has(id)) throw new CampaignError('invalid_pipeline');
        starts.add(id);
      }
    }
  }
  const time_zone = typeof input.time_zone === 'string' ? input.time_zone : 'Europe/Vienna';
  try {
    new Intl.DateTimeFormat('en', { timeZone: time_zone });
  } catch {
    throw new CampaignError('invalid_timezone');
  }
  const start_at = typeof input.start_at === 'string' ? new Date(input.start_at) : new Date();
  if (!Number.isFinite(start_at.getTime())) throw new CampaignError('invalid_schedule');
  const integer = (name: string, min: number, max: number) => {
    const n = input[name];
    if (!Number.isInteger(n) || Number(n) < min || Number(n) > max) throw new CampaignError('invalid_limits');
    return Number(n);
  };
  const window_start = integer('window_start', 0, 23),
    window_end = integer('window_end', 1, 24);
  if (window_end <= window_start) throw new CampaignError('invalid_window');
  if (
    !Array.isArray(input.weekdays) ||
    !input.weekdays.length ||
    input.weekdays.some((v) => !Number.isInteger(v) || v < 0 || v > 6)
  )
    throw new CampaignError('invalid_weekdays');
  if (
    (input.track_opens !== undefined && typeof input.track_opens !== 'boolean') ||
    (input.track_clicks !== undefined && typeof input.track_clicks !== 'boolean')
  )
    throw new CampaignError('invalid_tracking');
  const experiment_brief = typeof input.experiment_brief === 'string' ? input.experiment_brief.trim() : '';
  if (experiment_brief.length > 3000) throw new CampaignError('invalid_experiment');
  const sender_details = typeof input.sender_details === 'string' ? input.sender_details.trim() : '';
  if (sender_details.length > 1000) throw new CampaignError('invalid_sender_details');
  const tagIds = (key: string) => {
    const value = input[key] ?? [];
    if (!Array.isArray(value) || value.length > 20 || !value.every(uuid))
      throw new CampaignError('invalid_campaign_tags');
    return [...new Set(value as string[])];
  };
  const after_send_add_tags = tagIds('after_send_add_tags');
  const after_send_remove_tags = tagIds('after_send_remove_tags');
  if (after_send_add_tags.some((id) => after_send_remove_tags.includes(id)))
    throw new CampaignError('conflicting_campaign_tags');
  return {
    pipeline_stages,
    initial_stage_id,
    track_opens: input.track_opens !== false,
    track_clicks: input.track_clicks !== false,
    experiment_brief,
    after_send_add_tags,
    after_send_remove_tags,
    exclude_tag_ids: tagIds('exclude_tag_ids'),
    name,
    kind,
    steps,
    time_zone,
    start_at: start_at.toISOString(),
    window_start,
    window_end,
    weekdays: [...new Set(input.weekdays as number[])],
    daily_limit: integer('daily_limit', 1, 100),
    interval_minutes: integer('interval_minutes', 2, 1440),
    sender_details,
    mailbox_id: uuid(input.mailbox_id) ? input.mailbox_id : null,
  };
}
export function inWindow(c: Campaign, now = new Date()): boolean {
  if (new Date(c.start_at) > now) return false;
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: c.time_zone,
    weekday: 'short',
    hour: 'numeric',
    hourCycle: 'h23',
  }).formatToParts(now);
  const weekday = parts.find((p) => p.type === 'weekday')?.value;
  const hour = Number(parts.find((p) => p.type === 'hour')?.value);
  return (
    c.weekdays.includes(['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(weekday || '')) &&
    hour >= c.window_start &&
    hour < c.window_end
  );
}
const b64 = (s: string) => {
  const bytes = new TextEncoder().encode(s);
  let raw = '';
  for (let i = 0; i < bytes.length; i += 8192) raw += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(raw);
};
export function mimeMessage(
  from: string,
  to: string,
  subject: string,
  body: string,
  messageId: string,
  unsubscribe: string,
  html?: string,
): string {
  if (
    !/^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9.-]+\.[a-z]{2,}$/i.test(from) ||
    !/^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9.-]+\.[a-z]{2,}$/i.test(to)
  )
    throw new CampaignError('invalid_recipient_email');
  for (const v of [from, to, messageId, unsubscribe]) if (/[\r\n]/.test(v)) throw new CampaignError('invalid_header');
  const encoded =
    b64(body)
      .match(/.{1,76}/g)
      ?.join('\r\n') || '';
  const boundary = 'wrxs_' + messageId.replace(/[^a-zA-Z0-9]/g, '');
  const content = html
    ? [
        `Content-Type: multipart/alternative; boundary="${boundary}"`,
        '',
        `--${boundary}`,
        'Content-Type: text/plain; charset=UTF-8',
        'Content-Transfer-Encoding: base64',
        '',
        encoded,
        `--${boundary}`,
        'Content-Type: text/html; charset=UTF-8',
        'Content-Transfer-Encoding: base64',
        '',
        b64(html)
          .match(/.{1,76}/g)
          ?.join('\r\n') || '',
        `--${boundary}--`,
      ]
    : ['Content-Type: text/plain; charset=UTF-8', 'Content-Transfer-Encoding: base64', '', encoded];
  return b64(
    [
      `From: ${from}`,
      `To: ${to}`,
      `Subject: =?UTF-8?B?${b64(subject)}?=`,
      `Message-ID: <${messageId}>`,
      `List-Unsubscribe: <${unsubscribe}>`,
      'List-Unsubscribe-Post: List-Unsubscribe=One-Click',
      'MIME-Version: 1.0',
      ...content,
    ].join('\r\n'),
  );
}
