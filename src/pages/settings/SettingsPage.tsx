// src/pages/settings/SettingsPage.tsx
import type { ReactNode } from 'react';
import ConnectedMailboxesSettings from './ConnectedMailboxesSettings';
import LeadTagsSettings from './LeadTagsSettings';
import RelationshipStatusesSettings from './RelationshipStatusesSettings';
import ServiceSettings from './ServiceSettings';
import LostAndFoundSettings from './LostAndFoundSettings';

export default function SettingsPage({ children }: { children: ReactNode }) {
  return (
    <>
      {children}
      <div className="mx-auto mt-6 max-w-3xl">
        <div className="space-y-6">
          <ServiceSettings />
          <ConnectedMailboxesSettings />
          <LostAndFoundSettings />
          <LeadTagsSettings />
          <RelationshipStatusesSettings />
        </div>
      </div>
    </>
  );
}
