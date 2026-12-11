import { createCampaignHandler } from '../_shared/campaign-handler.ts';
import { base, db } from '../_shared/campaign-runtime.ts';
Deno.serve(
  createCampaignHandler(
    {
      base,
      aiKey: Deno.env.get('OPENAI_API_KEY') || '',
      aiModel: Deno.env.get('WRXS_ANALYSIS_MODEL') || 'gpt-4.1-mini',
      anon: Deno.env.get('SUPABASE_ANON_KEY') || '',
      appUrl: Deno.env.get('WRXS_APP_URL') || 'https://wrxs.cc',
      enabled: Deno.env.get('WRXS_CAMPAIGNS_ENABLED') === 'true',
    },
    db,
  ),
);
