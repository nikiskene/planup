import { messageLinks, trackedContent, type Tracking } from './campaign-tracking.ts';
import { replyExcerpt, replyIntent } from './campaign-insights.ts';
import { cleanSignature, escapeHtml, signatureText } from './signature-html.ts';
import { encryptionKey, seal, unseal } from './mailbox-crypto.ts';
import { MailboxError, type MicrosoftClient } from './mailbox-service.ts';
import { CampaignError, mimeMessage, render, type Campaign, type Recipient } from './campaign-data.ts';
export type CampaignDb = <T>(path: string, init?: RequestInit) => Promise<T>;
const json = (body: unknown, method = 'POST'): RequestInit => ({ method, body: JSON.stringify(body) });
type Mailbox = {
  id: string;
  user_id: string;
  account_id: string;
  email: string;
  encrypted_cache: string;
  signature_html?: string;
};
type Delivery = { id: string; message_id: string; subject?: string; body?: string };
type Message = {
  id?: string;
  from?: { emailAddress?: { address?: string } };
  receivedDateTime?: string;
  subject?: string;
  bodyPreview?: string;
  body?: { content?: string };
  internetMessageId?: string;
  internetMessageHeaders?: { name: string; value: string }[];
};
export function classifyReply(message: Message): 'auto_reply' | 'replied' {
  const headers = message.internetMessageHeaders || [];
  return headers.some(
    (h) => /^(auto-submitted|x-autoreply|x-autorespond)$/i.test(h.name) && h.value.toLowerCase() !== 'no',
  ) ||
    /^(automatic reply|auto.?reply|out of office|abwesenheitsnotiz|automatische antwort)\b/i.test(message.subject || '')
    ? 'auto_reply'
    : 'replied';
}
export function createCampaignWorker(
  config: { secret: string; enabled: boolean; appUrl: string; base: string; keyValue: string },
  db: CampaignDb,
  microsoft: () => MicrosoftClient,
  request: typeof fetch = fetch,
) {
  return async (req: Request) => {
    const reply = (body: unknown, status = 200) =>
      new Response(JSON.stringify(body), {
        status,
        headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
      });
    if (req.method !== 'POST' || !config.secret || req.headers.get('x-wrxs-worker') !== config.secret)
      return reply({ error: 'unauthorized' }, 401);
    if (!config.enabled) return reply({ processed: 0, disabled: true });
    let mailbox: Mailbox | undefined,
      lease = '';
    let owned = '';
    try {
      await db('rpc/wrxs_campaign_recover', json({}));
      const candidates = await db<Mailbox[]>('rpc/wrxs_campaign_mailboxes', json({}));
      if (!candidates[0]) return reply({ processed: 0 });
      const candidate = candidates[0];
      lease = crypto.randomUUID();
      const claimed = await db<Mailbox[]>(
        'rpc/wrxs_claim_mailbox',
        json({ p_id: candidate.id, p_user: candidate.user_id, p_lease: lease, p_test: false }),
      );
      mailbox = claimed[0];
      if (!mailbox) return reply({ processed: 0 });
      owned = `wrxs_mailboxes?id=eq.${mailbox.id}&user_id=eq.${mailbox.user_id}&lease_id=eq.${lease}`;
      const key = await encryptionKey(config.keyValue),
        client = microsoft();
      const token = await client.refresh(
        await unseal(mailbox.encrypted_cache, key, `cache:${mailbox.user_id}:${mailbox.account_id}`),
        mailbox.account_id,
      );
      const updated = await db<Mailbox[]>(owned, {
        ...json(
          { encrypted_cache: await seal(token.cache, key, `cache:${mailbox.user_id}:${mailbox.account_id}`) },
          'PATCH',
        ),
        headers: { Prefer: 'return=representation' },
      });
      if (!updated[0]) return reply({ processed: 0 });
      async function graph(path: string, init: RequestInit = {}) {
        const url = path.startsWith('https://') ? new URL(path) : new URL('https://graph.microsoft.com/v1.0/me' + path);
        if (url.origin !== 'https://graph.microsoft.com' || !url.pathname.startsWith('/v1.0/'))
          throw new CampaignError('invalid_graph_cursor');
        const r = await request(url.toString(), {
          ...init,
          headers: {
            Authorization: `Bearer ${token.accessToken}`,
            'Content-Type': 'application/json',
            Prefer: 'outlook.body-content-type="text"',
            ...(init.headers || {}),
          },
          signal: AbortSignal.timeout(12000),
        });
        if (!r.ok)
          throw new CampaignError(
            r.status === 401
              ? 'reconnect_required'
              : r.status === 429
                ? 'microsoft_rate_limited'
                : r.status < 500
                  ? 'microsoft_rejected'
                  : 'microsoft_outcome_unknown',
            r.status,
            Number(r.headers.get('Retry-After')) || 60,
          );
        return r;
      }
      const campaigns = await db<Campaign[]>(`wrxs_campaigns?mailbox_id=eq.${mailbox.id}&select=*`);
      const ids = campaigns.map((c) => c.id);
      const pending = ids.length
        ? await db<Delivery[]>(
            `wrxs_campaign_deliveries?campaign_id=in.(${ids.join(',')})&status=in.(unknown,submitting)&select=id,message_id,subject,body`,
          )
        : [];
      const pendingByMessage = new Map(pending.map((d) => [`<${d.message_id}>`, d]));
      const syncs = await db<{ since_at: string; cursor: string | null; cutoff_at: string | null }[]>(
        `wrxs_campaign_sync?mailbox_id=eq.${mailbox.id}&select=*`,
      );
      const sync = syncs[0];
      if (!sync) return reply({ processed: 0 });
      const cutoff = sync.cutoff_at || new Date().toISOString();
      const params = new URLSearchParams({
        $filter: `receivedDateTime ge ${sync.since_at} and receivedDateTime le ${cutoff}`,
        $orderby: 'receivedDateTime asc',
        $top: '100',
        $select: 'id,from,receivedDateTime,bodyPreview,subject,internetMessageId,internetMessageHeaders',
      });
      let cursor = sync.cursor || `/messages?${params}`;
      for (let page = 0; page < 2; page++) {
        const signals: {
          email: string;
          kind: string;
          time: string;
          message: string;
          refs: string[];
          excerpt: string;
          intent: string;
        }[] = [];
        const result = (await (await graph(cursor)).json()) as {
          value: Message[];
          '@odata.nextLink'?: string;
        };
        for (const message of result.value || []) {
          const sent = pendingByMessage.get(message.internetMessageId || '');
          if (sent) {
            await db(
              'rpc/wrxs_campaign_finish',
              json({ p_delivery: sent.id, p_status: 'accepted', p_subject: sent.subject, p_body: sent.body }),
            );
            pendingByMessage.delete(message.internetMessageId!);
          }
          const from = message.from?.emailAddress?.address?.toLowerCase();
          if (!from || !message.receivedDateTime) continue;
          if (from === mailbox.email.toLowerCase()) continue;
          const refs = (message.internetMessageHeaders || [])
            .filter((h) => /^(in-reply-to|references|original-message-id)$/i.test(h.name))
            .flatMap((h) => [...h.value.matchAll(/<([^>]+)>/g)].map((m) => m[1].toLowerCase()));
          const excerpt = replyExcerpt(message.bodyPreview || '');
          const signal = {
            email: from,
            kind: classifyReply(message),
            time: message.receivedDateTime,
            message: message.internetMessageId || message.id || '',
            refs,
            excerpt,
            intent: replyIntent(excerpt),
          };
          if (signal.message) signals.push(signal);
          if (
            /(postmaster|mailer-daemon)/i.test(from) &&
            /(undeliver|delivery|failure|zustell|unzustell)/i.test(message.subject || '')
          ) {
            let text = message.bodyPreview || '';
            if (message.id) {
              const full = (await (
                await graph(`/messages/${encodeURIComponent(message.id)}?$select=body`)
              ).json()) as Message;
              text += ' ' + (full.body?.content || '').slice(0, 200000);
            }
            const addresses = new Set(
              text.toLowerCase().match(/[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9.-]+\.[a-z]{2,}/g) || [],
            );
            for (const email of [...addresses].slice(0, 100))
              if (signal.message)
                signals.push({
                  ...signal,
                  email,
                  kind: 'bounced',
                  excerpt: 'Delivery failure notification',
                  intent: 'other',
                });
          }
        }
        for (let batch = 0; batch < signals.length; batch += 500)
          await db(
            'rpc/wrxs_campaign_feedback_batch',
            json({ p_mailbox: mailbox.id, p_signals: signals.slice(batch, batch + 500) }),
          );
        cursor = result['@odata.nextLink'] || '';
        await db(
          `wrxs_campaign_sync?mailbox_id=eq.${mailbox.id}`,
          json(
            cursor
              ? { cursor, cutoff_at: cutoff }
              : {
                  cursor: null,
                  cutoff_at: null,
                  since_at: new Date(new Date(cutoff).getTime() - 120000).toISOString(),
                  last_complete_at: new Date().toISOString(),
                },
            'PATCH',
          ),
        );
        if (!cursor) break;
      }
      if (cursor) return reply({ processed: 0, sync_pending: true });
      const claim = await db<{ campaign: Campaign; recipient: Recipient; delivery: Delivery } | null>(
        'rpc/wrxs_campaign_claim',
        json({ p_mailbox: mailbox.id, p_lease: lease }),
      );
      if (!claim) return reply({ processed: 0 });
      const { campaign: c, recipient: r, delivery: d } = claim;
      const variant = c.steps[r.step]?.variants[c.kind === 'ab' ? r.variant : 0];
      if (!variant) throw new CampaignError('invalid_step');
      const subject = render(variant.subject, r.data)
        .replace(/[\r\n]/g, ' ')
        .slice(0, 200);
      const unsubscribe = `${config.appUrl}/unsubscribe?token=${r.unsubscribe_token}`;
      const signature = cleanSignature(mailbox.signature_html || '');
      const message = render(variant.body, r.data);
      const richMessage = variant.body_html
        ? cleanSignature(
            render(
              variant.body_html,
              Object.fromEntries(Object.entries(r.data).map(([key, value]) => [key, escapeHtml(value)])),
            ),
          )
        : undefined;
      const body = `${message}\n\n${signatureText(signature)}\n\n${c.sender_details}\n\nUnsubscribe: ${unsubscribe}`;
      const tracking = await db<Tracking>(
        'rpc/wrxs_campaign_prepare',
        json({
          p_delivery: d.id,
          p_subject: subject,
          p_body: body,
          p_links: messageLinks(message, signature + (richMessage || '')),
        }),
      );
      const content = trackedContent(message, signature, tracking, config.base, richMessage);
      const html = `${content.html}<p>${escapeHtml(c.sender_details).replace(/\n/g, '<br>')}</p><p><a href="${escapeHtml(unsubscribe)}">Unsubscribe</a></p>`;
      // Recheck immediately before the network side effect. A request already in
      // flight cannot be recalled, but a pause/unsubscribe before this stops it.
      const current = await db<{ status: string }[]>(`wrxs_campaigns?id=eq.${c.id}&status=eq.running&select=status`);
      const active = await db<{ status: string }[]>(
        `wrxs_campaign_recipients?id=eq.${r.id}&status=eq.active&select=status`,
      );
      if (!current[0] || !active[0]) {
        await db(
          'rpc/wrxs_campaign_finish',
          json({ p_delivery: d.id, p_status: 'failed', p_error: 'cancelled_before_send' }),
        );
        return reply({ processed: 0 });
      }
      try {
        const encoded = mimeMessage(
          mailbox.email,
          r.email,
          subject,
          `${content.text}\n\n${content.signatureText}\n\n${c.sender_details}\n\nUnsubscribe: ${unsubscribe}`,
          d.message_id,
          `${config.base}/functions/v1/wrxs-campaigns?unsubscribe=${r.unsubscribe_token}`,
          html,
        );
        const sent = await graph('/sendMail', {
          method: 'POST',
          headers: { 'Content-Type': 'text/plain' },
          body: encoded,
        });
        if (sent.status !== 202) throw new CampaignError('microsoft_outcome_unknown');
        await db(
          'rpc/wrxs_campaign_finish',
          json({ p_delivery: d.id, p_status: 'accepted', p_subject: subject, p_body: body }),
        );
        return reply({ processed: 1 });
      } catch (error) {
        const code = error instanceof CampaignError ? error.code : 'send_outcome_unknown';
        if (error instanceof CampaignError && error.code === 'microsoft_rate_limited') {
          await db('rpc/wrxs_campaign_backoff', json({ p_delivery: d.id, p_seconds: error.retryAfter || 60 }));
          return reply({ processed: 0, backoff: true });
        }
        const known = error instanceof CampaignError && error.status >= 400 && error.status < 500;
        await db(
          'rpc/wrxs_campaign_finish',
          json({ p_delivery: d.id, p_status: known ? 'failed' : 'unknown', p_error: code }),
        );
        return reply({ processed: 0, error: code });
      }
    } catch (error) {
      if (
        mailbox &&
        (error instanceof MailboxError || error instanceof CampaignError) &&
        error.code === 'reconnect_required'
      ) {
        await db(owned, json({ status: 'reconnect_required' }, 'PATCH'));
        await db(
          `wrxs_campaigns?mailbox_id=eq.${mailbox.id}&status=eq.running`,
          json({ status: 'paused', error_code: 'reconnect_required' }, 'PATCH'),
        );
      }
      return reply({ error: 'worker_unavailable' }, 503);
    } finally {
      if (owned) await db(owned, json({ lease_id: null, lease_until: null }, 'PATCH'));
    }
  };
}
