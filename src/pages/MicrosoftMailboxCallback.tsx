import { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../contexts/AuthContext';
import { MAILBOX_STATE_KEY, mailboxRequest } from '../lib/mailboxes';
export default function MicrosoftMailboxCallback() {
 const { user, loading } = useAuth();
 const started = useRef(false);
 const [result, setResult] = useState<{ ok: boolean; message: string } | null>(null);
 useEffect(() => {
  if (loading || started.current) return;
  started.current = true;
  const params = new URLSearchParams(window.location.search);
  // Remove provider codes/errors from the address bar before any navigation.
  window.history.replaceState(null, '', window.location.pathname);
  async function complete() {
   try {
    const pending = JSON.parse(sessionStorage.getItem(MAILBOX_STATE_KEY) || 'null') as { state?: string; user?: string } | null;
    sessionStorage.removeItem(MAILBOX_STATE_KEY);
    if (!user || !pending || pending.user !== user.id || !pending.state || pending.state !== params.get('state')) throw new Error('This connection was not started by your current WRXS session. Return to settings and connect again.');
    if (params.has('error')) throw new Error(params.get('error') === 'access_denied' ? 'Microsoft email connection was cancelled. No mailbox was added.' : 'Microsoft could not authorise the connection. Your organisation may require administrator approval.');
    const code = params.get('code');
    if (!code) throw new Error('Microsoft did not return a connection code. Please try again.');
    await mailboxRequest({ action: 'complete', state: pending.state, code });
    setResult({ ok: true, message: 'Your Microsoft mailbox is connected. You can send a test email from settings.' });
   } catch (cause) { setResult({ ok: false, message: cause instanceof Error ? cause.message : 'Unable to connect this mailbox.' }); }
  }
  void complete();
 }, [loading, user]);
 return <main className="mx-auto max-w-lg px-6 py-16"><h1 className="text-2xl font-semibold">Microsoft email connection</h1><p role={result?.ok === false ? 'alert' : 'status'} className="mt-4 text-gray-600">{result?.message || 'Completing your connection…'}</p>{result && <Link to={user ? '/settings' : '/auth'} replace className="mt-6 inline-block text-blue-700">{user ? 'Return to settings' : 'Sign in to WRXS'}</Link>}</main>;
}
