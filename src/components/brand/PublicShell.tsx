import type { ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { BrandBackground, BrandLogo } from './BrandAssets';

export const publicInput = 'mt-2 w-full rounded-xl border border-white/25 bg-slate-950/60 px-4 py-3 text-white placeholder:text-slate-400 focus:border-blue-300 focus:outline-none focus:ring-2 focus:ring-blue-300/40 disabled:opacity-60';
export const publicButton = 'w-full rounded-xl bg-blue-600 px-4 py-3 font-semibold text-white transition hover:bg-blue-500 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-blue-300 disabled:cursor-wait disabled:opacity-60';

export default function PublicShell({ children, eyebrow = 'A little order. A clearer day.', title = 'Make room for what matters.', description = 'Your tasks, notes, relationships and next steps, together in one workspace.' }: { children: ReactNode; eyebrow?: string; title?: string; description?: string }) {
  return <div className="relative isolate flex min-h-[100svh] flex-col bg-slate-950 text-white [color-scheme:dark]">
    <BrandBackground />
    <header className="mx-auto flex w-full max-w-6xl items-center justify-between gap-5 px-6 py-6">
      <Link to="/" aria-label="wrxs home"><BrandLogo /></Link>
      <Link to="/" className="text-sm text-white/80 hover:text-white">Back to home <span aria-hidden="true">↗</span></Link>
    </header>
    <main className="mx-auto grid w-full max-w-6xl flex-1 items-center gap-8 px-6 py-8 md:grid-cols-2 md:gap-16 md:py-16">
      <div className="max-w-lg"><p className="text-xs font-semibold uppercase tracking-[0.2em] text-blue-200">{eyebrow}</p><h1 className="mt-5 text-4xl font-semibold leading-tight tracking-tight sm:text-5xl">{title}</h1><p className="mt-5 max-w-md text-base leading-7 text-white/75">{description}</p></div>
      <div className="w-full max-w-lg justify-self-end rounded-3xl border border-white/20 bg-slate-950/75 p-6 shadow-2xl shadow-black/25 backdrop-blur-md sm:p-9">{children}</div>
    </main>
    <footer className="mx-auto flex w-full max-w-6xl flex-wrap items-center justify-between gap-4 px-6 py-7 text-xs text-white/70"><span>Your workspace, wherever you work.</span><nav aria-label="Legal and support" className="flex flex-wrap gap-5"><Link to="/privacy">Privacy</Link><Link to="/terms">Terms</Link><Link to="/legal-notice">Legal notice</Link><a href="mailto:wrxs@iacy.com">Support</a></nav></footer>
  </div>;
}
