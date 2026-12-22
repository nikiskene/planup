import { useState } from 'react';
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router-dom';
import { useAuth } from '../contexts/AuthContext';
import { supabase } from '../lib/supabase';

import PublicShell, { publicButton, publicInput } from '../components/brand/PublicShell';

type Mode = 'login' | 'signup' | 'reset' | 'confirm';
export default function Auth() {
  const [params] = useSearchParams();
  const [mode, setMode] = useState<Mode>(params.get('mode') === 'signup' ? 'signup' : 'login');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [acceptedTerms, setAcceptedTerms] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [error, setError] = useState('');
  const { user, loading, signIn, signUp } = useAuth();
  const navigate = useNavigate();
  const changeMode = (next: Mode) => { setMode(next); setMessage(''); setError(''); };

  async function submit(event: React.FormEvent) {
    event.preventDefault(); setBusy(true); setError(''); setMessage('');
    try {
      const cleanEmail = email.trim();
      if (mode === 'login') {
        const result = await signIn(cleanEmail, password);
        if (result.error) throw result.error;
        navigate('/app', { replace: true });
      } else if (mode === 'signup') {
        const result = await signUp(cleanEmail, password, acceptedTerms);
        if (result.error) throw result.error;
        if (result.confirmed) navigate('/onboarding', { replace: true });
        else { setMode('confirm'); setMessage('Check your inbox for a confirmation link. Confirm your email before logging in. If you already have an account, log in or reset your password.'); }
      } else if (mode === 'reset') {
        const result = await supabase.auth.resetPasswordForEmail(cleanEmail, { redirectTo: `${window.location.origin}/auth/reset-password` });
        if (result.error) throw result.error;
        setMessage('If this address has an account, you will receive a password reset link. Check your inbox and spam folder.');
      } else {
        const result = await supabase.auth.resend({ type: 'signup', email: cleanEmail, options: { emailRedirectTo: `${window.location.origin}/auth/callback` } });
        if (result.error) throw result.error;
        setMessage('Confirmation requested. Check your inbox and spam folder, and allow a minute before trying again.');
      }
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Unable to continue. Please try again.'); }
    finally { setBusy(false); }
  }

  if (!loading && user) return <Navigate to="/app" replace />;
  return <PublicShell title={mode === 'signup' ? 'A place for your next chapter.' : 'Make room for what matters.'}>
      <h2 className="text-2xl font-semibold tracking-tight">{mode === 'login' ? 'Welcome back' : mode === 'signup' ? 'Create your account' : mode === 'reset' ? 'Reset your password' : 'Confirm your email'}</h2>
      <p className="mb-7 mt-2 text-sm leading-6 text-white/70">{mode === 'signup' ? 'Create an account, confirm your email and set up your workspace. Choose your subscription in Settings.' : mode === 'confirm' ? 'Use the link in your inbox to confirm your email address.' : mode === 'reset' ? 'We’ll send a link to help you get back in.' : 'Your workspace is right where you left it.'}</p>
      <form onSubmit={submit} className="space-y-5">
        <fieldset disabled={busy || loading} className="space-y-5">
          <label className="block text-sm font-medium" htmlFor="email">Email<input id="email" type="email" autoComplete="email" required value={email} onChange={e => setEmail(e.target.value)} className={publicInput} /></label>
          {(mode === 'login' || mode === 'signup') && <label className="block text-sm font-medium" htmlFor="password">Password<input id="password" type="password" autoComplete={mode === 'signup' ? 'new-password' : 'current-password'} required minLength={mode === 'signup' ? 8 : undefined} value={password} onChange={e => setPassword(e.target.value)} className={publicInput} />{mode === 'signup' && <span className="mt-2 block text-xs text-white/60">Use at least 8 characters.</span>}</label>}
          {mode === 'signup' && <label className="flex items-start gap-3 text-sm leading-6 text-white/75"><input type="checkbox" required checked={acceptedTerms} onChange={event => setAcceptedTerms(event.target.checked)} className="mt-1.5 accent-blue-500" /><span>I have read and accept the <Link to="/terms" target="_blank" rel="noopener noreferrer" className="text-blue-200 underline">Terms of Service</Link> and acknowledge the <Link to="/privacy" target="_blank" rel="noopener noreferrer" className="text-blue-200 underline">Privacy Notice</Link>.</span></label>}
          {error && <p role="alert" className="rounded-xl border border-red-300/30 bg-red-950/50 p-3 text-sm text-red-100">{error}</p>}
          {message && <p role="status" className="rounded-xl border border-blue-300/30 bg-blue-950/50 p-3 text-sm leading-6 text-blue-100">{message}</p>}
          <button className={publicButton}>{busy || loading ? 'Please wait…' : mode === 'login' ? 'Log in' : mode === 'signup' ? 'Create account' : mode === 'reset' ? 'Send reset link' : 'Resend confirmation'}</button>
        </fieldset>
      </form>
      <div className="mt-6 flex flex-wrap justify-between gap-4 text-sm text-blue-200">
        <button disabled={busy} onClick={() => changeMode(mode === 'login' ? 'signup' : 'login')}>{mode === 'login' ? 'Create an account' : 'Back to log in'}</button>
        {mode === 'login' && <button disabled={busy} onClick={() => changeMode('reset')}>Forgot password?</button>}
        {mode === 'login' && <button disabled={busy} onClick={() => changeMode('confirm')}>Resend confirmation email</button>}
      </div>
  </PublicShell>;
}
