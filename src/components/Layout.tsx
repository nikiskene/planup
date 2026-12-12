//src/components/Layout.tsx

import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Menu, X } from 'lucide-react';
import { NavGroup } from './layout/SidebarNav';
import WorkspaceMenu from './layout/WorkspaceMenu';
import SidebarNav from './layout/SidebarNav';
import MobileNav from './layout/MobileNav';
import { HOME_NAV_ITEMS, WORK_NAV_ITEMS, CRM_NAV_ITEMS, TOOLS_NAV_ITEMS } from './layout/navConfig';
import { BrandLogo } from './brand/BrandAssets';
import SyncStatus from './SyncStatus';

interface LayoutProps {
  children: ReactNode;
}

export default function Layout({ children }: LayoutProps) {
  const [navigationOpen, setNavigationOpen] = useState(false);
  const drawer = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    if (navigationOpen) drawer.current?.showModal();
    else drawer.current?.close();
  }, [navigationOpen]);
  return (
    <div className="min-h-screen bg-gradient-to-br from-slate-50 via-white to-blue-50/50 pb-20 lg:pb-0">
      <header className="sticky top-0 z-40 h-[57px] border-b border-white/70 bg-white/85 shadow-sm shadow-slate-900/[0.03] backdrop-blur-xl">
        <div className="flex h-full items-center justify-between px-4 sm:px-5">
          <div className="flex items-center gap-3">
            <button
              type="button"
              aria-label="Open navigation"
              onClick={() => setNavigationOpen(true)}
              className="rounded-lg p-2 text-gray-700 lg:hidden"
            >
              <Menu size={22} />
            </button>
            <div className="rounded-xl bg-slate-950 px-3 py-2">
              <BrandLogo className="h-6 w-20" />
            </div>
            <div className="hidden sm:block">
              <div className="text-[11px] leading-tight text-gray-400">Less input. More action.</div>
            </div>
          </div>
          <div className="flex items-center gap-2">
            <SyncStatus />
            <WorkspaceMenu />
          </div>
        </div>
      </header>

      <div className="flex">
        <SidebarNav homeItems={HOME_NAV_ITEMS} workItems={WORK_NAV_ITEMS} crmItems={CRM_NAV_ITEMS} toolItems={TOOLS_NAV_ITEMS} />
        <main className="min-w-0 flex-1">
          <div className="mx-auto max-w-7xl px-4 py-6 sm:px-6 lg:px-8 lg:py-8">{children}</div>
        </main>
      </div>

      <MobileNav
        mainItems={[HOME_NAV_ITEMS[0], WORK_NAV_ITEMS[0], { ...CRM_NAV_ITEMS[0], label: 'CRM' }, CRM_NAV_ITEMS[3]]}
        secondaryItems={[
          ...HOME_NAV_ITEMS.slice(1),
          ...CRM_NAV_ITEMS.slice(1, 3),
          CRM_NAV_ITEMS[4],
          ...WORK_NAV_ITEMS.slice(1),
          ...TOOLS_NAV_ITEMS,
        ]}
      />
      <dialog
        ref={drawer}
        onCancel={() => setNavigationOpen(false)}
        onClick={(event) => {
          if (event.target === drawer.current) setNavigationOpen(false);
        }}
        className="fixed inset-y-0 left-0 m-0 h-dvh max-h-none w-72 max-w-[85vw] border-r bg-white p-0 backdrop:bg-black/40"
      >
        <div className="flex items-center justify-between border-b p-4">
          <h2 className="font-semibold">Navigation</h2>
          <button aria-label="Close navigation" onClick={() => setNavigationOpen(false)} className="rounded-lg p-2">
            <X size={20} />
          </button>
        </div>
        <nav
          className="space-y-4 p-3"
          onClick={(event) => {
            if ((event.target as HTMLElement).closest('a')) setNavigationOpen(false);
          }}
        >
          <NavGroup label="Home" items={HOME_NAV_ITEMS} />
          <NavGroup label="CRM" items={CRM_NAV_ITEMS} />
          <NavGroup label="Work" items={WORK_NAV_ITEMS} />
          <NavGroup label="Tools" items={TOOLS_NAV_ITEMS} />
        </nav>
      </dialog>
    </div>
  );
}
