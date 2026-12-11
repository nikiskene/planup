import { useState } from 'react';
import { campaignRequest } from '../lib/campaigns';
export default function Unsubscribe() {
  const [done, setDone] = useState(false),
    [busy, setBusy] = useState(false),
    [error, setError] = useState('');
  const token = new URLSearchParams(window.location.search).get('token');
  async function unsubscribe() {
    setBusy(true);
    try {
      await campaignRequest(null, { action: 'unsubscribe', token });
      setDone(true);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Please try again.');
    } finally {
      setBusy(false);
    }
  }
  return (
    <main className="mx-auto max-w-lg px-6 py-20">
      <h1 className="text-2xl font-semibold">{done ? 'You’re unsubscribed' : 'Unsubscribe from these emails'}</h1>
      <p className="mt-4 text-gray-600">
        {done
          ? 'You will not receive further campaign emails from this WRXS workspace.'
          : 'Confirm below to stop campaign emails from this sender’s WRXS workspace.'}
      </p>
      {!done && (
        <button
          disabled={busy || !token}
          onClick={() => void unsubscribe()}
          className="mt-6 rounded-xl bg-gray-950 px-5 py-3 text-white disabled:opacity-50"
        >
          {busy ? 'Updating…' : 'Unsubscribe'}
        </button>
      )}
      {error && (
        <p role="alert" className="mt-4 text-red-700">
          {error}
        </p>
      )}
    </main>
  );
}
