import { createClient } from '@supabase/supabase-js';

const env = (typeof import.meta !== 'undefined' ? (import.meta as any).env : undefined) ||
  (typeof globalThis !== 'undefined' ? (globalThis as any).process?.env : undefined) ||
  {};
const supabaseUrl: string = env.VITE_SUPABASE_URL || '';
const supabaseAnonKey: string = env.VITE_SUPABASE_ANON_KEY || '';

export let isSupabaseConfigured = Boolean(
  supabaseUrl &&
  supabaseAnonKey &&
  supabaseUrl !== 'https://your-supabase-project.supabase.co' &&
  !supabaseUrl.includes('placeholder')
);

export let supabase = isSupabaseConfigured
  ? createClient(supabaseUrl, supabaseAnonKey)
  : null;

export function setTestSupabaseClient(mockClient: any, configured = true) {
  supabase = mockClient;
  isSupabaseConfigured = configured;
}

export function resetTestSupabaseClient() {
  isSupabaseConfigured = Boolean(
    supabaseUrl &&
    supabaseAnonKey &&
    supabaseUrl !== 'https://your-supabase-project.supabase.co' &&
    !supabaseUrl.includes('placeholder')
  );
  supabase = isSupabaseConfigured
    ? createClient(supabaseUrl, supabaseAnonKey)
    : null;
}

