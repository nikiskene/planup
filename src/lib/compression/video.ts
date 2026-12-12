import { FFmpeg } from '@ffmpeg/ffmpeg';
import { videoArgs, type Quality } from './options';

export async function compressVideo(file: File, quality: Quality, signal: AbortSignal, progress: (value: number, message: string) => void): Promise<Blob> {
  const engine = new FFmpeg();
  let coreUrl: string | undefined;
  const stop = () => engine.terminate();
  signal.addEventListener('abort', stop, { once: true });
  try {
    signal.throwIfAborted();
    progress(0, 'Loading video engine…');
    const response = await fetch('/compression-engine/ffmpeg-core.js', { signal });
    if (!response.ok) throw new Error('Unable to load the video engine.');
    coreUrl = URL.createObjectURL(new Blob([await response.text()], { type: 'text/javascript' }));
    await engine.load({ coreURL: coreUrl, wasmURL: new URL('/compression-engine/ffmpeg-core.wasm', location.origin).href });
    signal.throwIfAborted();
    const ext = file.name.match(/\.([a-z0-9]+)$/i)?.[1] || 'video';
    const input = `input.${ext}`;
    await engine.writeFile(input, new Uint8Array(await file.arrayBuffer()));
    signal.throwIfAborted();
    engine.on('progress', ({ progress: value }) => progress(Math.max(0, Math.min(99, Math.round(value * 100))), 'Compressing video… Keep this tab open.'));
    progress(0, 'Compressing video… Keep this tab open.');
    const exit = await engine.exec(videoArgs(input, quality));
    if (exit !== 0) throw new Error('Unable to compress this video. Try another format or a smaller file.');
    signal.throwIfAborted();
    const data = await engine.readFile('compressed.mp4');
    if (!(data instanceof Uint8Array) || !data.length) throw new Error('No video was produced. Try another file.');
    return new Blob([data], { type: 'video/mp4' });
  } finally {
    signal.removeEventListener('abort', stop);
    engine.terminate();
    if (coreUrl) URL.revokeObjectURL(coreUrl);
  }
}
