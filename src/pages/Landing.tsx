import { Link } from 'react-router-dom';
import { ArrowRight, Check, CheckSquare, FileText, Users, Briefcase, QrCode, ShoppingCart, CalendarDays, WifiOff, Send, BarChart3, Search, Mail, FileDown, ShieldCheck } from 'lucide-react';
import { BrandBackground, BrandLogo } from '../components/brand/BrandAssets';
import { useAuth } from '../contexts/AuthContext';

const features = [
  { icon: CheckSquare, title: 'Today & tasks', text: 'See what needs attention, capture the next action, set priorities and due dates, and connect follow-ups to the people and opportunities behind them.' },
  { icon: FileText, title: 'Notes that stay connected', text: 'Capture ideas, organise notes by category and link them to tasks. Search your notes when a thought becomes something you need to act on.' },
  { icon: Users, title: 'People & companies', text: 'Keep contact details, companies, tags, relationship stages and conversation history together. Find the context before your next conversation.' },
  { icon: Briefcase, title: 'Opportunities & follow-ups', text: 'Track deals with their contacts and companies. Record interactions and keep the next step close to the relationship.' },
  { icon: Search, title: 'Prospect search', text: 'Find professional prospects, save searches, organise selected leads and request work email details before adding people to your workspace CRM.' },
  { icon: Send, title: 'Campaigns & pipelines', text: 'Prepare regular, A/B and multistage email campaigns. Manage audiences, messages, schedules and pipeline stages from one place.' },
  { icon: BarChart3, title: 'Campaign analytics', text: 'Compare campaign results, review recorded opens and clicks, attributed replies and outcomes, and export your results. Tracking coverage varies by mailbox and recipient.' },
  { icon: Mail, title: 'Your mailbox. Your sending identity.', text: 'Connect your own Microsoft mailbox, manage its signature and send campaigns from your account. Your login address and sending mailbox can be different.' },
  { icon: Mail, title: 'BCC capture for your CRM', text: 'Choose a workspace @wrxs.cc capture ID. BCC it from your confirmed account email to add recipients and email history. Capture IDs are receive-only routes, not ordinary mailboxes.' },
  { icon: CalendarDays, title: 'Recurring dues', text: 'Keep recurring obligations by category, track due dates and record payments. Bring the everyday commitments into the same workspace.' },
  { icon: ShoppingCart, title: 'Shared shopping lists', text: 'Share lists, check off what is bought and keep items for reuse. Give someone shopping-only access when that is all they need.' },
  { icon: QrCode, title: 'QR codes', text: 'Create, customise, save and download static QR codes for websites, contact details, Wi-Fi, email, calendar events and more. Generate the code directly in your browser.' },
  { icon: FileDown, title: 'PDF & video compression', text: 'Reduce files locally in your browser without uploading them to a compression service. Choose the size and quality trade-off; savings depend on the original file.' },
  { icon: WifiOff, title: 'Offline tasks & notes', text: 'After an initial sync on your device, keep working on tasks and notes offline. Changes wait for a connection, with conflicting edits preserved in Lost & Found.' },
  { icon: ShieldCheck, title: 'Separate spaces. Clear access.', text: 'Keep different contexts in different workspaces. Manage collaborators, roles and permissions, including viewer and shopping-only access.' },
];

export default function Landing() {
  const { user } = useAuth();
  return (
    <div className="min-h-screen bg-stone-50 text-slate-950">
      <main>
      <div className="relative isolate flex min-h-[100svh] flex-col overflow-hidden text-white">
      <BrandBackground />
      <header className="mx-auto flex w-full max-w-6xl items-center justify-between px-6 py-6">
        <Link to="/" aria-label="wrxs home" className="inline-flex"><BrandLogo /></Link>
        <nav aria-label="Main navigation" className="flex items-center gap-5 text-sm font-medium">
          <a href="#features" className="hidden sm:block">Features</a><a href="#about" className="hidden sm:block">About</a><a href="#pricing">Pricing</a>
          <Link to={user ? '/app' : '/auth'} className="rounded-full border border-white/30 bg-white/10 px-5 py-2.5 text-white">{user ? 'Open workspace' : 'Log in'}</Link>
        </nav>
      </header>
        <section className="mx-auto grid w-full max-w-6xl flex-1 content-center gap-8 px-5 py-10 sm:px-6 sm:py-12 lg:grid-cols-[1.2fr_0.8fr] lg:items-center lg:gap-12 lg:py-16">
          <div>
            <p className="mb-5 text-xs font-semibold uppercase tracking-[0.22em] text-blue-200">A little order. A clearer day.</p>
            <h1 className="max-w-2xl text-4xl font-semibold leading-[1.08] tracking-tight sm:text-5xl lg:text-6xl">Make room for<br />what matters.</h1>
            <p className="mt-5 max-w-xl text-base leading-relaxed text-white/80 sm:mt-6 sm:text-lg">Your tasks, relationships, outreach and everyday lists, together in one workspace. Capture what comes in, see what needs attention and keep the next step clear.</p>
            <div className="mt-7 flex flex-wrap items-center gap-4 sm:mt-8 sm:gap-5">
              <Link to={user ? '/app' : '/auth?mode=signup'} className="inline-flex items-center gap-2 rounded-full bg-blue-700 px-6 py-3 font-medium text-white hover:bg-blue-800">{user ? 'Open your workspace' : 'Create an account'}<ArrowRight size={18} /></Link>
              <a href="#features" className="text-sm font-medium">Explore the tools ↓</a>
            </div>
            <p className="mt-4 text-xs text-white/70">Create a workspace, then choose monthly or annual billing in Settings.</p>
          </div>
          <div className="rounded-3xl border border-white/25 bg-slate-950/50 p-5 shadow-xl shadow-black/20 backdrop-blur-sm sm:p-6" aria-label="How wrxs works">
            <p className="text-xs font-semibold uppercase tracking-[0.18em] text-blue-200">How it works</p>
            <h2 className="mt-2 text-2xl font-semibold tracking-tight">One place to turn input into action.</h2>
            <div className="mt-5 grid gap-3 sm:grid-cols-3 lg:grid-cols-1 xl:grid-cols-3">
              {[['Capture', 'Tasks, notes, leads and email.'], ['Focus', 'See what needs attention today.'], ['Move', 'Keep the next step close to the work.']].map(([label, text], index) => <div key={label} className="rounded-2xl border border-white/15 bg-white/10 p-4"><span className="text-xs font-semibold text-blue-200">0{index + 1}</span><h3 className="mt-2 font-medium">{label}</h3><p className="mt-1 text-sm leading-5 text-white/70">{text}</p></div>)}
            </div>
          </div>
        </section>
        <a href="https://www.producthunt.com/products/wrxs?embed=true&utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-wrxs" target="_blank" rel="noopener noreferrer" className="absolute bottom-4 right-4 z-10 block rounded-lg shadow-lg shadow-black/20 transition-transform hover:scale-[1.03] sm:bottom-5 sm:right-6" aria-label="Find wrxs on Product Hunt">
          <img alt="wrxs - A workspace for tasks, relationships and daily life. | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1251547&theme=light&t=1789489455466" className="h-auto w-36 sm:w-44" />
        </a>
      </div>
        <section id="features" className="scroll-mt-8 border-y border-stone-200 bg-white px-6 py-20">
          <div className="mx-auto max-w-6xl">
            <p className="text-xs font-semibold uppercase tracking-[0.2em] text-blue-700">The tools</p>
            <h2 className="mt-3 text-3xl font-semibold tracking-tight sm:text-4xl">From a passing thought to a finished task.</h2>
            <div className="mt-12 grid gap-x-10 gap-y-12 sm:grid-cols-2 lg:grid-cols-3">{features.map(({ icon: Icon, title, text }) => <article key={title}><Icon size={23} className="mb-5 text-blue-700" /><h3 className="text-base font-semibold">{title}</h3><p className="mt-3 text-sm leading-7 text-slate-600">{text}</p></article>)}</div>
          </div>
        </section>
        <section id="about" className="mx-auto grid max-w-6xl scroll-mt-8 gap-10 px-6 py-20 md:grid-cols-2 md:items-center">
          <div><p className="text-xs font-semibold uppercase tracking-[0.2em] text-blue-700">About wrxs</p><h2 className="mt-3 text-3xl font-semibold tracking-tight sm:text-4xl">Work and life rarely arrive<br />in separate inboxes.</h2><p className="mt-6 max-w-lg leading-8 text-slate-600">A conversation creates a task. A note becomes an opportunity. A follow-up becomes the thing that moves a relationship forward. wrxs brings that context together, so you can spend less time piecing it back together.</p><p className="mt-4 leading-8 text-slate-600">Use it for your own work, a shared project or everyday life. Open it in your browser on a computer, tablet or phone. Separate workspaces let you keep each part of your life with the right people.</p><p className="mt-5 text-sm text-slate-500">Operated by IACy International FZCO. <a href="mailto:wrxs@iacy.com" className="text-blue-700 underline underline-offset-4">Talk to us</a>.</p></div>
          <div className="rounded-3xl bg-slate-950 p-7 text-white sm:p-9"><p className="text-xs font-semibold uppercase tracking-[0.18em] text-blue-200">A connected way to work</p><ol className="mt-7 space-y-7">{[['Keep the context', 'People, companies, conversations and opportunities belong together.'], ['Make the next step visible', 'Turn what you hear and write into tasks and follow-ups.'], ['Keep the useful tools close', 'Notes, shared lists, QR codes and file compression are already in your workspace.']].map(([title, text], index) => <li key={title} className="flex gap-4"><span className="text-sm text-blue-200">0{index + 1}</span><div><h3 className="font-medium">{title}</h3><p className="mt-2 text-sm leading-6 text-white/65">{text}</p></div></li>)}</ol></div>
        </section>
        <section id="pricing" className="scroll-mt-8 bg-slate-950 px-6 py-20 text-white">
          <div className="mx-auto max-w-4xl"><h2 className="text-center text-3xl font-semibold tracking-tight">One plan. Choose your rhythm.</h2><p className="mt-4 text-center text-slate-400">One subscription covers one workspace and its collaborators. Prices are in US dollars; applicable taxes may be added at checkout.</p>
            <div className="mt-10 grid gap-5 sm:grid-cols-2">{[{ label: 'Monthly', amount: '4', interval: 'month', detail: 'Pay month by month.' }, { label: 'Annual', amount: '40', interval: 'year', detail: 'Save $8 compared with 12 monthly payments.' }].map(plan => <div key={plan.label} className="rounded-3xl border border-slate-700 p-8"><h3 className="text-lg font-medium">{plan.label}</h3><p className="mt-5"><span className="text-5xl font-semibold">${plan.amount}</span><span className="text-slate-400"> / {plan.interval}</span></p><p className="mt-4 text-sm text-slate-400">{plan.detail}</p><p className="mt-7 flex gap-2 text-sm"><Check size={18} /> All the workspace tools above</p><Link to={user ? '/settings#subscription' : '/auth?mode=signup'} className="mt-7 block rounded-xl bg-white px-4 py-3 text-center text-sm font-medium text-slate-950">{user ? 'Choose in Settings' : 'Get started'}</Link></div>)}</div>
            <p className="mt-8 text-center text-sm leading-6 text-slate-400">Manage or cancel your web subscription securely through Stripe in Settings. Email sending and prospect availability depend on connected services and their limits.</p>
          </div>
        </section>
        <section className="mx-auto max-w-4xl px-6 py-20"><h2 className="text-3xl font-semibold tracking-tight">A few useful answers.</h2><div className="mt-8 divide-y divide-stone-200">{[
          ['Do I need to install an app?', 'No. The web app works in your browser on desktop, tablet and phone. Create an account and choose a workspace to begin.'],
          ['Can I use my own email account?', 'Yes. Connect a Microsoft mailbox in Settings to use your own sending identity. Connecting it does not automatically start a campaign or import your inbox.'],
          ['Is my @wrxs.cc ID an email inbox?', 'It is a workspace BCC capture route. It adds recipients and email history to the CRM when you send from your confirmed account email. It cannot send or receive ordinary correspondence.'],
          ['What works offline?', 'Tasks and notes after an initial sync on the device. CRM, campaigns, billing and workspace settings need an internet connection.'],
          ['Can collaborators have different access?', 'Yes. Workspaces support different roles and permissions, including viewer and shopping-only access.']
        ].map(([question, answer]) => <details key={question} className="group py-5"><summary className="cursor-pointer font-medium">{question}</summary><p className="mt-4 max-w-2xl text-sm leading-7 text-slate-600">{answer}</p></details>)}</div></section>
      </main>
      <footer className="mx-auto flex max-w-6xl flex-wrap items-center justify-between gap-4 px-6 py-8 text-sm text-slate-500"><Link to="/" className="text-xl font-bold tracking-tighter text-slate-950">wrxs.</Link><span>Tasks, notes, relationships. A clearer day.</span><span className="flex flex-wrap gap-4"><a href="#about">About</a><a href="mailto:wrxs@iacy.com">Support</a><Link to="/privacy">Privacy</Link><Link to="/terms">Terms</Link><Link to="/legal-notice">Legal notice</Link><Link to={user ? '/app' : '/auth'}>{user ? 'Open workspace' : 'Log in'} →</Link></span></footer>
    </div>
  );
}
