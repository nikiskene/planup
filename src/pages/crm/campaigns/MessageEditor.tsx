import { useEffect, useRef, useState } from 'react';
import DOMPurify from 'dompurify';
const escape = (text: string) =>
  text.replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!,
  );
const sanitize = (html: string) =>
  DOMPurify.sanitize(html, {
    ALLOWED_TAGS: ['p', 'div', 'br', 'strong', 'b', 'em', 'i', 'u', 'a', 'ul', 'ol', 'li', 'span'],
    ALLOWED_ATTR: ['href', 'target', 'rel'],
  });
export default function MessageEditor({
  body,
  html,
  disabled,
  onChange,
  label,
}: {
  body: string;
  html?: string;
  disabled: boolean;
  onChange: (body: string, html: string) => void;
  label: string;
}) {
  const editor = useRef<HTMLDivElement>(null),
    selection = useRef<Range | null>(null),
    last = useRef<string | null>(null);
  const [linkOpen, setLinkOpen] = useState(false),
    [linkText, setLinkText] = useState(''),
    [url, setUrl] = useState(''),
    [error, setError] = useState('');
  useEffect(() => {
    const value = html || escape(body).replace(/\n/g, '<br>');
    if (editor.current && value !== last.current) {
      editor.current.innerHTML = sanitize(value);
      last.current = value;
    }
  }, [body, html]);
  function remember() {
    const s = window.getSelection();
    if (s?.rangeCount && editor.current?.contains(s.anchorNode))
      selection.current = s.getRangeAt(0).cloneRange();
  }
  function changed() {
    if (!editor.current) return;
    last.current = editor.current.innerHTML;
    onChange(editor.current.innerText, last.current);
    remember();
  }
  function restore() {
    editor.current?.focus();
    const s = window.getSelection();
    if (selection.current && editor.current?.contains(selection.current.commonAncestorContainer)) {
      s?.removeAllRanges();
      s?.addRange(selection.current);
    }
  }
  function command(name: string, value?: string) {
    restore();
    document.execCommand(name, false, value);
    changed();
  }
  function insert() {
    try {
      const u = new URL(url);
      if (!['https:'].includes(u.protocol) || u.username || u.password) throw Error();
      const text = linkText.trim() || u.href;
      command(
        'insertHTML',
        `<a href="${escape(u.href)}" target="_blank" rel="noopener noreferrer">${escape(text)}</a>`,
      );
      setLinkOpen(false);
      setError('');
      setUrl('');
    } catch {
      setError('Use a complete https URL.');
    }
  }
  return (
    <div className="mt-3">
      <span className="text-sm font-medium">Message</span>
      <div className="mt-2 flex flex-wrap gap-2">
        {[
          ['bold', 'Bold'],
          ['italic', 'Italic'],
          ['insertUnorderedList', 'Bullet list'],
        ].map(([cmd, text]) => (
          <button
            type="button"
            className="rounded-lg border bg-white px-3 py-1.5 text-xs"
            disabled={disabled}
            onMouseDown={(e) => e.preventDefault()}
            onClick={() => command(cmd)}
            key={cmd}
          >
            {text}
          </button>
        ))}
        <button
          type="button"
          disabled={disabled}
          className="rounded-lg border bg-white px-3 py-1.5 text-xs"
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => {
            remember();
            setLinkText(selection.current?.toString() || '');
            setLinkOpen(true);
          }}
        >
          Insert link
        </button>
        <button
          type="button"
          disabled={disabled}
          className="rounded-lg border bg-white px-3 py-1.5 text-xs"
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => command('unlink')}
        >
          Remove link
        </button>
      </div>
      {linkOpen && (
        <div className="mt-3 space-y-2 rounded-xl border bg-white p-3">
          <label className="block text-xs">
            Link text
            <input
              aria-label={`Link text for ${label}`}
              value={linkText}
              onChange={(e) => setLinkText(e.target.value)}
              className="mt-1 w-full rounded-lg border px-3 py-2"
            />
          </label>
          <label className="block text-xs">
            URL
            <input
              aria-label={`Link URL for ${label}`}
              value={url}
              onChange={(e) => setUrl(e.target.value)}
              placeholder="https://…"
              className="mt-1 w-full rounded-lg border px-3 py-2"
            />
          </label>
          <div className="flex gap-2">
            <button
              type="button"
              className="rounded-lg border px-3 py-2 text-xs"
              disabled={disabled || !url}
              onClick={insert}
            >
              Apply link
            </button>
            <button type="button" className="px-3 py-2 text-xs" onClick={() => setLinkOpen(false)}>
              Cancel
            </button>
          </div>
          {error && (
            <p role="alert" className="text-xs text-red-700">
              {error}
            </p>
          )}
        </div>
      )}
      <div
        ref={editor}
        contentEditable={!disabled}
        role="textbox"
        aria-label={label}
        aria-multiline="true"
        suppressContentEditableWarning
        onInput={changed}
        onMouseUp={remember}
        onKeyUp={remember}
        onBlur={remember}
        onPaste={(e) => {
          const value = e.clipboardData.getData('text/html');
          if (value) {
            e.preventDefault();
            command('insertHTML', sanitize(value));
          }
        }}
        className={`mt-2 min-h-44 whitespace-pre-wrap break-words rounded-xl border bg-white p-3 text-sm leading-6 [&_a]:text-blue-700 [&_a]:underline [&_ul]:list-disc [&_ul]:pl-5 ${disabled ? 'opacity-60' : ''}`}
      />
      <p className="mt-2 text-xs text-gray-500">
        Select text and choose Insert link, or enter a link label and URL. Personalisation fields work in the
        text.
      </p>
    </div>
  );
}
