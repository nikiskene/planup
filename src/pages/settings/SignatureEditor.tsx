import { useEffect, useRef, useState } from 'react';
import DOMPurify from 'dompurify';
import { mailboxRequest, type ConnectedMailbox } from '../../lib/mailboxes';
import { useAuth } from '../../contexts/AuthContext';
import { supabase } from '../../lib/supabase';
export default function SignatureEditor({ mailbox }: { mailbox: ConnectedMailbox }) {
  const { user } = useAuth();
  const editor = useRef<HTMLDivElement>(null),
    selection = useRef<Range | null>(null),
    upload = useRef<HTMLInputElement>(null);
  const [html, setHtml] = useState(mailbox.signature_html || ''),
    [url, setUrl] = useState(''),
    [source, setSource] = useState(false),
    [busy, setBusy] = useState(false),
    [error, setError] = useState(''),
    [notice, setNotice] = useState('');
  useEffect(() => {
    if (editor.current) editor.current.innerHTML = DOMPurify.sanitize(mailbox.signature_html || '');
  }, [mailbox.id, mailbox.signature_html]);
  function remember() {
    const s = window.getSelection();
    if (s?.rangeCount && editor.current?.contains(s.anchorNode)) selection.current = s.getRangeAt(0).cloneRange();
  }
  function command(name: string, value?: string) {
    if (!editor.current) return;
    editor.current.focus();
    const s = window.getSelection();
    if (selection.current && editor.current.contains(selection.current.commonAncestorContainer)) {
      s?.removeAllRanges();
      s?.addRange(selection.current);
    }
    document.execCommand(name, false, value);
    setHtml(editor.current.innerHTML);
    remember();
  }
  function insert(kind: 'link' | 'image', value = url) {
    try {
      const u = new URL(value);
      if (!['https:', ...(kind === 'link' ? ['mailto:', 'tel:'] : [])].includes(u.protocol)) throw new Error();
      if (kind === 'image')
        command(
          'insertHTML',
          `<img src="${u.toString().replace(/"/g, '&quot;')}" alt="Signature image" width="240" style="max-width:100%">`,
        );
      else command('createLink', u.toString());
      setUrl('');
      setError('');
    } catch {
      setError('Use an https image URL, or an https/mailto/tel link.');
    }
  }
  async function image(file: File) {
    if (!user) return;
    setBusy(true);
    setError('');
    try {
      if (!['image/png', 'image/jpeg', 'image/webp', 'image/gif'].includes(file.type) || file.size > 2097152)
        throw new Error('Choose a PNG, JPEG, WebP or GIF image under 2 MB.');
      const ext = file.type === 'image/jpeg' ? 'jpg' : file.type.split('/')[1];
      const path = `${user.id}/${crypto.randomUUID()}.${ext}`;
      const { error: failure } = await supabase.storage
        .from('wrxs-mail-signatures')
        .upload(path, file, { contentType: file.type, upsert: false });
      if (failure) throw failure;
      const { data } = supabase.storage.from('wrxs-mail-signatures').getPublicUrl(path);
      setBusy(false);
      await new Promise<void>((resolve) =>
        requestAnimationFrame(() => {
          insert('image', data.publicUrl);
          resolve();
        }),
      );
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Image upload failed.');
    } finally {
      setBusy(false);
    }
  }
  async function save() {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const value = source ? html : editor.current?.innerHTML || '';
      const result = await mailboxRequest<{ signature_html: string }>({
        action: 'signature',
        id: mailbox.id,
        html: value,
      });
      setHtml(result.signature_html);
      if (editor.current) editor.current.innerHTML = result.signature_html;
      setNotice('Signature saved for this mailbox.');
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Unable to save signature.');
    } finally {
      setBusy(false);
    }
  }
  return (
    <details className="w-full border-t pt-3">
      <summary className="cursor-pointer text-sm font-medium text-gray-700">Email signature</summary>
      <p className="mt-3 text-xs leading-5 text-gray-500">
        Added to outgoing campaign emails and mailbox tests from {mailbox.email}. Images are supported. Uploaded images
        are public so recipients can load them.
      </p>
      <div className="mt-3 flex flex-wrap gap-2">
        {[
          ['bold', 'Bold'],
          ['italic', 'Italic'],
          ['underline', 'Underline'],
          ['insertUnorderedList', 'Bullet list'],
        ].map(([cmd, label]) => (
          <button
            type="button"
            key={cmd}
            disabled={busy || source}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() => command(cmd)}
            className="rounded-lg border px-3 py-1.5 text-xs"
          >
            {label}
          </button>
        ))}
        <button
          type="button"
          disabled={busy}
          onClick={() => {
            if (!source) setHtml(editor.current?.innerHTML || '');
            else if (editor.current) editor.current.innerHTML = DOMPurify.sanitize(html);
            setSource((v) => !v);
          }}
          className="rounded-lg border px-3 py-1.5 text-xs"
        >
          {source ? 'Rich text' : 'Edit HTML'}
        </button>
      </div>
      <div
        hidden={source}
        ref={editor}
        contentEditable={!busy}
        suppressContentEditableWarning
        role="textbox"
        aria-label={`Signature for ${mailbox.email}`}
        aria-multiline="true"
        onInput={() => setHtml(editor.current?.innerHTML || '')}
        onMouseUp={remember}
        onKeyUp={remember}
        onBlur={remember}
        onPaste={(event) => {
          const pasted = event.clipboardData.getData('text/html');
          if (pasted) {
            event.preventDefault();
            command('insertHTML', DOMPurify.sanitize(pasted));
          }
        }}
        className="mt-3 min-h-36 overflow-auto rounded-xl border bg-white p-3 text-sm focus:outline-none focus:ring-2 focus:ring-gray-300 [&_img]:max-w-full [&_ul]:list-disc [&_ul]:pl-5 [&_ol]:list-decimal [&_ol]:pl-5"
      />
      {source && (
        <textarea
          aria-label={`HTML signature for ${mailbox.email}`}
          value={html}
          maxLength={12000}
          onChange={(event) => setHtml(event.target.value)}
          rows={7}
          className="mt-3 w-full rounded-xl border p-3 font-mono text-xs"
        />
      )}
      <div className="mt-3 flex flex-wrap gap-2">
        <input
          aria-label="Signature link or image URL"
          value={url}
          onChange={(event) => setUrl(event.target.value)}
          placeholder="https://… link or image URL"
          className="min-w-0 flex-1 rounded-lg border px-3 py-2 text-sm"
        />
        <button
          type="button"
          disabled={!url || busy || source}
          onClick={() => insert('link')}
          className="rounded-lg border px-3 py-2 text-xs"
        >
          Insert link
        </button>
        <button
          type="button"
          disabled={!url || busy || source}
          onClick={() => insert('image')}
          className="rounded-lg border px-3 py-2 text-xs"
        >
          Insert image URL
        </button>
        <button
          type="button"
          disabled={busy || source}
          onClick={() => upload.current?.click()}
          className="rounded-lg border px-3 py-2 text-xs"
        >
          Upload image
        </button>
        <input
          ref={upload}
          type="file"
          accept="image/png,image/jpeg,image/webp,image/gif"
          className="hidden"
          onChange={(event) => {
            if (event.target.files?.[0]) void image(event.target.files[0]);
            event.target.value = '';
          }}
        />
      </div>
      <div className="mt-4 rounded-xl bg-gray-50 p-4">
        <p className="mb-3 text-xs font-medium text-gray-500">Signature preview</p>
        <div
          className="prose max-w-none text-sm [&_img]:max-w-full [&_ul]:list-disc [&_ul]:pl-5 [&_ol]:list-decimal [&_ol]:pl-5"
          dangerouslySetInnerHTML={{ __html: DOMPurify.sanitize(html) }}
        />
      </div>
      <button
        type="button"
        disabled={busy}
        onClick={() => void save()}
        className="mt-3 rounded-xl bg-gray-950 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
      >
        {busy ? 'Saving…' : 'Save signature'}
      </button>
      {notice && (
        <p role="status" className="mt-2 text-sm text-blue-700">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="mt-2 text-sm text-red-700">
          {error}
        </p>
      )}
    </details>
  );
}
