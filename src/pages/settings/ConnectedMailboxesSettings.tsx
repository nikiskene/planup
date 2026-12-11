import SignatureEditor from './SignatureEditor';
import { useEffect, useState } from 'react';
import { useAuth } from '../../contexts/AuthContext';
import { ConnectedMailbox, MAILBOX_STATE_KEY, mailboxRequest } from '../../lib/mailboxes';
export default function ConnectedMailboxesSettings() {
 const { user } = useAuth();
 const [mailboxes, setMailboxes] = useState<ConnectedMailbox[]>([]);
 const [available, setAvailable] = useState(false);
 const [loading, setLoading] = useState(true);
 const [busy, setBusy] = useState('');
 const [error, setError] = useState('');
 const [notice, setNotice] = useState('');
 const [revision, setRevision] = useState(0);
 useEffect(() => {
  let cancelled = false;
  setLoading(true); setMailboxes([]); setAvailable(false); setError(''); setNotice('');
  mailboxRequest<{ mailboxes: ConnectedMailbox[]; available: boolean }>({ action: 'list' })
   .then(result => { if (!cancelled) { setMailboxes(result.mailboxes); setAvailable(result.available); } })
   .catch(cause => { if (!cancelled) setError(cause.message); })
   .finally(() => { if (!cancelled) setLoading(false); });
  return () => { cancelled = true; };
 }, [user?.id, revision]);
 async function act(action: 'connect' | 'disconnect' | 'test', id?: string) {
  if (busy) return;
  setBusy(id || 'connect'); setError(''); setNotice('');
  try {
   if (action === 'connect') {
    const result = await mailboxRequest<{ url: string; state: string }>({ action });
    const url = new URL(result.url);
    if (url.origin !== 'https://login.microsoftonline.com') throw new Error('Invalid Microsoft connection address.');
    sessionStorage.setItem(MAILBOX_STATE_KEY, JSON.stringify({ state: result.state, user: user?.id }));
    window.location.assign(result.url);
   } else {
    await mailboxRequest({ action, id });
    if (action === 'disconnect') setMailboxes(current => current.filter(row => row.id !== id));
    setNotice(action === 'test' ? 'Microsoft accepted your test email. Check this mailbox’s Inbox and Sent Items.' : 'Mailbox disconnected from WRXS.');
   }
  } catch (cause) { setError(cause instanceof Error ? cause.message : 'Unable to complete the request.'); }
  finally { setBusy(''); }
 }
 return <section className="rounded-lg border border-gray-200 bg-white p-6">
  <h2 className="text-lg font-semibold text-gray-900">Connected mailboxes</h2>
  <p className="mt-2 text-sm leading-6 text-gray-600">Connect your own Microsoft 365 or Outlook mailbox for sending from WRXS. It can differ from your WRXS login. Only you can use this connection, across your workspaces.</p>
  <p className="mt-2 text-sm leading-6 text-gray-500">You authorise sending and reading email, with access maintained for scheduled work. Reading access will support reply detection when campaigns are available. Connecting does not start a campaign or import your inbox.</p>
  {loading ? <p className="mt-4 text-sm text-gray-500">Loading mailboxes…</p> : <>
   {mailboxes.length > 0 ? <ul className="mt-4 divide-y rounded-lg border">{mailboxes.map(mailbox => <li key={mailbox.id} className="flex flex-wrap items-center justify-between gap-3 p-4">
    <div className="min-w-0"><p className="break-all font-medium">{mailbox.email}</p><p className="text-sm text-gray-500">{mailbox.status === 'connected' ? 'Microsoft · Connected' : 'Microsoft · Reconnect required'}</p></div>
    <div className="flex flex-wrap gap-3 text-sm">
     {mailbox.status === 'connected' && <button type="button" disabled={Boolean(busy) || !available} onClick={() => void act('test', mailbox.id)} className="text-blue-700 disabled:opacity-50">{busy === mailbox.id ? 'Working…' : 'Send test to myself'}</button>}
     <button type="button" disabled={Boolean(busy)} onClick={() => void act('disconnect', mailbox.id)} className="text-red-700 disabled:opacity-50">Disconnect</button>
    </div>
    <SignatureEditor mailbox={mailbox}/>
   </li>)}</ul> : <p className="mt-4 text-sm text-gray-500">No mailboxes connected.</p>}
   {!available && !error && <p className="mt-3 text-sm text-gray-500">Microsoft email connections are awaiting activation.</p>}
   <div className="mt-4 flex flex-wrap items-center gap-4"><button type="button" disabled={Boolean(busy) || !available} onClick={() => void act('connect')} className="rounded-xl bg-gray-900 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{busy === 'connect' ? 'Opening Microsoft…' : 'Connect Microsoft email'}</button><button type="button" disabled={Boolean(busy)} onClick={() => setRevision(value => value + 1)} className="text-sm text-blue-700 disabled:opacity-50">Refresh</button></div>
  </>}
  {notice && <p role="status" className="mt-3 text-sm text-blue-700">{notice}</p>}
  {error && <p role="alert" className="mt-3 text-sm text-red-700">{error}</p>}
 </section>;
}
