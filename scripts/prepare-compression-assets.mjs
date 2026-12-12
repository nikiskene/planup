import { cp, mkdir } from 'node:fs/promises';
const target = new URL('../public/compression-engine/', import.meta.url);
await mkdir(target, { recursive: true });
for (const name of ['ffmpeg-core.js', 'ffmpeg-core.wasm']) {
  await cp(new URL(`../node_modules/@ffmpeg/core/dist/esm/${name}`, import.meta.url), new URL(name, target));
}
for (const name of ['cmaps', 'standard_fonts']) {
  await cp(new URL(`../node_modules/pdfjs-dist/${name}`, import.meta.url), new URL(name, target), { recursive: true });
}

await cp(new URL('../node_modules/pdfjs-dist/LICENSE', import.meta.url), new URL('PDFJS-LICENSE', target));
await cp(new URL('../node_modules/pdf-lib/LICENSE.md', import.meta.url), new URL('PDFLIB-LICENSE', target));
