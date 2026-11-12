// src/lib/dataAccess.ts

/**
 * Supabase Data Access Layer
 * Provides typed wrappers for authentication and RPC calls defined in the
 * database migrations. All functions perform runtime checks for configuration
 * and authenticated session, and surface explicit errors for UI handling.
 */

import { supabase, isSupabaseConfigured } from './supabase.ts';
import type { Session, User } from '@supabase/supabase-js';
import type { Patient, StaffProfile } from '../types/index.ts';

// ---------- Helper Types ----------
interface RpcResult<T> {
  data: T | null;
  error: Error | null;
}

export type ProfileLookupFailureReason =
  | 'unauthenticated'
  | 'profile_missing_or_inactive'
  | 'rls_or_permission'
  | 'database_or_network';

export interface StaffProfileLookupResult extends RpcResult<StaffProfile> {
  failureReason?: ProfileLookupFailureReason;
}

/**
 * Normalizes staff email addresses consistently across login and recovery flows
 * without touching passwords.
 */
export function normalizeEmail(email: string): string {
  return typeof email === 'string' ? email.trim().toLowerCase() : '';
}

function isLikelyNetworkError(message?: string): boolean {
  if (!message) return false;
  return /network|failed to fetch|fetch|load failed|timeout|timed out|abort|offline/i.test(message);
}

function getClient() {
  if (!isSupabaseConfigured || !supabase) {
    throw new Error('Supabase client is not configured. Check environment variables.');
  }
  return supabase;
}

async function assertAuthenticated(): Promise<Session> {
  const client = getClient();
  const { data, error } = await client.auth.getSession();
  if (error) {
    throw new Error('Failed to retrieve Supabase session: ' + error.message);
  }
  const session = data?.session;
  if (!session) {
    throw new Error('No authenticated Supabase session. Please sign in.');
  }
  return session;
}

// ---------- Auth Helpers ----------
export async function signIn(email: string, password: string): Promise<RpcResult<User>> {
  const client = getClient();
  const normalizedEmail = normalizeEmail(email);

  if (!normalizedEmail || !password) {
    return {
      data: null,
      error: new Error('Sign‑in failed: Please enter both your laboratory email and password.'),
    };
  }

  try {
    // Password is passed verbatim without trimming or case folding.
    const { data, error } = await client.auth.signInWithPassword({
      email: normalizedEmail,
      password,
    });
    if (error) {
      return { data: null, error: new Error('Sign‑in failed: ' + error.message) };
    }
    if (!data?.user) {
      return {
        data: null,
        error: new Error('Sign‑in failed: Authentication completed without an active user session.'),
      };
    }
    return { data: data.user, error: null };
  } catch (err: any) {
    const msg = err instanceof Error ? err.message : String(err);
    return { data: null, error: new Error('Sign‑in failed: ' + msg) };
  }
}

export async function signOut(options?: { localOnly?: boolean }): Promise<RpcResult<null>> {
  const client = getClient();
  const { error } = await client.auth.signOut(options?.localOnly ? { scope: 'local' } : undefined);
  if (error) {
    return { data: null, error: new Error('Sign‑out failed: ' + error.message) };
  }
  return { data: null, error: null };
}

export async function getCurrentUser(): Promise<RpcResult<User>> {
  const client = getClient();
  const { data, error } = await client.auth.getUser();
  if (error) {
    return { data: null, error: new Error('Unable to fetch current user: ' + error.message) };
  }
  return { data: data.user ?? null, error: null };
}

export async function resetPasswordForEmail(
  email: string,
  redirectTo?: string
): Promise<RpcResult<null>> {
  const client = getClient();
  const normalizedEmail = normalizeEmail(email);
  if (!normalizedEmail) {
    return { data: null, error: new Error('Please enter a valid email address.') };
  }

  const defaultRedirect =
    typeof window !== 'undefined' && window.location.origin
      ? window.location.origin
      : 'https://mk-monguno-lab.onrender.com';
  const targetRedirect = redirectTo || defaultRedirect;

  const { error } = await client.auth.resetPasswordForEmail(normalizedEmail, {
    redirectTo: targetRedirect,
  });

  if (error) {
    return { data: null, error: new Error(error.message) };
  }
  return { data: null, error: null };
}

export async function updateUserPassword(newPassword: string): Promise<RpcResult<User>> {
  const client = getClient();
  const { data, error } = await client.auth.updateUser({ password: newPassword });
  if (error) {
    return { data: null, error: new Error(error.message) };
  }
  return { data: data.user, error: null };
}

/**
 * Fetch the active staff profile mapped to the authenticated Supabase user (auth.uid()).
 * Relies on public.staff_profiles.auth_user_id = auth.uid() under database RLS, and
 * distinguishes missing/inactive profile or RLS rejections from transient network errors.
 */
export async function getStaffProfileForCurrentUser(
  verifiedUser?: User | null
): Promise<StaffProfileLookupResult> {
  const client = getClient();
  let user: User | null = verifiedUser ?? null;

  if (!user) {
    try {
      const { data: { user: fetchedUser }, error: userError } = await client.auth.getUser();
      if (userError) {
        return {
          data: null,
          error: new Error(
            isLikelyNetworkError(userError.message)
              ? 'Staff Profile Lookup Failed: ' + userError.message
              : 'Session verification failed: ' + userError.message
          ),
          failureReason: isLikelyNetworkError(userError.message)
            ? 'database_or_network'
            : 'unauthenticated',
        };
      }
      user = fetchedUser ?? null;
    } catch (err: any) {
      const msg = err instanceof Error ? err.message : String(err);
      return {
        data: null,
        error: new Error('Staff Profile Lookup Failed: ' + msg),
        failureReason: isLikelyNetworkError(msg) ? 'database_or_network' : 'unauthenticated',
      };
    }
  }

  if (!user) {
    return {
      data: null,
      error: new Error('No active user session'),
      failureReason: 'unauthenticated',
    };
  }

  try {
    const { data, error } = await client
      .from('staff_profiles')
      .select('*')
      .eq('auth_user_id', user.id)
      .eq('is_active', true)
      .single();

    if (error) {
      const code = (error as { code?: string }).code;
      const msg = error.message || 'Unknown staff profile lookup error';

      if (code === 'PGRST116') {
        return {
          data: null,
          error: new Error(
            'Access Denied (Profile/RLS): Your account is authenticated, but no active laboratory staff profile is mapped to your identity.'
          ),
          failureReason: 'profile_missing_or_inactive',
        };
      }

      if (code === '42501' || /permission denied|row-level security|rls|unauthorized|forbidden/i.test(msg)) {
        return {
          data: null,
          error: new Error(
            'Access Denied (RLS): Database security policy denied access to your laboratory staff profile.'
          ),
          failureReason: 'rls_or_permission',
        };
      }

      return {
        data: null,
        error: new Error('Staff Profile Lookup Failed: ' + msg),
        failureReason: 'database_or_network',
      };
    }

    if (!data) {
      return {
        data: null,
        error: new Error(
          'Access Denied (Profile/RLS): No active staff profile linked to this authenticated account.'
        ),
        failureReason: 'profile_missing_or_inactive',
      };
    }

    const profile = data as StaffProfile;
    if (!profile.is_active) {
      return {
        data: null,
        error: new Error('Access Denied (Profile/RLS): Your laboratory staff profile is currently deactivated.'),
        failureReason: 'profile_missing_or_inactive',
      };
    }

    return { data: profile, error: null };
  } catch (err: any) {
    const msg = err instanceof Error ? err.message : String(err);
    return {
      data: null,
      error: new Error('Staff Profile Lookup Failed: ' + msg),
      failureReason: 'database_or_network',
    };
  }
}

// ---------- Staff Provisioning & Management (Superuser) ----------

export interface AdminCreateStaffParams {
  email: string;
  full_name: string;
  role: 'superuser' | 'normal_user';
  phone?: string;
  can_enter_results?: boolean;
  can_review_results?: boolean;
  can_add_lab_tests?: boolean;
  temporary_password?: string;
}

export interface AdminCreateStaffResult {
  success: boolean;
  message: string;
  profile: StaffProfile;
  credentials?: {
    email: string;
    temporary_password?: string;
    auto_generated?: boolean;
  };
  // Optional backward-compatibility fields for test fixtures
  staff?: StaffProfile;
  auth_user_id?: string;
  temporary_password?: string;
}

/**
 * Invoke the secure admin-create-staff Edge Function to provision an Auth user and staff profile.
 * Requires active superuser session.
 */
export async function adminCreateStaff(
  params: AdminCreateStaffParams
): Promise<RpcResult<AdminCreateStaffResult>> {
  try {
    const client = getClient();
    await assertAuthenticated();

    const { data, error } = await client.functions.invoke('admin-create-staff', {
      body: params,
    });

    if (error) {
      return { data: null, error: new Error(error.message || 'Staff provisioning failed.') };
    }

    if (data && data.error) {
      return { data: null, error: new Error(data.error) };
    }

    return { data: data as AdminCreateStaffResult, error: null };
  } catch (err: any) {
    return { data: null, error: err instanceof Error ? err : new Error(String(err)) };
  }
}

/**
 * Retrieve the authoritative list of staff profiles from the PostgreSQL database.
 */
export async function listStaffProfiles(): Promise<RpcResult<StaffProfile[]>> {
  try {
    const client = getClient();
    await assertAuthenticated();

    const { data, error } = await client
      .from('staff_profiles')
      .select('*')
      .order('created_at', { ascending: true });

    if (error) {
      return { data: null, error: new Error('Failed to retrieve staff profiles: ' + error.message) };
    }

    return { data: (data || []) as StaffProfile[], error: null };
  } catch (err: any) {
    return { data: null, error: err instanceof Error ? err : new Error(String(err)) };
  }
}

/**
 * Authoritatively update an existing staff profile record in the database.
 */
export async function updateStaffProfile(
  id: string,
  updates: Partial<StaffProfile>
): Promise<RpcResult<StaffProfile>> {
  try {
    const client = getClient();
    await assertAuthenticated();

    const { data, error } = await client
      .from('staff_profiles')
      .update({
        ...updates,
        updated_at: new Date().toISOString(),
      })
      .eq('id', id)
      .select()
      .single();

    if (error) {
      return { data: null, error: new Error('Failed to update staff profile: ' + error.message) };
    }

    return { data: data as StaffProfile, error: null };
  } catch (err: any) {
    return { data: null, error: err instanceof Error ? err : new Error(String(err)) };
  }
}

/**
 * Authoritatively deactivate a staff profile record in the database.
 */
export async function deactivateStaffProfile(id: string): Promise<RpcResult<StaffProfile>> {
  try {
    const client = getClient();
    await assertAuthenticated();

    const { data, error } = await client
      .from('staff_profiles')
      .update({
        is_active: false,
        updated_at: new Date().toISOString(),
      })
      .eq('id', id)
      .select()
      .single();

    if (error) {
      return { data: null, error: new Error('Failed to deactivate staff profile: ' + error.message) };
    }

    return { data: data as StaffProfile, error: null };
  } catch (err: any) {
    return { data: null, error: err instanceof Error ? err : new Error(String(err)) };
  }
}

// ---------- RPC Wrappers ----------
export interface RegisterPatientParams {
  fullName: string;
  gender?: string;
  ageYears?: number | null;
  phone?: string | null;
  email?: string | null;
  address?: string | null;
  emergencyContact?: string | null;
  rawAgeInput?: string | null;
  manualReviewRequired?: boolean;
  historicalTestsRequested?: string | null;
}

/** Register a patient atomically via RPC */
export async function registerPatient(params: RegisterPatientParams): Promise<RpcResult<Patient>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('register_patient', {
    p_full_name: params.fullName,
    p_gender: params.gender ?? 'Unknown',
    p_age_years: params.ageYears ?? null,
    p_phone: params.phone ?? null,
    p_email: params.email ?? null,
    p_address: params.address ?? null,
    p_emergency_contact: params.emergencyContact ?? null,
    p_raw_age_input: params.rawAgeInput ?? null,
    p_manual_review_required: params.manualReviewRequired ?? false,
    p_historical_tests_requested: params.historicalTestsRequested ?? null,
  });
  if (error) {
    return { data: null, error: new Error('Patient registration failed: ' + error.message) };
  }
  return { data: data as unknown as Patient, error: null };
}

/** Allocate the next patient number (text) */
export async function allocateNextPatientNumber(): Promise<RpcResult<string>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('allocate_next_patient_number');
  if (error) {
    return { data: null, error: new Error('Failed to allocate patient number: ' + error.message) };
  }
  // Supabase returns the raw value; cast to string
  return { data: data as unknown as string, error: null };
}

/** Create a visit with ordered tests */
export async function createVisitWithOrders(
  patientId: string,
  testIds: string[],
  notes: string | null,
  nonce: string,
): Promise<RpcResult<string>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('create_visit_with_orders', {
    p_patient_id: patientId,
    p_test_ids: testIds,
    p_notes: notes,
    p_nonce: nonce,
  });
  if (error) {
    return { data: null, error: new Error('Visit creation failed: ' + error.message) };
  }
  return { data: data as unknown as string, error: null };
}

/**
 * Record a payment via database RPC.
 * SQL signature: record_lab_payment(p_visit_id uuid, p_amount numeric,
 *   p_payment_method text, p_receipt_number text, p_business_date date, p_notes text)
 * Returns: uuid (new payment id)
 */
export async function recordLabPayment(
  visitId: string,
  amount: number,
  paymentMethod: 'Cash' | 'Transfer' | 'Bank Transfer',
  receiptNumber: string,
  businessDate: string,   // ISO date string YYYY-MM-DD — required by SQL
  notes?: string,
): Promise<RpcResult<string>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('record_lab_payment', {
    p_visit_id: visitId,
    p_amount: amount,
    p_payment_method: paymentMethod,
    p_receipt_number: receiptNumber,
    p_business_date: businessDate,
    p_notes: notes ?? null,
  });
  if (error) {
    return { data: null, error: new Error('Payment recording failed: ' + error.message) };
  }
  return { data: data as unknown as string, error: null };
}

export interface SplitPaymentResult {
  cash_payment_id: string;
  transfer_payment_id: string;
  cash_receipt_number: string;
  transfer_receipt_number: string;
  total_amount: number;
}

/**
 * Record a split payment (Cash + Transfer) atomically in a single database transaction.
 * SQL signature: record_split_payment(p_visit_id uuid, p_cash_amount numeric,
 *   p_transfer_amount numeric, p_cash_receipt_number text, p_transfer_receipt_number text,
 *   p_business_date date, p_notes text, p_nonce text) RETURNS jsonb
 */
export async function recordSplitPayment(
  visitId: string,
  cashAmount: number,
  transferAmount: number,
  cashReceiptNumber: string,
  transferReceiptNumber: string,
  businessDate: string,
  notes?: string,
  nonce?: string,
): Promise<RpcResult<SplitPaymentResult>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('record_split_payment', {
    p_visit_id: visitId,
    p_cash_amount: cashAmount,
    p_transfer_amount: transferAmount,
    p_cash_receipt_number: cashReceiptNumber,
    p_transfer_receipt_number: transferReceiptNumber,
    p_business_date: businessDate,
    p_notes: notes ?? null,
    p_nonce: nonce ?? null,
  });
  if (error) {
    return { data: null, error: new Error('Split payment failed: ' + error.message) };
  }
  return { data: data as unknown as SplitPaymentResult, error: null };
}

/**
 * Cancel a previously recorded payment (superuser only).
 * SQL signature: cancel_lab_payment(p_payment_id uuid, p_reason text) RETURNS void
 */
export async function cancelLabPayment(
  paymentId: string,
  reason: string,
): Promise<RpcResult<null>> {
  const client = getClient();
  await assertAuthenticated();
  const { error } = await client.rpc('cancel_lab_payment', {
    p_payment_id: paymentId,
    p_reason: reason,
  });
  if (error) {
    return { data: null, error: new Error('Payment cancellation failed: ' + error.message) };
  }
  return { data: null, error: null };
}

/**
 * Submit a daily closing.
 * SQL signature: submit_daily_closing(p_staff_id uuid, p_physical_cash numeric,
 *   p_business_date date, p_actual_transfer numeric DEFAULT 0) RETURNS uuid
 */
export async function submitDailyClosing(
  staffId: string,
  physicalCash: number,
  businessDate: string, // ISO date YYYY-MM-DD — required by SQL
  actualTransfer: number = 0,
): Promise<RpcResult<string>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('submit_daily_closing', {
    p_staff_id: staffId,
    p_physical_cash: physicalCash,
    p_business_date: businessDate,
    p_actual_transfer: actualTransfer,
  });
  if (error) {
    return { data: null, error: new Error('Daily closing failed: ' + error.message) };
  }
  return { data: data as unknown as string, error: null };
}

/**
 * Superuser verification of a submitted daily closing.
 * SQL signature: verify_daily_closing(p_closing_id uuid, p_notes text DEFAULT NULL) RETURNS void
 */
export async function verifyDailyClosing(
  closingId: string,
  notes?: string,
): Promise<RpcResult<null>> {
  const client = getClient();
  await assertAuthenticated();
  const { error } = await client.rpc('verify_daily_closing', {
    p_closing_id: closingId,
    p_notes: (notes !== undefined && notes !== null && notes.trim() !== '') ? notes.trim() : null,
  });
  if (error) {
    return { data: null, error: new Error('Closing verification failed: ' + error.message) };
  }
  return { data: null, error: null };
}

/**
 * Superuser reconciliation of a submitted daily closing with verified bank transfer amount.
 * SQL signature: reconcile_daily_closing(p_closing_id uuid, p_actual_transfer numeric, p_notes text DEFAULT NULL) RETURNS void
 */
export async function reconcileDailyClosing(
  closingId: string,
  actualTransfer: number,
  notes?: string,
): Promise<RpcResult<null>> {
  const client = getClient();
  await assertAuthenticated();
  const { error } = await client.rpc('reconcile_daily_closing', {
    p_closing_id: closingId,
    p_actual_transfer: actualTransfer,
    p_notes: (notes !== undefined && notes !== null && notes.trim() !== '') ? notes.trim() : null,
  });
  if (error) {
    return { data: null, error: new Error('Closing reconciliation failed: ' + error.message) };
  }
  return { data: null, error: null };
}


/**
 * Apply a correction to a previously submitted closing (superuser only).
 * SQL signature: apply_closing_correction(p_closing_id uuid, p_new_cash numeric,
 *   p_reason text, p_authorized_by uuid) RETURNS void
 *
 * IMPORTANT: p_authorized_by must match auth.uid() of the calling superuser.
 * The SQL function validates this to prevent spoofing.
 */
export async function applyClosingCorrection(
  closingId: string,
  newCash: number,
  reason: string,
  authorizedByStaffId: string, // must be the authenticated superuser's staff_profiles.id
): Promise<RpcResult<null>> {
  const client = getClient();
  await assertAuthenticated();
  const { error } = await client.rpc('apply_closing_correction', {
    p_closing_id: closingId,
    p_new_cash: newCash,
    p_reason: reason,
    p_authorized_by: authorizedByStaffId,
  });
  if (error) {
    return { data: null, error: new Error('Closing correction failed: ' + error.message) };
  }
  return { data: null, error: null };
}

/**
 * Amend a released test result.
 * SQL signature: amend_released_result(p_result_id uuid, p_new_value text,
 *   p_reason text) RETURNS uuid (revision id)
 */
export async function amendReleasedResult(
  resultId: string,
  newResultValue: string,
  amendmentReason: string,
): Promise<RpcResult<string>> {
  const client = getClient();
  await assertAuthenticated();
  const { data, error } = await client.rpc('amend_released_result', {
    p_result_id: resultId,
    p_new_value: newResultValue,
    p_reason: amendmentReason,
  });
  if (error) {
    return { data: null, error: new Error('Result amendment failed: ' + error.message) };
  }
  return { data: data as unknown as string, error: null };
}

// Export a simple status check for UI consumption
export function isReady(): boolean {
  return isSupabaseConfigured && !!supabase;
}
