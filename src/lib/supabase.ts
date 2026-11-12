import { createClient } from '@supabase/supabase-js';

const env = (typeof import.meta !== 'undefined' ? (import.meta as any).env : undefined) ||
  (typeof globalThis !== 'undefined' ? (globalThis as any).process?.env : undefined) ||
  {};
const supabaseUrl: string = String(env.VITE_SUPABASE_URL || '').trim();
const supabaseAnonKey: string = String(env.VITE_SUPABASE_ANON_KEY || '').trim();

export interface AuthStorageAdapter {
  getItem: (key: string) => string | null;
  setItem: (key: string, value: string) => void;
  removeItem: (key: string) => void;
}

/**
 * Cross-browser resilient auth storage adapter.
 * Falls back safely to in-memory storage if mobile browsers or private tabs restrict localStorage,
 * and self-heals corrupted Supabase auth-token JSON entries so stale state cannot block fresh login.
 */
export function createResilientAuthStorage(backingStorage?: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> | null): AuthStorageAdapter {
  const memoryFallback = new Map<string, string>();
  const getStorage = () => {
    if (backingStorage !== undefined) return backingStorage;
    try {
      return typeof globalThis !== 'undefined' && 'localStorage' in globalThis
        ? globalThis.localStorage
        : null;
    } catch {
      return null;
    }
  };

  const isCorruptAuthToken = (key: string, raw: string): boolean => {
    if (!key.endsWith('-auth-token')) return false;
    try {
      const parsed = JSON.parse(raw);
      return !parsed || typeof parsed !== 'object';
    } catch {
      return true;
    }
  };

  return {
    getItem(key: string): string | null {
      const storage = getStorage();
      if (storage) {
        try {
          const val = storage.getItem(key);
          if (val !== null) {
            if (isCorruptAuthToken(key, val)) {
              try {
                storage.removeItem(key);
              } catch {
                // ignore storage cleanup errors
              }
              memoryFallback.delete(key);
              return null;
            }
            return val;
          }
        } catch {
          // Fall back to memory storage when browser blocks localStorage access
        }
      }
      const memVal = memoryFallback.get(key) ?? null;
      if (memVal !== null && isCorruptAuthToken(key, memVal)) {
        memoryFallback.delete(key);
        return null;
      }
      return memVal;
    },
    setItem(key: string, value: string): void {
      memoryFallback.set(key, value);
      const storage = getStorage();
      if (storage) {
        try {
          storage.setItem(key, value);
        } catch {
          // Keep in-memory copy when Safari/WebView blocks or fills localStorage
        }
      }
    },
    removeItem(key: string): void {
      memoryFallback.delete(key);
      const storage = getStorage();
      if (storage) {
        try {
          storage.removeItem(key);
        } catch {
          // Ignore restricted storage errors
        }
      }
    },
  };
}

/**
 * Purges malformed Supabase auth-token entries from browser localStorage without disturbing other keys.
 */
export function clearCorruptedLocalAuthStorage(): void {
  try {
    if (typeof globalThis === 'undefined' || !('localStorage' in globalThis)) return;
    const storage = globalThis.localStorage;
    if (!storage) return;
    const corruptKeys: string[] = [];
    for (let i = 0; i < storage.length; i++) {
      const key = storage.key(i);
      if (key && key.startsWith('sb-') && key.endsWith('-auth-token')) {
        try {
          const raw = storage.getItem(key);
          if (raw) {
            const parsed = JSON.parse(raw);
            if (!parsed || typeof parsed !== 'object') {
              corruptKeys.push(key);
            }
          }
        } catch {
          corruptKeys.push(key);
        }
      }
    }
    for (const k of corruptKeys) {
      storage.removeItem(k);
    }
  } catch {
    // Ignore storage access errors in restricted environments
  }
}

const authClientOptions = {
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: true,
    storage: createResilientAuthStorage(),
  },
};

export let isSupabaseConfigured = Boolean(
  supabaseUrl &&
  supabaseAnonKey &&
  supabaseUrl !== 'https://your-supabase-project.supabase.co' &&
  !supabaseUrl.includes('placeholder')
);

export let supabase = isSupabaseConfigured
  ? createClient(supabaseUrl, supabaseAnonKey, authClientOptions)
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
    ? createClient(supabaseUrl, supabaseAnonKey, authClientOptions)
    : null;
}

