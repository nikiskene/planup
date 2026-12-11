// @deno-types="npm:@types/sanitize-html@2.16.2"
import sanitizeHtml from 'npm:sanitize-html@2.18.2';
export function cleanSignature(value: string): string {
  return sanitizeHtml(value, {
    allowedTags: [
      'p',
      'div',
      'span',
      'br',
      'strong',
      'b',
      'em',
      'i',
      'u',
      'a',
      'img',
      'ul',
      'ol',
      'li',
      'table',
      'tbody',
      'tr',
      'td',
      'th',
    ],
    allowedAttributes: {
      '*': ['style'],
      a: ['href', 'target', 'rel'],
      img: ['src', 'alt', 'width', 'height'],
      td: ['colspan', 'rowspan'],
      th: ['colspan', 'rowspan'],
    },
    allowedSchemes: ['https', 'mailto', 'tel'],
    allowedSchemesByTag: { img: ['https'] },
    allowProtocolRelative: false,
    allowedStyles: {
      '*': {
        color: [/^#[0-9a-f]{3,8}$/i, /^rgb\([\d\s,]+\)$/],
        'font-size': [/^(?:[8-9]|[1-3]\d|40)px$/],
        'font-family': [/^[a-zA-Z ,'-]+$/],
        'text-align': [/^(left|right|center)$/],
        'font-weight': [/^(bold|normal|[1-9]00)$/],
        'max-width': [/^100%$/],
        width: [/^\d{1,3}px$/],
        'border-collapse': [/^collapse$/],
      },
    },
    transformTags: {
      a: (_tag, attrs) => ({ tagName: 'a', attribs: { ...attrs, target: '_blank', rel: 'noopener noreferrer' } }),
      img: (_tag, attrs) => ({
        tagName: 'img',
        attribs: {
          ...attrs,
          style: 'max-width:100%;' + (attrs.style || ''),
          ...(attrs.width ? { width: String(Math.min(600, Number(attrs.width) || 240)) } : {}),
        },
      }),
    },
  });
}
export function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
}
export function signatureText(html: string): string {
  return sanitizeHtml(html.replace(/<br\s*\/?\s*>/gi, '\n').replace(/<\/(p|div|tr)>/gi, '\n'), {
    allowedTags: [],
    allowedAttributes: {},
  })
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&');
}
