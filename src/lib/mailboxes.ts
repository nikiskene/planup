import { supabase } from './supabase';
export type ConnectedMailbox = { id: string; provider: 'microsoft'; signature_html?:string; email: string; display_name: string; status: 'connected' | 'reconnect_required'; connected_at: string; last_test_at: string | null };
const messages: Record<string, string> = {invalid_signature:'Keep the signature under 12,000 characters and use secure image URLs.',
 setup_required: 'Microsoft email connections are awaiting activation.',
 unauthorized: 'Sign in to WRXS again, then retry.', confirm_email: 'Confirm your WRXS account email first.',
 expired_connection: 'This connection request expired or was already used. Please connect again.',
 missing_permissions: 'Microsoft did not grant all required email permissions. Try again or ask your Microsoft administrator.',
 reconnect_required: 'Please reconnect this Microsoft mailbox.',
 mailbox_busy_or_unavailable: 'This mailbox is unavailable or was recently tested. Wait a minute, or reconnect it.',
 microsoft_busy: 'Microsoft is limiting requests. Please try again later.',
 microsoft_unavailable: 'Microsoft could not complete this request. Try again or reconnect the mailbox.',
 mailbox_unavailable: 'A supported Microsoft mailbox was not available. Please connect again.',
};
export async function mailboxRequest<T>(body: Record<string, unknown>): Promise<T> {
 const { data, error } = await supabase.functions.invoke('wrxs-mailboxes', { body });
 if (error) {
  let code = '';
  if ('context' in error && error.context instanceof Response) {
   try { const result = await error.context.json(); code = result.error; } catch { /* Safe fallback. */ }
  }
  throw new Error(messages[code] || 'Unable to complete the mailbox request. Please try again.');
 }
 return data as T;
}
export const MAILBOX_STATE_KEY = 'wrxs:microsoft-mailbox-state';
