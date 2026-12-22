import { useState } from 'react';
import { Navigate, useNavigate } from 'react-router-dom';
import { ChevronRight, Plus } from 'lucide-react';
import { useWorkspace } from '../contexts/WorkspaceContext';
import PublicShell, { publicButton, publicInput } from '../components/brand/PublicShell';

export default function WorkspaceSwitcher() {
  const { workspaces, activeWorkspaceId, setActiveWorkspaceId, createWorkspace, loading, error, refreshWorkspaces } = useWorkspace();
  const [creating, setCreating] = useState(false);
  const [showForm, setShowForm] = useState(false);
  const [name, setName] = useState('');
  const [failure, setFailure] = useState('');
  const navigate = useNavigate();
  function select(id: string) { setActiveWorkspaceId(id); navigate('/app', { replace: true }); }
  async function create(event: React.FormEvent) {
    event.preventDefault(); if (creating || !name.trim()) return;
    setCreating(true); setFailure('');
    try {
      const id = await createWorkspace(name.trim());
      if (!id) throw new Error('Unable to create your workspace. Please try again.');
      select(id);
    } catch (cause) { setFailure(cause instanceof Error ? cause.message : 'Unable to create your workspace.'); }
    finally { setCreating(false); }
  }
  if (!loading && !error && !workspaces.length) return <Navigate to="/onboarding" replace />;
  return <PublicShell title="Pick up where you left off." description="Each workspace keeps its own tasks, notes, relationships, collaborators and subscription.">
    <h2 className="text-2xl font-semibold">Your workspaces</h2>
    {loading ? <p role="status" className="mt-6 text-white/70">Loading your workspaces…</p> : <>
      {error && <div role="alert" className="mt-5 text-sm text-red-200"><p>{error}</p><button onClick={() => refreshWorkspaces()} className="mt-3 underline">Try again</button></div>}
      <div className="mt-5 divide-y divide-white/15">{workspaces.map(workspace => <button key={workspace.id} disabled={creating} onClick={() => select(workspace.id)} className="flex w-full items-center justify-between gap-4 rounded-lg px-2 py-4 text-left hover:bg-white/10"><span><span className="block font-medium">{workspace.name}</span>{workspace.id === activeWorkspaceId && <span className="mt-1 block text-xs text-blue-200">Current workspace</span>}</span><ChevronRight size={18} /></button>)}</div>
      {showForm ? <form onSubmit={create} className="mt-6 space-y-4"><label htmlFor="new-workspace" className="block text-sm">Workspace name<input id="new-workspace" autoFocus required maxLength={100} value={name} onChange={event => setName(event.target.value)} disabled={creating} className={publicInput} /></label>{failure && <p role="alert" className="text-sm text-red-200">{failure}</p>}<button disabled={creating || !name.trim()} className={publicButton}>{creating ? 'Creating…' : 'Create workspace'}</button><button type="button" disabled={creating} onClick={() => setShowForm(false)} className="text-sm text-blue-200">Cancel</button></form> : <button onClick={() => setShowForm(true)} className="mt-6 inline-flex items-center gap-2 text-sm text-blue-200"><Plus size={18} /> Create another workspace</button>}
    </>}
  </PublicShell>;
}
