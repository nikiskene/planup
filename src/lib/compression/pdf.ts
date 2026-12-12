import { PDFDocument } from 'pdf-lib';
import { presets, type Quality } from './options';

export async function compressPdf(file: File, quality: Quality, flatten: boolean, signal: AbortSignal, progress: (value: number, message: string) => void): Promise<Blob> {
  signal.throwIfAborted();
  progress(0, 'Reading PDF…');
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (!flatten) {
    const doc = await PDFDocument.load(bytes);
    signal.throwIfAborted();
    progress(50, 'Optimizing PDF…');
    const result = await doc.save({ useObjectStreams: true });
    signal.throwIfAborted();
    return new Blob([result], { type: 'application/pdf' });
  }
  const pdfjs = await import('pdfjs-dist');
  const worker = await import('pdfjs-dist/build/pdf.worker.min.mjs?url');
  pdfjs.GlobalWorkerOptions.workerSrc = worker.default;
  signal.throwIfAborted();
  const task = pdfjs.getDocument({ data: bytes, isEvalSupported: false, useSystemFonts: true,
    cMapUrl: '/compression-engine/cmaps/', cMapPacked: true, standardFontDataUrl: '/compression-engine/standard_fonts/' });
  const stop = () => { void task.destroy(); };
  signal.addEventListener('abort', stop, { once: true });
  let canvas: HTMLCanvasElement | undefined;
  try {
    const source = await task.promise;
    const output = await PDFDocument.create();
    const preset = presets[quality];
    for (let n = 1; n <= source.numPages; n++) {
      signal.throwIfAborted();
      const page = await source.getPage(n);
      const original = page.getViewport({ scale: 1 });
      // Bound the canvas working memory even for unusually large page dimensions.
      const scale = Math.min(preset.dpi / 72, 3000 / Math.max(original.width, original.height));
      const viewport = page.getViewport({ scale });
      canvas = document.createElement('canvas');
      canvas.width = Math.ceil(viewport.width); canvas.height = Math.ceil(viewport.height);
      const context = canvas.getContext('2d');
      if (!context) throw new Error('Your browser cannot render this PDF.');
      await page.render({ canvasContext: context, viewport, background: '#ffffff' }).promise;
      signal.throwIfAborted();
      const jpeg = await new Promise<Blob>((resolve, reject) => canvas!.toBlob(blob => blob ? resolve(blob) : reject(new Error('Unable to compress this page.')), 'image/jpeg', preset.jpeg));
      const image = await output.embedJpg(await jpeg.arrayBuffer());
      output.addPage([original.width, original.height]).drawImage(image, { x: 0, y: 0, width: original.width, height: original.height });
      canvas.width = 0; canvas.height = 0;
      page.cleanup();
      progress(Math.round(n / source.numPages * 95), `Compressing page ${n} of ${source.numPages}…`);
      await new Promise(resolve => setTimeout(resolve, 0));
    }
    signal.throwIfAborted();
    const result = await output.save({ useObjectStreams: true });
    signal.throwIfAborted();
    return new Blob([result], { type: 'application/pdf' });
  } finally {
    if (canvas) { canvas.width = 0; canvas.height = 0; }
    signal.removeEventListener('abort', stop);
    await task.destroy();
  }
}
