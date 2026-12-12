import { escapeHtml, signatureText } from './signature-html.ts';
import type { CampaignDb } from './campaign-worker.ts';
import { uuid } from './campaign-data.ts';
export type Tracking = {
  token: string;
  opens: boolean;
  clicks: boolean;
  links: { id: string; target: string }[];
};
function trimUrl(value: string) {
  let result = value.replace(/[.,;:!?]+$/, '');
  for (const [open, close] of [
    ['(', ')'],
    ['[', ']'],
    ['{', '}'],
  ])
    while (result.endsWith(close) && result.split(close).length > result.split(open).length)
      result = result.slice(0, -1);
  return result;
}
export function messageLinks(message: string, signature: string): string[] {
  const urls = [...message.matchAll(/https?:\/\/[^\s<>"']+/gi)].map((m) => trimUrl(m[0]));
  for (const match of signature.matchAll(/href="(https?:[^"<>]+)"/gi))
    urls.push(match[1].replace(/&amp;/g, '&'));
  return [
    ...new Set(
      urls.filter((target) => {
        try {
          const u = new URL(target);
          return (
            ['http:', 'https:'].includes(u.protocol) &&
            !u.username &&
            !u.password &&
            target.length <= 4096 &&
            !/\/unsubscribe(?:[/?]|$)/i.test(u.pathname)
          );
        } catch {
          return false;
        }
      }),
    ),
  ].slice(0, 50);
}
export function trackedContent(
  message: string,
  signature: string,
  tracking: Tracking,
  base: string,
  messageHtml?: string,
) {
  const endpoint = base + '/functions/v1/wrxs-campaign-track';
  const targets = new Map(
    (tracking.links || []).map((link) => [link.target, endpoint + '/click?t=' + link.id]),
  );
  const urlPattern = /https?:\/\/[^\s<>"']+/gi;
  const linkify = (text: string, html: boolean) => {
    let out = '',
      at = 0;
    for (const m of text.matchAll(urlPattern)) {
      const raw = m[0],
        target = trimUrl(raw),
        suffix = raw.slice(target.length),
        destination = targets.get(target) || target;
      out += html ? escapeHtml(text.slice(at, m.index)) : text.slice(at, m.index);
      out += html
        ? `<a href="${escapeHtml(destination)}">${escapeHtml(target)}</a>${escapeHtml(suffix)}`
        : destination + suffix;
      at = m.index! + raw.length;
    }
    out += html ? escapeHtml(text.slice(at)) : text.slice(at);
    return html ? out.replace(/\n/g, '<br>') : out;
  };
  const rewrite = (html: string) =>
    html.replace(/href="(https?:[^"<>]+)"/gi, (all, target: string) => {
      const decoded = target.replace(/&amp;/g, '&');
      return targets.has(decoded) ? `href="${escapeHtml(targets.get(decoded)!)}"` : all;
    });
  return {
    html:
      `<div>${messageHtml ? rewrite(messageHtml) : linkify(message, true)}</div><br>${rewrite(signature)}` +
      (tracking.opens
        ? `<img src="${endpoint}/open?t=${tracking.token}" width="1" height="1" alt="" style="display:block;border:0">`
        : ''),
    text: linkify(message, false),
    signatureText: linkify(signatureText(signature), false),
  };
}
export function automatedAgent(agent: string) {
  return /bot\b|spider|crawler|preview|scanner|safelinks|proofpoint|mimecast|barracuda|headless|curl\/|wget\/|python-requests/i.test(
    agent,
  );
}
export function createTrackingHandler(db: CampaignDb) {
  return async (req: Request) => {
    const headers = {
      'Cache-Control': 'no-store, max-age=0',
      'X-Robots-Tag': 'noindex, nofollow',
      'Referrer-Policy': 'no-referrer',
    };
    if (!['GET', 'HEAD'].includes(req.method)) return new Response(null, { status: 405, headers });
    const url = new URL(req.url),
      kind = url.pathname.endsWith('/open') ? 'open' : url.pathname.endsWith('/click') ? 'click' : '';
    const token = url.searchParams.get('t');
    if (!kind || !uuid(token)) return new Response(null, { status: 404, headers });
    let target: string | null = null;
    try {
      target = await db<string | null>('rpc/wrxs_campaign_track', {
        method: 'POST',
        body: JSON.stringify({
          p_token: token,
          p_kind: kind,
          p_automated: automatedAgent(req.headers.get('user-agent') || ''),
          p_record: req.method === 'GET',
        }),
      });
    } catch {
      /* Images must not leak database errors. */
    }
    if (kind === 'open') {
      const bytes = Uint8Array.from(atob('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'), (c) =>
        c.charCodeAt(0),
      );
      return new Response(req.method === 'HEAD' ? null : bytes, {
        headers: { ...headers, 'Content-Type': 'image/gif' },
      });
    }
    if (target) {
      try {
        const destination = new URL(target);
        if (
          ['http:', 'https:'].includes(destination.protocol) &&
          !destination.username &&
          !destination.password
        )
          return new Response(null, { status: 302, headers: { ...headers, Location: destination.href } });
      } catch {
        /* Invalid stored target. */
      }
    }
    return new Response('This link is unavailable.', { status: 404, headers });
  };
}
