import { createCampaignWorker } from '../_shared/campaign-worker.ts';
import { microsoftClient } from '../_shared/microsoft-client.ts';
import { base, db } from '../_shared/campaign-runtime.ts';
const appUrl = Deno.env.get('WRXS_APP_URL') || 'https://wrxs.cc';
Deno.serve(
  createCampaignWorker(
    {
      base,
      appUrl,
      enabled: Deno.env.get('WRXS_CAMPAIGNS_ENABLED') === 'true',
      secret: Deno.env.get('WRXS_CAMPAIGN_WORKER_SECRET') || '',
      keyValue: Deno.env.get('WRXS_MAILBOX_ENCRYPTION_KEY') || '',
    },
    db,
    () =>
      microsoftClient({
        clientId: Deno.env.get('WRXS_MICROSOFT_CLIENT_ID') || '',
        clientSecret: Deno.env.get('WRXS_MICROSOFT_CLIENT_SECRET') || '',
        redirectUri: `${appUrl}/mailboxes/microsoft/callback`,
      }),
  ),
);
