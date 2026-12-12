import { supabase } from './supabase';
export type {
  Campaign,
  Step,
  Variant,
  CampaignKind,
  PipelineStage,
} from '../../supabase/functions/_shared/campaign-data';
export type CampaignRecipient = {
  id: string;
  contact_id: string | null;
  email: string;
  data: Record<string, string>;
  variant: number;
  step: number;
  status: string;
  next_at: string;
  first_sent_at: string | null;
  error_code: string | null;
  pipeline_stage_id?: string | null;
  stage_entered_at?: string | null;
};
export type Delivery = {
  id: string;
  recipient_id: string;
  step: number;
  status: string;
  error_code: string | null;
  created_at: string;
  accepted_at: string | null;
};
const errors: Record<string, string> = {
  pipeline_stale: 'This lead moved while the board was open. Refresh and try again.',
  invalid_pipeline:
    'Check the stage names, start stages and after-send destinations. Each start stage can have one email rule.',
  pipeline_email_identity_locked:
    'Existing email rules keep their order and IDs after launch. Add new emails at the end.',
  outcome_requires_send: 'Record a campaign outcome after the recipient has a submitted send.',
  ai_not_configured: 'Add OPENAI_API_KEY in Supabase Secrets to enable AI analysis.',
  ai_provider_unavailable:
    'AI analysis could not complete. Check the OpenAI key, billing and model access, then try again.',
  analysis_limit: 'Please wait a minute between reports. Up to 10 reports are available per user per day.',
  analytics_empty: 'Create a campaign before generating an analysis.',
  invalid_lesson: 'Add a hypothesis and the next experiment.',
  invalid_tracking: 'Choose valid tracking options.',
  invalid_experiment: 'Keep the experiment brief under 3,000 characters.',
  pause_before_editing: 'Pause this campaign before editing it.',
  pending_campaign_send:
    'A send is still pending or uncertain. Wait for it to finish, or resolve it in the recipient overview, then save again.',
  campaign_structure_locked:
    'After launch, keep the same mailbox, campaign type, stages and A/B allocation. You can edit messages, tags and sending settings while paused.',
  tag_deleted_review_settings:
    'A campaign tag was deleted. Review the tag settings and save before resuming.',
  campaign_archived: 'Restore this campaign from the archive before changing or resuming it.',
  invalid_campaign_tags: 'Choose up to 20 existing tags per setting from this workspace.',
  conflicting_campaign_tags: 'Choose different tags to add and remove.',
  workspace_access_required: 'Workspace write access is required.',
  edit_draft_only: 'Only draft campaigns can be edited.',
  sending_not_ready: 'Scheduled sending is not ready yet.',
  campaign_not_found: 'Campaign not found in your account.',
  invalid_message: 'Each message needs a subject and body. Subjects must be a single line.',
  unknown_placeholder: 'Use only the supported personalisation fields.',
  invalid_limits: 'Daily limits must be 1–100; spacing must be 2–1440 minutes.',
  invalid_window: 'The end of the sending window must be later than its start.',
  mailbox_unavailable: 'Connect your own Microsoft mailbox in Settings.',
  unknown_send_cannot_retry:
    'This send has an uncertain outcome. Check Sent Items, then mark it sent or stop the recipient.',
  invalid_name: 'Give your campaign a name.',
  invalid_timezone: 'Enter a valid time zone, such as Europe/Vienna.',
};
export async function campaignRequest<T>(workspace: string | null, body: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.functions.invoke('wrxs-campaigns', {
    body: { ...body, ...(workspace ? { workspace_id: workspace } : {}) },
  });
  if (error) {
    let code = '';
    if ('context' in error && error.context instanceof Response) {
      try {
        code = (await error.context.json()).error;
      } catch {
        /* Safe fallback. */
      }
    }
    throw new Error(
      errors[code] || 'Unable to complete the campaign request. Check the campaign settings and try again.',
    );
  }
  return data as T;
}

export type PipelineEvent = {
  id: string;
  recipient_id: string;
  from_stage: string | null;
  to_stage: string;
  reason: string;
  created_at: string;
};
