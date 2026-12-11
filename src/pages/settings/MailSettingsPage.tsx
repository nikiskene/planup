import ConnectedMailboxesSettings from './ConnectedMailboxesSettings';
import { Link } from 'react-router-dom';
export default function MailSettingsPage() {
  return (
    <div className="mx-auto max-w-4xl">
      <div className="mb-6">
        <p className="mb-2 text-xs font-medium uppercase tracking-widest text-blue-700">Settings</p>
        <h1 className="text-3xl font-semibold">Mail settings</h1>
        <p className="mt-2 text-sm text-gray-600">Connect your sending mailbox and set its rich-text signature.</p>
      </div>
      <ConnectedMailboxesSettings />
      <Link to="/crm/campaigns" className="mt-5 inline-block text-sm font-medium text-blue-700">
        Open campaigns →
      </Link>
    </div>
  );
}
