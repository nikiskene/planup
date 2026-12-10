import { createClient } from '@supabase/supabase-js';
import type { Database } from './types';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL;
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY;

if (!supabaseUrl || !supabaseAnonKey) {
  throw new Error(
    'Missing Supabase environment variables. Ensure VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY exist in your env and restart the dev server.'
  );
}

export const supabase = createClient<Database>(supabaseUrl, supabaseAnonKey, {
  auth: {
    // Microsoft mailbox codes belong to our connector, not Supabase sign-in.
    // In particular, a cancelled Microsoft consent must not be consumed as an
    // auth error or exchanged using an unrelated Supabase PKCE verifier.
    detectSessionInUrl: typeof window === 'undefined' || window.location.pathname !== '/mailboxes/microsoft/callback',
  },
});

// Pin queued writes to the account that started syncing, even if another tab signs in.
export function createSessionClient(accessToken: string) {
  return createClient<Database>(supabaseUrl, supabaseAnonKey, {
    accessToken: async () => accessToken,
  });
}
