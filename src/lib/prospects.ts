import { supabase } from './supabase';
export type { Prospect, Catalog, Filters } from '../../supabase/functions/_shared/prospect-data';
const messages: Record<string, string> = {
  invalid_saved_search: 'Enter a search name and valid criteria.',
  saved_search_not_found: 'Saved search not found. Refresh and try again.',
  invalid_job: 'Choose a saved search, destination tag and valid target.',
  invalid_job_budget: 'Check the daily and weekly budgets.',
  job_closed: 'This job is stopped or complete. Create another job to continue.',
  workspace_not_enabled: 'LeadOcean is not enabled for this workspace. Switch to Niki Skene or ask your administrator.',
  workspace_access_required: 'You need workspace write access to find and save prospects.',
  provider_key_invalid: 'The LeadOcean API key needs to be checked in Supabase.',
  provider_scope_missing: 'The LeadOcean key needs both search and enrich permissions.',
  provider_quota_exhausted: 'The LeadOcean record allowance is exhausted.',
  provider_rate_limited: 'LeadOcean is limiting requests. Please wait before trying again.',
  workspace_rate_limited: 'This workspace has made too many requests. Wait a minute before trying again.',
  unsupported_filters:
    'LeadOcean could not apply all these criteria. Narrow the search with a country, industry or company size and try again.',
  provider_filter_error: 'LeadOcean rejected these criteria. Check the filters and try again.',
  search_expired: 'This search page expired. Start a new search.',
  provider_unavailable: 'LeadOcean is temporarily unavailable. Please try again later.',
  prospect_busy: 'This prospect is being retrieved. Wait a moment and try again.',
  prospect_not_found: 'This prospect is no longer available. Search again.',
  add_search_criteria: 'Add at least one audience criterion.',
  invalid_employee_range: 'Minimum employees must not exceed maximum employees.',
  unauthorized: 'Please sign in again.',
  confirm_email: 'Confirm your WRXS email before searching.',
};
export class ProspectRequestError extends Error {
  constructor(public code: string, message: string) { super(message); this.name = 'ProspectRequestError'; }
}
export async function prospectRequest<T>(workspace: string, body: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.functions.invoke('wrxs-prospects', {
    body: { ...body, workspace_id: workspace },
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
    throw new ProspectRequestError(code, messages[code] || 'Unable to complete the prospect request. Please try again.');
  }
  return data as T;
}
