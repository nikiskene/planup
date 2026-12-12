# Tools: browser-only file compression

Tools contains the existing QR generator at `/qr` and Compress Files at `/tools/compress`. Existing QR links and optional QR saving continue to work. Compression does not use Supabase, remote processing, localStorage, IndexedDB, or file persistence. Input and output remain in memory until reset/navigation; only an explicit download writes a file through the browser. App authentication and workspace restrictions remain in place.

## Behavior

- 250 MiB input cap; PDFs and common video extensions/MIME types accepted. Device memory can impose lower practical limits.
- Video defaults to Smallest file: H.264 CRF 35, maximum long edge 854 px, even dimensions, at most 30 fps, AAC 64 kbps if audio exists, MP4 download. Balanced: CRF 30 / 1280 px / 96 kbps. High quality: CRF 25 / 1920 px / 128 kbps. No upscaling. Output savings depend on source; no promised ratio or target size.
- PDF default optimizes object streams with pdf-lib while retaining text and document features; reduction can be small. Signed PDFs should always be treated as unsigned copies after rewriting.
- Strong PDF compression requires an explicit checkbox acknowledging image-only pages and loss of selectable/searchable text, links, forms, accessibility tags and digital signatures. It renders one page at a time with PDF.js and JPEG encodes at 150/120/90 dpi and quality 0.8/0.65/0.45. Long edge capped at 3000 px. This is intentionally a lossy copy.
- Password-protected PDFs are rejected. Unsupported codecs/corrupt files show a recoverable error. If output is larger, only the original is offered and savings are not claimed.
- Cancel terminates the video worker or destroys the PDF rendering task. Reset and unmount revoke output URLs. No user filenames/bytes are logged or sent over the network.

## Build and hosting

`predev` and `prebuild` copy pinned engines, fonts and CMaps from npm into ignored `public/compression-engine/`. These are static program assets, not user uploads. Single-thread FFmpeg avoids cross-origin-isolation headers and stays compatible with existing sign-in flows. The ~32 MB video engine downloads when video compression starts. The core script is loaded through a local blob URL to work in Vite development and production. Dependencies and worker bundles are lazy-loaded.

No database migrations, Edge Functions, API keys or server processing required. Hosting must serve `.wasm` and `.mjs` files as assets, ahead of the SPA fallback. Open source notices/source links are at `/compression-licenses.html`; PDF dependency licenses are copied with static assets. FFmpeg core is GPL-2.0-or-later; keep its source/build links and license notice with distribution.

## Validation

- Production build and targeted ESLint pass.
- Four unit tests cover input boundaries, silent-video audio mapping, no upscaling, even video dimensions and output filenames.
- Real headless Chrome browser run: 5,603,230-byte one-page PDF → 61,597-byte PDF, reopened successfully; 3,597,338-byte silent WebM → 770,970-byte playable MP4, 854×480, 3.47 seconds. These are synthetic fixtures, not a guarantee for other files.
- The same browser checks also pass against a locally served production build, including compiled video and PDF workers.
- Browser checks cover strong and preserving PDF paths, video output playback, mobile overflow, cancellation, reset, invalid PDFs and zero POST/PUT/PATCH uploads, with external network requests blocked. No browser page errors.
- Project typecheck has the same 30 existing errors as the base commit, with no new error messages.

The local QA uses a temporary HTML mount to exercise the actual component without creating production accounts. This does not claim an authenticated production rollout or testing with the user's 60 MB source file.
