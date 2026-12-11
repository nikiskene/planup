import type { SupabaseClient } from '@supabase/supabase-js';
import { supabase } from './supabase';
export type BulkTagMode = 'add' | 'remove' | 'replace';
export type BulkTagResult = { leads: number; added: number; removed: number; mode: BulkTagMode };
type TagDatabase = {
  public: {
    Tables: Record<string, never>;
    Views: Record<string, never>;
    Functions: {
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
