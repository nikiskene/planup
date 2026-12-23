import type { SupabaseClient } from '@supabase/supabase-js';
import { supabase } from './supabase';
import type { Json } from './types';

type MeetingDatabase = { public: {
  Tables: { wrxs_meetings: {
    Row: { id: string; workspace_id: string; created_by: string; revision: number; document: Json; audio_path: string | null; updated_at: string };
    Insert: { id: string; workspace_id: string; created_by: string; document: Json };
    Update: { document?: Json }; Relationships: [];
  } };
  Views: { [_ in never]: never }; Enums: { [_ in never]: never }; CompositeTypes: { [_ in never]: never };
  Functions: { wrxs_save_meeting: { Args: { p_workspace: string; p_id: string; p_expected: number; p_document: Json; p_audio_path?: string | null }; Returns: Json } };
} };
// Share the authenticated session; isolate new table types from the older app schema.
export const meetingsClient = supabase as unknown as SupabaseClient<MeetingDatabase>;

export type Passage = { id: string; start: number; end: number; speaker: string; text: string; containsOverlap?: boolean };
export type MeetingDocument = {
  id: string; title: string; createdAt: number; duration: number; audioFilename: string;
  language: string; lines: Passage[]; speakerNames: Record<string, string>; notes: string; summary: string;
  status: string; pendingVoiceCorrections?: { id: string; name: string; isMe: boolean }[];
  outcomes?: { id: string; kind: string; text: string; owner?: string; completed: boolean; dueDate?: number; quote?: string; sourceStart?: number }[];
};
export type MeetingRecord = { id: string; workspace_id: string; created_by: string; revision: number; document: MeetingDocument; audio_path: string | null; updated_at: string };
export function timestamp(seconds: number) {
  const n = Math.max(0, Math.floor(Number.isFinite(seconds) ? seconds : 0));
  return n >= 3600 ? `${Math.floor(n / 3600)}:${String(Math.floor(n / 60) % 60).padStart(2, '0')}:${String(n % 60).padStart(2, '0')}` : `${Math.floor(n / 60)}:${String(n % 60).padStart(2, '0')}`;
}
export const meetingDate = (d: MeetingDocument) => new Date((d.createdAt + 978307200) * 1000).toLocaleString();
export const transcriptText = (d: MeetingDocument) => d.lines.map(l => `[${timestamp(l.start)}] ${d.speakerNames[l.speaker] || 'Unassigned'}: ${l.text}`).join('\n\n');
