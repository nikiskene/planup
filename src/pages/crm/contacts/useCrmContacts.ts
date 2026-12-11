// src/pages/crm/contacts/useCrmContacts.ts
import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from '../../../lib/supabase';

type CompanyRow = { id: string; name: string };
type DealRow = { id: string; name: string | null };

export type LeadStatus = string;

export type ContactRow = {
  id: string;
  workspace_id: string;

  company_id: string | null;
  associated_deal_id: string | null;

  lead_status: LeadStatus | null;

  first_name: string | null;
  last_name: string | null;
  email: string | null;
  linkedin_url: string | null;
  phone: string | null;

  // NEW
  is_active: boolean;

  created_at: string;
  updated_at: string;

  company?: CompanyRow | null;
  deal?: DealRow | null;
};

type ReturnShape = {
  contacts: ContactRow[];
  loading: boolean;
  reload: () => Promise<void>;
};

/**
 * Contacts list hook (workspace-isolated).
 * Exports BOTH a named and a default export to prevent import mismatches.
 */
export function useCrmContacts(
  activeWorkspaceId: string | null | undefined,
  showToast: (msg: string, type?: 'success' | 'error' | 'info') => void,
  tagId?: string | null,
): ReturnShape {
  const [contacts, setContacts] = useState<ContactRow[]>([]);
  const [loading, setLoading] = useState(true);
  const requestId = useRef(0);

  const reload = useCallback(async () => {
    const currentRequest = ++requestId.current;
    if (!activeWorkspaceId) {
      setContacts([]);
      setLoading(false);
      return;
    }

    setLoading(true);
    try {
      let request = supabase
        .from('crm_contacts')
        .select(
          `
          id,
          workspace_id,
          company_id,
          associated_deal_id,
          lead_status,
          first_name,
          last_name,
          email,
          linkedin_url,
          phone,
          is_active,
          created_at,
          updated_at,
          company:crm_companies!crm_contacts_company_id_fkey ( id, name ),
          deal:crm_deals!crm_contacts_associated_deal_id_fkey ( id, name )
          ${tagId ? ',contact_tags:crm_contact_tags!crm_contact_tags_contact_id_fkey!inner ( tag_id )' : ''}
        `,
        )
        .eq('workspace_id', activeWorkspaceId);
      if (tagId) request = request.eq('contact_tags.tag_id', tagId);
      const { data, error } = await request.order('updated_at', { ascending: false }).limit(500);

      if (currentRequest !== requestId.current) return;
      if (error) throw error;
      setContacts((data || []) as ContactRow[]);
    } catch (err: unknown) {
      if (currentRequest !== requestId.current) return;
      console.error(err);
      showToast(err instanceof Error ? err.message : 'Failed to load contacts', 'error');
      setContacts([]);
    } finally {
      if (currentRequest === requestId.current) setLoading(false);
    }
  }, [activeWorkspaceId, showToast, tagId]);

  useEffect(() => {
    void reload();
    return () => {
      requestId.current += 1;
    };
  }, [reload]);

  return { contacts, loading, reload };
}

// default export (so `import useCrmContacts from ...` works)
export default useCrmContacts;
