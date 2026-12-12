import { useEffect, useRef, useState } from 'react';
import { Download, FileDown, Lock, X } from 'lucide-react';
import { downloadName, fileKind, formatSize, presets, type Quality } from '../../lib/compression/options';

type Result = { url: string; size: number; name: string; smaller: boolean };
const button = 'inline-flex items-center justify-center gap-2 rounded-xl bg-gray-950 px-5 py-3 text-sm font-medium text-white disabled:opacity-40';
export default function CompressFiles() {
  const [file, setFile] = useState<File | null>(null);
  const [quality, setQuality] = useState<Quality>('smallest');
  const [flatten, setFlatten] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [status, setStatus] = useState('');
  const [progress, setProgress] = useState(0);
  const [result, setResult] = useState<Result | null>(null);
  const run = useRef<AbortController | null>(null);
  const resultUrl = useRef<string | null>(null);
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => () => {
    run.current?.abort();
    if (resultUrl.current) URL.revokeObjectURL(resultUrl.current);
  }, []);
  const clearResult = () => {
    if (resultUrl.current) URL.revokeObjectURL(resultUrl.current);
    resultUrl.current = null; setResult(null);
  };
  function choose(candidate?: File) {
    if (run.current) return;
    clearResult(); setError(''); setStatus(''); setProgress(0); setFile(null); setFlatten(false);
    if (!candidate) return;
    try { fileKind(candidate); setFile(candidate); }
    catch (e) { setError(e instanceof Error ? e.message : 'Choose another file.'); }
  }
  function reset() {
    run.current?.abort(); run.current = null;
    clearResult(); setFile(null); setBusy(false); setStatus(''); setProgress(0); setError(''); setFlatten(false);
    if (input.current) input.current.value = '';
  }
  async function compress() {
    if (!file || run.current) return;
    const controller = new AbortController(); run.current = controller;
    clearResult(); setBusy(true); setError(''); setProgress(0);
    const update = (value: number, message: string) => {
      if (run.current === controller) { setProgress(value); setStatus(message); }
    };
    try {
      const kind = fileKind(file);
      const blob = kind === 'video'
        ? await (await import('../../lib/compression/video')).compressVideo(file, quality, controller.signal, update)
        : await (await import('../../lib/compression/pdf')).compressPdf(file, quality, flatten, controller.signal, update);
      if (run.current !== controller || controller.signal.aborted) return;
      const smaller = blob.size < file.size;
      const url = URL.createObjectURL(smaller ? blob : file); resultUrl.current = url;
      setResult({ url, size: smaller ? blob.size : file.size, name: smaller ? downloadName(file.name, kind === 'video' ? 'mp4' : 'pdf') : file.name, smaller });
      setProgress(100); setStatus('Ready to download.');
    } catch (e) {
      if (run.current !== controller || controller.signal.aborted) return;
      const message = e instanceof Error ? e.message : '';
      setError(/encrypt|password/i.test(message) ? 'Password-protected PDFs are not supported. Choose an unlocked copy.' : 'Unable to compress this file. It may be damaged, unsupported, or too large for this device. Try a smaller file.');
      setStatus('');
    } finally {
      if (run.current === controller) { run.current = null; setBusy(false); }
    }
  }
  const pdf = file ? fileKind(file) === 'pdf' : false;
  return <div className="mx-auto max-w-3xl space-y-6">
    <header><p className="text-xs font-semibold uppercase tracking-widest text-gray-400">Tools</p><h1 className="mt-2 text-3xl font-bold text-gray-950">Smaller files. Ready to share.</h1><p className="mt-2 text-gray-500">Compress a PDF or video and download the result.</p></header>
    <div className="flex items-center gap-2 rounded-xl bg-emerald-50 p-4 text-sm text-emerald-900"><Lock size={18} className="shrink-0" /><p>Processed on your device. Never uploaded or saved to WRXS.</p></div>
    <section className="space-y-6 rounded-2xl border border-gray-200 bg-white p-5 sm:p-8">
      <label onDragOver={e => e.preventDefault()} onDrop={e => { e.preventDefault(); if (!busy) choose(e.dataTransfer.files[0]); }} className={`flex flex-col items-center gap-3 rounded-xl border-2 border-dashed border-gray-200 bg-gray-50 p-8 text-center ${busy ? 'opacity-50' : 'cursor-pointer hover:border-gray-400'}`}>
        <FileDown size={32} className="text-gray-500" /><span className="break-all font-medium text-gray-900">{file ? file.name : 'Choose a PDF or video'}</span><span className="text-sm text-gray-500">{file ? formatSize(file.size) + ' · Choose another file' : 'Drop a file here or click to browse · Up to 250 MB'}</span>
        <input ref={input} aria-label="Choose a PDF or video" type="file" accept="application/pdf,video/*,.pdf,.mp4,.mov,.m4v,.webm,.mkv,.avi" disabled={busy} className="sr-only" onChange={e => { choose(e.target.files?.[0]); e.target.value = ''; }} />
      </label>
      <fieldset disabled={busy} className="space-y-3"><legend className="mb-3 text-sm font-semibold text-gray-900">Compression</legend><div className="grid grid-cols-1 gap-2 sm:grid-cols-3">{(Object.keys(presets) as Quality[]).map(key => <label key={key} className={`cursor-pointer rounded-xl border p-3 text-sm ${quality === key ? 'border-gray-950 bg-gray-50' : 'border-gray-200'}`}><input className="mr-2 accent-gray-950" type="radio" name="quality" value={key} checked={quality === key} onChange={() => { setQuality(key); clearResult(); }} />{presets[key].label}</label>)}</div>
      {pdf ? <label className="flex items-start gap-3 rounded-xl bg-amber-50 p-4 text-sm text-amber-950"><input type="checkbox" checked={flatten} className="mt-1" onChange={e => { setFlatten(e.target.checked); clearResult(); }} /><span><strong>Stronger PDF compression</strong><br />Turns pages into images. Text will no longer be selectable or searchable; links, forms, accessibility tags and digital signatures will not be preserved. Leave this off to preserve the document; savings may be modest.</span></label> : <p className="text-sm text-gray-500">Smallest file reduces video detail and resolution for easier sharing. Output: MP4, up to 30 fps. Actual savings depend on your original.</p>}
      </fieldset>
      <p className="text-xs text-gray-500">Large files can take several minutes, especially on phones. Keep this tab open. Reset or leave this page to clear the tool’s working files; your original stays on your device.</p>
      {error && <p role="alert" className="rounded-xl bg-red-50 p-4 text-sm text-red-700">{error}</p>}
      {busy && <div role="status" className="space-y-2"><p className="text-sm text-gray-600">{status}</p><progress aria-label="Compression progress" value={progress} max={100} className="h-2 w-full accent-gray-950" /></div>}
      {result && file && <div role="status" className="space-y-4 rounded-xl bg-gray-50 p-5"><div className="flex flex-wrap items-baseline gap-3"><span className="text-gray-400">{formatSize(file.size)}</span><span aria-hidden="true">→</span><strong className="text-2xl text-gray-950">{formatSize(result.size)}</strong>{result.smaller && <span className="rounded-full bg-emerald-100 px-3 py-1 text-sm font-medium text-emerald-800">{((1 - result.size / file.size) * 100).toFixed(1)}% smaller</span>}</div>{!result.smaller && <p className="text-sm text-gray-600">This file did not get smaller with these settings. Your original is available below. {pdf && !flatten ? 'Try stronger PDF compression for greater savings.' : 'Try a stronger compression setting, if available.'}</p>}<a className={button} href={result.url} download={result.name}><Download size={17} />{result.smaller ? 'Download smaller file' : 'Download original'}</a></div>}
      <div className="flex flex-wrap gap-3"><button className={button} disabled={!file || busy} onClick={compress}>{busy ? 'Compressing…' : 'Compress file'}</button>{(file || busy) && <button className="inline-flex items-center gap-2 rounded-xl border border-gray-200 px-4 py-3 text-sm" onClick={reset}><X size={16} />{busy ? 'Cancel and clear' : 'Reset and clear'}</button>}</div>
    </section>
    <p className="text-xs text-gray-400">Powered by <a className="underline" href="/compression-licenses.html" target="_blank" rel="noreferrer">open source compression software</a>.</p>
  </div>;
}
