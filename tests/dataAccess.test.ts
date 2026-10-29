// tests/dataAccess.test.ts
import { vi, describe, it, expect, beforeEach } from 'vitest';
import * as dataAccess from '../src/lib/dataAccess';
import { supabase } from '../src/lib/supabase';

// Mock supabase client
vi.mock('../src/lib/supabase', () => {
  const mockAuth = {
    getSession: vi.fn().mockResolvedValue({ data: { session: { user: { id: 'user-1' } } }, error: null }),
    getUser: vi.fn().mockResolvedValue({ data: { user: { id: 'user-1', email: 'test@example.com' } }, error: null }),
    signInWithPassword: vi.fn().mockResolvedValue({ data: { user: { id: 'user-1', email: 'test@example.com' } }, error: null }),
    signOut: vi.fn().mockResolvedValue({ error: null }),
  };
  const mockRpc = vi.fn();
  const mock = {
    auth: mockAuth,
    rpc: mockRpc,
    from: vi.fn().mockReturnValue({ select: vi.fn().mockResolvedValue({ data: [], error: null }) }),
  };
  return { __esModule: true, supabase: mock, isSupabaseConfigured: true };
});

describe('Supabase dataAccess layer', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('signIn returns user on success', async () => {
    const result = await dataAccess.signIn('test@example.com', 'password');
    expect(result.error).toBeNull();
    expect(result.data?.email).toBe('test@example.com');
  });

  it('signOut returns no error on success', async () => {
    const result = await dataAccess.signOut();
    expect(result.error).toBeNull();
    expect(result.data).toBeNull();
  });

  it('allocateNextPatientNumber forwards RPC call', async () => {
    const mockRpc = (supabase as any).rpc as vitest.Mock;
    mockRpc.mockResolvedValue({ data: 'MKM-2024-1002', error: null });
    const result = await dataAccess.allocateNextPatientNumber();
    expect(mockRpc).toHaveBeenCalledWith('allocate_next_patient_number');
    expect(result.error).toBeNull();
    expect(result.data).toBe('MKM-2024-1002');
  });

  it('createVisitWithOrders propagates RPC errors', async () => {
    const mockRpc = (supabase as any).rpc as vitest.Mock;
    mockRpc.mockResolvedValue({ data: null, error: { message: 'RPC error' } });
    const result = await dataAccess.createVisitWithOrders('patient-id', ['test1'], null, 'nonce-123');
    expect(result.error).not.toBeNull();
    expect(result.error?.message).toContain('Visit creation failed');
  });
});
