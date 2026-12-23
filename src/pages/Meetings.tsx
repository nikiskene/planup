import { useEffect, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';
import { useWorkspace } from '../contexts/WorkspaceContext';
import type { Json } from '../lib/types';
import { MeetingDocument, MeetingRecord, Passage, meetingDate, timestamp, transcriptText, meetingsClient } from '../lib/meetings';

const button = 'rounded-lg border px-3 py-2 text-sm disabled:opacity-40';
const field = 'w-full rounded-lg border p-2';
export default function Meetings() {
  const { user } = useAuth();
  const { activeWorkspaceId, membership } = useWorkspace();
  const [params, setParams] = useSearchParams();
  const [records, setRecords] = useState<MeetingRecord[]>([]);
  const [selected, setSelected] = useState<MeetingRecord | null>(null);
  const [draft, setDraft] = useState<MeetingDocument | null>(null);
  const [search, setSearch] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const [audio, setAudio] = useState('');
  const [editing, setEditing] = useState<Passage | null>(null);
  const [person, setPerson] = useState('');
  const [learn, setLearn] = useState(true);
  const [isMe, setIsMe] = useState(false);
  const [mergeSource, setMergeSource] = useState('');
  const [mergeTarget, setMergeTarget] = useState('');
  const audioRef = useRef<HTMLAudioElement>(null);
  const context = `${user?.id || ''}:${activeWorkspaceId || ''}`;
  const liveContext = useRef(context); liveContext.current = context;
  const dirty = !!draft && !!selected && JSON.stringify(draft) !== JSON.stringify(selected.document);
  const canWrite = ['owner', 'admin', 'contributor'].includes(membership?.role || '');
  const drafts = useRef(new Map<string, MeetingDocument>());
  const visible = selected?.workspace_id === activeWorkspaceId && selected?.created_by === user?.id;
  const liveMeetingID = useRef(selected?.id); liveMeetingID.current = selected?.id;
  if (draft && selected && visible) {
    if (dirty) drafts.current.set(`${context}:${selected.id}`, draft);
    else drafts.current.delete(`${context}:${selected.id}`);
  }

  function open(record: MeetingRecord) {
    if (dirty && !window.confirm('Keep these edits as a draft and open another meeting?')) return;
    setSelected(record); setDraft(drafts.current.get(`${context}:${record.id}`) || record.document);
    setAudio(''); setEditing(null); setParams({ meeting: record.id }); setError(''); setNotice('');
  }
  async function load() {
    if (!activeWorkspaceId || !user) return;
    const started = context;
    setBusy(true); setError('');
    try {
      const { data, error } = await meetingsClient.from('wrxs_meetings').select('*').eq('workspace_id', activeWorkspaceId).eq('created_by', user.id).order('updated_at', { ascending: false }).limit(200);
      if (error) throw error;
      if (liveContext.current !== started) return;
      const rows = (data || []) as unknown as MeetingRecord[];
      setRecords(rows);
      const requested = params.get('meeting')?.toLowerCase();
      const match = rows.find(r => r.id.toLowerCase() === requested);
      if (match) { setSelected(match); setDraft(drafts.current.get(`${started}:${match.id}`) || match.document); }
      else if (requested) setError('This meeting is not available in your account in this workspace.');
    } catch (e) { if (liveContext.current === started) setError(e instanceof Error ? e.message : 'Meetings could not load.'); }
    finally { if (liveContext.current === started) setBusy(false); }
  }
  useEffect(() => {
    setSelected(null); setDraft(null); setRecords([]); setAudio(''); setEditing(null); setError(''); setNotice('');
    void load();
  }, [context]); // Responses are pinned to this account and workspace.
  useEffect(() => {
    const warn = (event: BeforeUnloadEvent) => { if (dirty) event.preventDefault(); };
    window.addEventListener('beforeunload', warn); return () => window.removeEventListener('beforeunload', warn);
  }, [dirty]);

  async function save(document = draft) {
    if (!selected || !document || !activeWorkspaceId || !canWrite || busy) return;
    const started = context; setBusy(true); setError(''); setNotice('');
    try {
      const { data, error } = await meetingsClient.rpc('wrxs_save_meeting', { p_workspace: activeWorkspaceId, p_id: selected.id, p_expected: selected.revision, p_document: document as unknown as Json, p_audio_path: selected.audio_path });
      if (error) throw error;
      if (liveContext.current !== started) return;
      const row = data as unknown as MeetingRecord;
      drafts.current.delete(`${started}:${row.id}`); setSelected(row); setDraft(row.document);
      setRecords(current => current.map(r => r.id === row.id ? row : r)); setNotice('Saved. Open WRXS on your iPhone to sync changes and learn queued voice corrections.');
    } catch (e) { if (liveContext.current === started) setError((e as Error).message?.includes('meeting_conflict') ? 'This meeting changed elsewhere. Your edits are kept here. Export them before reloading the saved version.' : (e as Error).message || 'Save failed; your edits are kept.'); }
    finally { if (liveContext.current === started) setBusy(false); }
  }
  function download() {
    if (!draft) return;
    const blob = new Blob([`${draft.title}\n${meetingDate(draft)}\n\n${transcriptText(draft)}`], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob); const a = document.createElement('a'); a.href = url;
    a.download = `${draft.title.replace(/[^\p{L}\p{N} _-]/gu, '').slice(0, 100) || 'Transcript'}.txt`; a.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
  async function loadAudio() {
    if (!selected?.audio_path) return;
    const started = context; const meetingID = selected.id; setError('');
    const { data, error } = await supabase.storage.from('wrxs-meetings').createSignedUrl(selected.audio_path, 3600);
    if (liveContext.current !== started || liveMeetingID.current !== meetingID) return;
    if (error) setError(error.message); else setAudio(data.signedUrl);
  }
  async function summarize() {
    if (!selected || !activeWorkspaceId || busy || dirty) return;
    const started = context; setBusy(true); setError('');
    try {
      const { data, error } = await supabase.functions.invoke('wrxs-meeting-summary', { body: { id: selected.id, workspaceId: activeWorkspaceId, revision: selected.revision } });
      if (liveContext.current !== started) return;
      if (error) {
        const details = await error.context?.json?.().catch(() => null);
        if (details?.summary) setDraft(current => current ? { ...current, summary: details.summary } : current);
        throw new Error(details?.error || error.message);
      }
      const row = data.record as MeetingRecord; setSelected(row); setDraft(row.document); drafts.current.delete(`${started}:${row.id}`);
      setRecords(current => current.map(r => r.id === row.id ? row : r)); setNotice('AI draft generated and saved. Check it against the transcript.');
    } catch (e) { if (liveContext.current === started) setError((e as Error).message || 'Summary could not be generated.'); }
    finally { if (liveContext.current === started) setBusy(false); }
  }
  function applyPassage() {
    if (!editing || !draft) return;
    const name = person.trim() || draft.speakerNames[editing.speaker] || 'Unassigned';
    const existing = Object.keys(draft.speakerNames).find(id => draft.speakerNames[id].toLocaleLowerCase() === name.toLocaleLowerCase());
    const speaker = existing || `manual-${crypto.randomUUID()}`;
    const queue = (draft.pendingVoiceCorrections || []).filter(c => c.id !== editing.id);
    if (learn && editing.end - editing.start >= 3 && !editing.containsOverlap && editing.speaker !== 'overlap') queue.push({ id: editing.id, name, isMe });
    setDraft({ ...draft, summary: '', speakerNames: { ...draft.speakerNames, [speaker]: name }, lines: draft.lines.map(l => l.id === editing.id ? { ...editing, speaker } : l), pendingVoiceCorrections: queue });
    setEditing(null); setNotice('Passage updated. Save changes to sync it to iOS.');
  }
  return <div className="mx-auto max-w-7xl p-4 md:p-8">
    <div className="mb-6 flex items-start justify-between gap-4"><div><h1 className="text-3xl font-semibold">Meetings</h1><p className="mt-2 text-gray-600">Record in iOS. Work with the recording and words here.</p></div><button className={button} disabled={busy} onClick={() => { if (!dirty || window.confirm('Your unsaved draft will be kept. Reload saved meetings?')) void load(); }}>Refresh</button></div>
    <p className="mb-4 text-sm text-gray-600">Only meetings you make available on the web in iOS appear here. They are private to your account in this workspace. Showing your 200 most recently updated meetings.</p>
    {error && <p role="alert" className="mb-4 rounded-lg bg-red-50 p-3 text-red-800">{error}</p>}
    {notice && <p role="status" className="mb-4 rounded-lg bg-indigo-50 p-3">{notice}</p>}
    <div className="grid gap-6 lg:grid-cols-[280px_1fr]"><aside><input aria-label="Search meetings" className={field} placeholder="Search meetings" value={search} onChange={e => setSearch(e.target.value)} /><div className="mt-3 space-y-2">{records.filter(r => `${r.document.title} ${transcriptText(r.document)}`.toLocaleLowerCase().includes(search.toLocaleLowerCase())).map(r => <button key={r.id} disabled={busy} onClick={() => open(r)} className={`w-full rounded-xl border p-3 text-left ${selected?.id === r.id ? 'border-indigo-500 bg-indigo-50' : 'bg-white'}`}><strong className="block">{r.document.title}</strong><span className="text-xs text-gray-500">{meetingDate(r.document)} · {timestamp(r.document.duration)}</span></button>)}{!records.length && <p className="p-4 text-gray-500">{busy ? 'Loading meetings…' : 'Open a meeting in iOS and choose “Make available in this workspace on the web”.'}</p>}</div></aside>
    {draft && selected && visible ? <main className="min-w-0 space-y-6"><div className="rounded-xl border bg-white p-5"><input aria-label="Meeting title" disabled={!canWrite || busy} className={`${field} text-xl font-semibold`} value={draft.title} onChange={e => setDraft({ ...draft, title: e.target.value })} /><div className="mt-4 flex flex-wrap gap-2"><button className={button} onClick={download}>Export transcript (.txt)</button><button className={button} onClick={() => { navigator.clipboard.writeText(transcriptText(draft)).then(() => setNotice('Transcript copied.')).catch(() => setError('Copy was unavailable. Export the transcript instead.')); }}>Copy transcript</button><button className={`${button} bg-indigo-600 text-white`} disabled={!canWrite || !dirty || busy} onClick={() => void save()}>{busy ? 'Working…' : 'Save changes'}</button>{dirty && <><span className="self-center text-sm text-amber-700">Unsaved edits</span><button className={button} disabled={busy} onClick={() => { if (window.confirm('Discard this unsaved draft and reload the saved meeting? Export it first if you need to keep it.')) { drafts.current.delete(`${context}:${selected.id}`); setDraft(selected.document); void load(); } }}>Discard draft and reload</button></>}</div>
    {selected.audio_path && <div className="mt-4"><button className={button} onClick={() => void loadAudio()}>{audio ? 'Refresh recording link' : 'Load recording'}</button>{audio && <><audio ref={audioRef} controls preload="metadata" src={audio} className="mt-3 w-full" onError={() => setError('The recording link may have expired. Refresh the recording link to retry.')} /><a href={audio} target="_blank" rel="noreferrer" className="mt-2 inline-block text-sm text-indigo-700">Open / download recording</a></>}</div>}</div>
    <section className="rounded-xl border bg-white p-5"><h2 className="text-lg font-semibold">Summary</h2><textarea aria-label="Meeting summary" disabled={!canWrite || busy} className={`${field} mt-3 min-h-40`} value={draft.summary || ''} onChange={e => setDraft({ ...draft, summary: e.target.value })} /><button className={`${button} mt-3`} disabled={busy || dirty || !canWrite || !draft.lines.length} onClick={() => void summarize()}>Generate AI summary</button><p className="mt-2 text-xs text-gray-500">Generating sends this transcript to the configured OpenAI service. Save edits first. You can also edit a summary here or sync an on-device iOS summary.</p></section>
    <section className="rounded-xl border bg-white p-5"><h2 className="text-lg font-semibold">Speakers</h2><div className="mt-3 grid gap-3 sm:grid-cols-2">{Object.entries(draft.speakerNames).map(([id, name]) => <label key={id} className="text-sm">{name}<input aria-label={`Name for ${name}`} disabled={!canWrite || busy} className={field} value={name} onChange={e => setDraft({ ...draft, summary: '', speakerNames: { ...draft.speakerNames, [id]: e.target.value } })} /></label>)}</div><p className="mt-3 text-xs text-gray-500">Renaming changes every passage with that label. Use Edit passage to correct one passage and teach the voice on iOS.</p><div className="mt-3 flex flex-wrap gap-2"><select aria-label="Speaker to merge" className={button} value={mergeSource} onChange={e => setMergeSource(e.target.value)}><option value="">Merge speaker…</option>{Object.entries(draft.speakerNames).map(([id, name]) => <option key={id} value={id}>{name}</option>)}</select><select aria-label="Merge into speaker" className={button} value={mergeTarget} onChange={e => setMergeTarget(e.target.value)}><option value="">Into…</option>{Object.entries(draft.speakerNames).filter(([id]) => id !== mergeSource).map(([id, name]) => <option key={id} value={id}>{name}</option>)}</select><button className={button} disabled={!canWrite || busy || !mergeSource || !mergeTarget || mergeSource === mergeTarget} onClick={() => { const names = { ...draft.speakerNames }; delete names[mergeSource]; const affected = new Set(draft.lines.filter(l => l.speaker === mergeSource).map(l => l.id)); setDraft({ ...draft, summary: '', speakerNames: names, lines: draft.lines.map(l => affected.has(l.id) ? { ...l, speaker: mergeTarget } : l), pendingVoiceCorrections: draft.pendingVoiceCorrections?.filter(c => !affected.has(c.id)) }); setMergeSource(''); setMergeTarget(''); }}>Merge labels</button></div></section>
    <section className="rounded-xl border bg-white p-5"><h2 className="text-lg font-semibold">Transcript</h2>{!draft.lines.length && <p className="mt-3 text-gray-500">Transcribe this recording in iOS, then sync it.</p>}{draft.lines.map(line => <article key={line.id} className="border-b py-4 last:border-0"><div className="flex flex-wrap items-center gap-3 text-sm"><button className="font-mono text-indigo-700" disabled={!audio} onClick={() => { if (audioRef.current) { audioRef.current.currentTime = line.start; void audioRef.current.play().catch(() => setError('Press play on the recording to start playback.')); } }}>{timestamp(line.start)}</button><strong>{draft.speakerNames[line.speaker] || 'Unassigned'}</strong><button className="ml-auto text-indigo-700" disabled={busy || !canWrite} onClick={() => { setEditing({ ...line }); setPerson(draft.speakerNames[line.speaker] || ''); setLearn(line.end - line.start >= 3 && !line.containsOverlap && line.speaker !== 'overlap'); setIsMe(false); }}>Edit passage</button></div><p className="mt-2 whitespace-pre-wrap">{line.text}</p></article>)}</section>
    <section className="rounded-xl border bg-white p-5"><h2 className="text-lg font-semibold">Outcomes</h2>{(draft.outcomes || []).map((outcome, i) => <div key={outcome.id} className="mt-3 flex gap-2"><input type="checkbox" aria-label={`Complete ${outcome.text}`} disabled={!canWrite || busy} checked={outcome.completed} onChange={e => setDraft({ ...draft, outcomes: draft.outcomes?.map((o, j) => j === i ? { ...o, completed: e.target.checked } : o) })} /><div><strong>{outcome.kind}</strong><input aria-label="Outcome text" className={field} disabled={!canWrite || busy} value={outcome.text} onChange={e => setDraft({ ...draft, outcomes: draft.outcomes?.map((o, j) => j === i ? { ...o, text: e.target.value } : o) })} />{outcome.quote && <blockquote className="mt-1 text-sm text-gray-500">{outcome.quote}</blockquote>}</div></div>)}<button className={`${button} mt-3`} disabled={!canWrite || busy} onClick={() => setDraft({ ...draft, outcomes: [...(draft.outcomes || []), { id: crypto.randomUUID(), kind: 'Action', text: '', completed: false }] })}>Add action</button></section>
    <section className="rounded-xl border bg-white p-5"><h2 className="text-lg font-semibold">Notes</h2><textarea aria-label="Meeting notes" className={`${field} mt-3 min-h-32`} disabled={!canWrite || busy} value={draft.notes || ''} onChange={e => setDraft({ ...draft, notes: e.target.value })} /><button className={`${button} mt-3`} disabled={!dirty || busy || !canWrite} onClick={() => void save()}>Save changes</button></section>
    </main> : <div className="rounded-xl border bg-white p-8 text-gray-500">Select a meeting to play the recording, edit speakers, export text and work with outcomes.</div>}
    </div>
    {editing && <div role="dialog" aria-modal="true" aria-label="Edit transcript passage" className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4"><div className="w-full max-w-xl space-y-4 rounded-xl bg-white p-6"><h2 className="text-xl font-semibold">Edit passage · {timestamp(editing.start)}</h2><label className="block">Speaker name<input className={field} value={person} list="meeting-speaker-names" onChange={e => setPerson(e.target.value)} /></label><datalist id="meeting-speaker-names">{Object.values(draft?.speakerNames || {}).map((n, i) => <option key={i} value={n} />)}</datalist><textarea aria-label="Passage text" className={`${field} min-h-40`} value={editing.text} onChange={e => setEditing({ ...editing, text: e.target.value })} /><label className="block"><input type="checkbox" checked={learn} disabled={editing.end - editing.start < 3 || editing.containsOverlap || editing.speaker === 'overlap'} onChange={e => setLearn(e.target.checked)} /> Learn this voice on my iPhone after syncing</label><label className="block"><input type="checkbox" checked={isMe} onChange={e => setIsMe(e.target.checked)} /> This is me</label><p className="text-xs text-gray-500">Confirm that only this person speaks throughout the passage. Voice learning needs at least three seconds of clear speech. Voice profiles remain on your iPhone.</p><div className="flex gap-2"><button className={button} onClick={() => setEditing(null)}>Cancel</button><button className={button} disabled={!person.trim() || !editing.text.trim()} onClick={applyPassage}>Apply passage edit</button></div></div></div>}
  </div>;
}
