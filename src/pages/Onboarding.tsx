import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useWorkspace } from '../contexts/WorkspaceContext';
import PublicShell, { publicButton, publicInput } from '../components/brand/PublicShell';

export default function Onboarding() {
  const [name, setName] = useState('My workspace');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const { createWorkspace, setActiveWorkspaceId } = useWorkspace();
  const navigate = useNavigate();
  async function submit(event: React.FormEvent) {
    event.preventDefault();
    if (busy || !name.trim()) return;
    setBusy(true); setError('');
    try {
      const id = await createWorkspace(name.trim());
      if (!id) throw new Error('Your workspace could not be created. Please try again.');
      setActiveWorkspaceId(id);
      setTimeout(() => navigate('/app', { replace: true }), 0);
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Unable to create your workspace.'); }
    finally { setBusy(false); }
  }
  return <PublicShell eyebrow="Your space to get things moving" title="Start with a workspace." description="Keep work and personal life in separate spaces, or bring your team together around the same tasks, notes and relationships.">
    <h2 className="text-2xl font-semibold">Create your workspace</h2><p className="mt-3 text-sm leading-6 text-white/70">Choose a name you recognise. You can rename it and add collaborators later in Settings.</p>
    <form onSubmit={submit} className="mt-6 space-y-5"><label htmlFor="workspace-name" className="block text-sm font-medium">Workspace name<input id="workspace-name" required maxLength={100} disabled={busy} value={name} onChange={event => setName(event.target.value)} className={publicInput} autoComplete="organization" /></label>{error && <p role="alert" className="text-sm text-red-200">{error}</p>}<button disabled={busy || !name.trim()} className={publicButton}>{busy ? 'Creating workspace…' : 'Create workspace'}</button></form>
    <p className="mt-5 text-xs leading-5 text-white/60">One subscription covers one workspace: US $4/month or $40/year. Choose your plan in Settings.</p>
  </PublicShell>;
}
