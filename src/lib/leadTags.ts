import type { SupabaseClient } from '@supabase/supabase-js';
import { supabase } from './supabase';
export type BulkTagMode = 'add' | 'remove' | 'replace';
export type BulkTagResult = { leads: number; added: number; removed: number; mode: BulkTagMode };
type TagDatabase = {
  public: {
    Tables: Record<string, never>;
    Views: Record<string, never>;
    Functions: {
      wrxs_bulk_lead_status: { Args: { p_workspace: string; p_contacts: string[]; p_status: string | null }; Returns: number };
      wrxs_delete_lead_tag: {
        Args: { p_workspace: string; p_tag: string };
        Returns: { leads: number; campaigns: number };
      };
      wrxs_bulk_lead_tags: {
        Args: { p_workspace: string; p_contacts: string[]; p_tags: string[]; p_mode: BulkTagMode };
        Returns: BulkTagResult;
      };
    };
  };
};
const client = supabase as unknown as SupabaseClient<TagDatabase>;
export async function bulkEditLeadTags(
  workspace: string,
  contacts: string[],
  tags: string[],
  mode: BulkTagMode,
): Promise<BulkTagResult> {
  const { data, error } = await client.rpc('wrxs_bulk_lead_tags', {
    p_workspace: workspace,
    p_contacts: contacts,
    p_tags: tags,
    p_mode: mode,
  });
  if (error) throw new Error(error.message || 'Unable to update lead tags.');
  return data;
}

export async function deleteLeadTag(workspace: string, tag: string) {
  const { data, error } = await client.rpc('wrxs_delete_lead_tag', { p_workspace: workspace, p_tag: tag });
  if (error) throw new Error(error.message || 'Unable to delete Lead tag.');
  return data;
}

export async function bulkEditLeadStatus(workspace: string, contacts: string[], status: string | null) {
  const { data, error } = await client.rpc('wrxs_bulk_lead_status', {p_workspace:workspace,p_contacts:contacts,p_status:status});
  if(error) throw new Error(error.message || 'Unable to change lead categories.');
  return data;
}
