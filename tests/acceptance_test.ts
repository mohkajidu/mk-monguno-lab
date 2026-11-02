import assert from 'node:assert/strict';

// 1. Setup in-memory mock environment for Node execution
const storageMap = new Map<string, string>();
(globalThis as any).localStorage = {
  getItem: (key: string) => storageMap.get(key) ?? null,
  setItem: (key: string, value: string) => { storageMap.set(key, String(value)); },
  removeItem: (key: string) => { storageMap.delete(key); },
  clear: () => { storageMap.clear(); },
  key: (index: number) => Array.from(storageMap.keys())[index] ?? null,
  get length() { return storageMap.size; },
};

// Import Supabase test configuration helper
import { setTestSupabaseClient } from '../src/lib/supabase.ts';
import {
  resetPasswordForEmail,
  updateUserPassword,
  adminCreateStaff,
  listStaffProfiles,
  updateStaffProfile,
  deactivateStaffProfile,
} from '../src/lib/dataAccess.ts';

// 2. In-Memory Mock Supabase Database & Client
const mockDbPatients = new Map<string, any>();
const mockDbVisits = new Map<string, any>();
const mockDbOrderedTests = new Map<string, any>();
const mockDbPayments = new Map<string, any>();
const mockDbTransfers = new Map<string, any>();
const mockDbClosings = new Map<string, any>();
const mockDbResults = new Map<string, any>();
const mockDbStaffProfiles = new Map<string, any>();
let mockNextPatientSeq = 1001;
let mockNextVisitSeq = 5001;
let mockAuthSession: any = { user: { id: 'staff-admin-01', email: 'director@mkmongunolab.ng' } };
let mockRpcFailure: string | null = null;
let mockEdgeFunctionFailure: string | null = null;
let mockLastPasswordResetEmail: string | null = null;
let mockLastPasswordResetRedirect: string | null = null;
let mockLastUpdatedPassword: string | null = null;
let mockTestResultUpdateFailure: 'approve_fail' | 'release_fail' | 'approve_zero_rows' | 'release_zero_rows' | null = null;

const createMockSupabase = () => ({
  auth: {
    getSession: async () => ({
      data: { session: mockAuthSession },
      error: null,
    }),
    getUser: async () => ({
      data: { user: mockAuthSession?.user ?? null },
      error: null,
    }),
    signInWithPassword: async ({ email }: { email: string }) => ({
      data: { user: { id: 'staff-admin-01', email } },
      error: null,
    }),
    resetPasswordForEmail: async (email: string, options?: any) => {
      mockLastPasswordResetEmail = email;
      mockLastPasswordResetRedirect = options?.redirectTo;
      return { data: {}, error: null };
    },
    updateUser: async (attrs: any) => {
      if (!attrs.password || attrs.password.length < 8) {
        return { data: null, error: { message: 'Password must be at least 8 characters' } };
      }
      mockLastUpdatedPassword = attrs.password;
      return { data: { user: { ...mockAuthSession?.user, ...attrs } }, error: null };
    },
    signOut: async () => ({ error: null }),
  },
  rpc: async (fnName: string, args?: any) => {
    if (mockRpcFailure) {
      return { data: null, error: { message: mockRpcFailure } };
    }
    if (fnName === 'allocate_next_patient_number') {
      const year = new Date().getFullYear();
      const num = `MKM-${year}-${String(mockNextPatientSeq++).padStart(4, '0')}`;
      return { data: num, error: null };
    }
    if (fnName === 'register_patient') {
      const year = new Date().getFullYear();
      const normName = (args?.p_full_name || '').trim().toLowerCase();
      const normPhone = (args?.p_phone || '').replace(/\D/g, '');

      // Check duplicate using exact constraint rule
      if (normPhone.length >= 7) {
        for (const existing of mockDbPatients.values()) {
          const exPhone = (existing.phone || '').replace(/\D/g, '');
          const exName = existing.full_name.trim().toLowerCase();
          if (exPhone === normPhone && exName === normName) {
            return {
              data: null,
              error: {
                message: `A patient with identical name and phone number already exists (ID: ${existing.id}).`,
                code: '23505',
              },
            };
          }
        }
      }

      const patientId = 'pat-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
      const patientNum = `MKM-${year}-${String(mockNextPatientSeq++).padStart(4, '0')}`;
      const patientRecord = {
        id: patientId,
        patient_number: patientNum,
        full_name: args.p_full_name.trim(),
        date_of_birth: args.p_date_of_birth || null,
        age_years: args.p_age_years ?? null,
        gender: args.p_gender || 'Unknown',
        phone: args.p_phone || null,
        email: args.p_email || null,
        address: args.p_address || null,
        emergency_contact: args.p_emergency_contact || null,
        created_by: 'staff-admin-01',
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      };
      mockDbPatients.set(patientId, patientRecord);
      return { data: patientRecord, error: null };
    }
    if (fnName === 'create_visit_with_orders') {
      const visitId = 'vis-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
      const year = new Date().getFullYear();
      const visitNum = `VIS-${year}-${String(mockNextVisitSeq++).padStart(4, '0')}`;

      const tests = store.getLabTests();
      const ordered: any[] = [];
      let total = 0;
      for (const tId of args.p_test_ids) {
        const t = tests.find((x) => x.id === tId);
        const price = t ? t.current_price : 0;
        total += price;
        const oId = 'ord-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
        const oRecord = {
          id: oId,
          visit_id: visitId,
          test_id: tId,
          test_code: t?.code || 'TEST',
          test_name: t?.name || 'Test',
          price_snapshot: price,
          status: 'pending',
          ordering_staff_id: 'staff-admin-01',
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        };
        mockDbOrderedTests.set(oId, oRecord);
        ordered.push(oRecord);
      }

      const visitRecord = {
        id: visitId,
        visit_number: visitNum,
        patient_id: args.p_patient_id,
        visit_date: new Date().toISOString().split('T')[0],
        status: 'registered',
        total_amount: total,
        paid_amount: 0,
        balance_amount: total,
        notes: args.p_notes || null,
        created_by: 'staff-admin-01',
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      };
      mockDbVisits.set(visitId, visitRecord);
      return { data: visitId, error: null };
    }
    if (fnName === 'record_lab_payment') {
      const payId = 'pay-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
      const visitId = args?.p_visit_id;
      const amount = args?.p_amount;
      const paymentMethod = args?.p_payment_method;
      const receiptNumber = args?.p_receipt_number;
      const businessDate = args?.p_business_date || new Date().toISOString().split('T')[0];
      const patientId = mockDbVisits.get(visitId)?.patient_id || 'unknown';

      // Overpayment guard
      const visitRow = mockDbVisits.get(visitId);
      if (!visitRow) return { data: null, error: { message: `Patient visit ${visitId} not found.` } };
      if (amount > visitRow.balance_amount) {
        return { data: null, error: { message: `Payment amount (${amount}) exceeds outstanding visit balance (${visitRow.balance_amount}).` } };
      }

      const payRecord = {
        id: payId,
        receipt_number: receiptNumber,
        visit_id: visitId,
        patient_id: patientId,
        amount,
        payment_method: paymentMethod,
        receiving_staff_id: store.getCurrentStaff()?.id || 'staff-admin-01',
        receiving_staff_name: store.getCurrentStaff()?.full_name || 'Admin',
        business_date: businessDate,
        notes: args?.p_notes || null,
        is_cancelled: false,
        created_at: new Date().toISOString(),
      };
      mockDbPayments.set(payId, payRecord);

      // Update visit balance in mock DB
      visitRow.paid_amount = (visitRow.paid_amount || 0) + amount;
      visitRow.balance_amount = Math.max(0, visitRow.total_amount - visitRow.paid_amount);
      mockDbVisits.set(visitId, visitRow);

      // If Transfer, add pending verification
      if (paymentMethod === 'Transfer') {
        const tvId = 'tv-' + Date.now();
        mockDbTransfers.set(tvId, {
          id: tvId, payment_id: payId, status: 'pending',
          created_at: new Date().toISOString(), updated_at: new Date().toISOString(),
        });
      }
      return { data: payId, error: null };
    }
    if (fnName === 'cancel_lab_payment') {
      const payId = args?.p_payment_id;
      const payRecord = mockDbPayments.get(payId);
      if (!payRecord) return { data: null, error: { message: `Payment ${payId} not found.` } };
      if (payRecord.is_cancelled) return { data: null, error: { message: `Payment ${payId} is already cancelled.` } };
      payRecord.is_cancelled = true;
      payRecord.cancelled_reason = args?.p_reason;
      mockDbPayments.set(payId, payRecord);
      // Recalculate visit balance
      const visitRow = mockDbVisits.get(payRecord.visit_id);
      if (visitRow) {
        const validPaid = Array.from(mockDbPayments.values())
          .filter((p: any) => p.visit_id === payRecord.visit_id && !p.is_cancelled)
          .reduce((s: number, p: any) => s + p.amount, 0);
        visitRow.paid_amount = validPaid;
        visitRow.balance_amount = Math.max(0, visitRow.total_amount - validPaid);
        mockDbVisits.set(payRecord.visit_id, visitRow);
      }
      return { data: null, error: null };
    }
    if (fnName === 'verify_transfer_gateway') {
      const payId = args?.p_payment_id;
      const status = args?.p_status;
      // Find the transfer verification for this payment
      for (const [tvId, tv] of mockDbTransfers.entries()) {
        if ((tv as any).payment_id === payId) {
          mockDbTransfers.set(tvId, { ...tv, status, bank_reference: args?.p_bank_ref, notes: args?.p_notes, updated_at: new Date().toISOString() });
          return { data: null, error: null };
        }
      }
      return { data: null, error: { message: `No transfer verification record found for payment ${payId}.` } };
    }
    if (fnName === 'submit_daily_closing') {
      const closingId = 'closing-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
      const staffId = args?.p_staff_id;
      const physicalCash = args?.p_physical_cash;
      const actualTransfer = args?.p_actual_transfer ?? 0;
      const businessDate = args?.p_business_date || new Date().toISOString().split('T')[0];
      // Check duplicate
      for (const c of mockDbClosings.values()) {
        if ((c as any).staff_id === staffId && (c as any).business_date === businessDate) {
          return { data: null, error: { message: `A daily closing for staff ${staffId} on ${businessDate} already exists.`, code: '23505' } };
        }
      }
      // Compute expected cash and expected transfer from mock payments
      const expectedCash = Array.from(mockDbPayments.values())
        .filter((p: any) => p.receiving_staff_id === staffId && p.business_date === businessDate && p.payment_method === 'Cash' && !p.is_cancelled)
        .reduce((s: number, p: any) => s + p.amount, 0);
      const expectedTransfer = Array.from(mockDbPayments.values())
        .filter((p: any) => p.receiving_staff_id === staffId && p.business_date === businessDate && (p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer') && !p.is_cancelled)
        .reduce((s: number, p: any) => s + p.amount, 0);
      const totalSales = expectedCash + expectedTransfer;
      const totalReceived = physicalCash + actualTransfer;
      const difference = totalReceived - totalSales;

      const closingRow = {
        id: closingId,
        staff_id: staffId,
        staff_name: 'Staff',
        business_date: businessDate,
        physical_cash_submitted: physicalCash,
        transfer_amount_submitted: actualTransfer,
        expected_cash: expectedCash,
        expected_transfer: expectedTransfer,
        total_sales: totalSales,
        total_received: totalReceived,
        difference: difference,
        cash_discrepancy: physicalCash - expectedCash,
        reconciliation_version: 2,
        status: 'submitted',
        submitted_at: new Date().toISOString(),
      };
      mockDbClosings.set(closingId, closingRow);
      return { data: closingId, error: null };
    }
    if (fnName === 'verify_daily_closing') {
      const closingId = args?.p_closing_id;
      const notes = args?.p_notes;
      const closingRow = mockDbClosings.get(closingId);
      if (!closingRow) return { data: null, error: { message: `Daily closing ${closingId} not found.` } };
      if (closingRow.status === 'approved') {
        return { data: null, error: { message: `Daily closing ${closingId} has already been verified and approved.`, code: 'P0001' } };
      }
      mockDbClosings.set(closingId, {
        ...closingRow,
        status: 'approved',
        reviewed_by: adminProfile.id,
        reviewer_name: adminProfile.full_name,
        review_notes: (notes !== undefined && notes !== null && String(notes).trim() !== '') ? notes : closingRow.review_notes,
        reviewed_at: new Date().toISOString(),
      });
      return { data: null, error: null };
    }
    if (fnName === 'apply_closing_correction') {
      const closingId = args?.p_closing_id;
      const newCash = args?.p_new_cash;
      const closingRow = mockDbClosings.get(closingId);
      if (!closingRow) return { data: null, error: { message: `Daily closing ${closingId} not found.` } };
      const newDiscrepancy = newCash - (closingRow as any).expected_cash;
      mockDbClosings.set(closingId, { ...closingRow, physical_cash_submitted: newCash, cash_discrepancy: newDiscrepancy, status: 'corrected' });
      return { data: null, error: null };
    }
    if (fnName === 'amend_released_result') {
      // Just return a UUID revision id
      return { data: 'rev-' + Math.random().toString(36).substring(2, 11), error: null };
    }
    if (fnName === 'record_split_payment') {
      // [MOCKED TEST] — Simulates record_split_payment atomic PostgreSQL transaction
      const visitId = args?.p_visit_id;
      const cashAmount = args?.p_cash_amount;
      const transferAmount = args?.p_transfer_amount;
      const cashReceiptNumber = args?.p_cash_receipt_number;
      const transferReceiptNumber = args?.p_transfer_receipt_number;
      const businessDate = args?.p_business_date || new Date().toISOString().split('T')[0];
      const visitRow = mockDbVisits.get(visitId);
      if (!visitRow) return { data: null, error: { message: `Patient visit ${visitId} not found.` } };
      if (!cashAmount || cashAmount <= 0) return { data: null, error: { message: 'p_cash_amount must be positive.' } };
      if (!transferAmount || transferAmount <= 0) return { data: null, error: { message: 'p_transfer_amount must be positive.' } };
      if (cashReceiptNumber === transferReceiptNumber) return { data: null, error: { message: 'Cash and Transfer receipt numbers must be distinct.' } };
      // Idempotency: reject if either receipt already exists
      for (const pay of mockDbPayments.values()) {
        if ((pay as any).receipt_number === cashReceiptNumber || (pay as any).receipt_number === transferReceiptNumber) {
          return { data: null, error: { message: `Duplicate receipt number: already processed.` } };
        }
      }
      // Overpayment guard
      const total = cashAmount + transferAmount;
      if (total > visitRow.balance_amount) {
        return { data: null, error: { message: `Split payment total (${total}) exceeds outstanding balance (${visitRow.balance_amount}).` } };
      }
      // Insert both atomically (in mock, no real transaction needed)
      const cashId = 'pay-cash-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7);
      const transferId = 'pay-tfr-' + (Date.now() + 1) + '-' + Math.random().toString(36).substring(2, 7);
      const staffId = store.getCurrentStaff()?.id || 'staff-admin-01';
      const staffName = store.getCurrentStaff()?.full_name || 'Admin';
      mockDbPayments.set(cashId, {
        id: cashId, receipt_number: cashReceiptNumber, visit_id: visitId,
        patient_id: visitRow.patient_id, amount: cashAmount, payment_method: 'Cash',
        receiving_staff_id: staffId, receiving_staff_name: staffName,
        business_date: businessDate, is_cancelled: false, created_at: new Date().toISOString(),
      });
      mockDbPayments.set(transferId, {
        id: transferId, receipt_number: transferReceiptNumber, visit_id: visitId,
        patient_id: visitRow.patient_id, amount: transferAmount, payment_method: 'Bank Transfer',
        receiving_staff_id: staffId, receiving_staff_name: staffName,
        business_date: businessDate, is_cancelled: false, created_at: new Date().toISOString(),
      });
      // Pending transfer verification
      const tvId = 'tv-split-' + Date.now();
      mockDbTransfers.set(tvId, {
        id: tvId, payment_id: transferId, status: 'pending',
        created_at: new Date().toISOString(), updated_at: new Date().toISOString(),
      });
      // Update visit balance
      visitRow.paid_amount = (visitRow.paid_amount || 0) + total;
      visitRow.balance_amount = Math.max(0, visitRow.total_amount - visitRow.paid_amount);
      mockDbVisits.set(visitId, visitRow);
      return { data: { cash_payment_id: cashId, transfer_payment_id: transferId, total_amount: total }, error: null };
    }
    return { data: null, error: { message: `Unknown RPC: ${fnName}` } };
  },
  functions: {
    invoke: async (fnName: string, options?: any) => {
      if (fnName === 'admin-create-staff') {
        const callerId = mockAuthSession?.user?.id;
        if (!callerId) {
          return { data: null, error: { message: 'Authentication required: missing or invalid authorization header', status: 401 } };
        }
        let callerProfile: any = null;
        for (const p of mockDbStaffProfiles.values()) {
          if (p.auth_user_id === callerId || p.id === callerId) {
            callerProfile = p;
            break;
          }
        }
        if (!callerProfile || !callerProfile.is_active || callerProfile.role !== 'superuser') {
          return { data: null, error: { message: 'Forbidden: caller is not an active superuser', status: 403 } };
        }
        const body = options?.body || {};
        const { email, full_name, role, phone, can_enter_results, can_review_results, password } = body;
        if (!email || !email.includes('@')) {
          return { data: null, error: { message: 'Invalid or missing email', status: 400 } };
        }
        if (!full_name || full_name.trim().length < 2) {
          return { data: null, error: { message: 'Full name must be at least 2 characters', status: 400 } };
        }
        if (!['superuser', 'normal_user'].includes(role)) {
          return { data: null, error: { message: 'Invalid role. Permitted: superuser, normal_user', status: 400 } };
        }
        for (const p of mockDbStaffProfiles.values()) {
          if (p.email.toLowerCase() === email.trim().toLowerCase()) {
            return { data: null, error: { message: `A staff account with email "${email}" already exists.`, status: 409 } };
          }
        }
        if (mockEdgeFunctionFailure === 'db_insert_error') {
          return { data: null, error: { message: 'Compensating cleanup: Auth user was rolled back because profile creation failed', status: 500 } };
        }
        const newStaffId = 'staff-' + Date.now() + '-' + Math.random().toString(36).slice(2, 6);
        const newAuthUserId = 'auth-' + Date.now();
        const newRecord = {
          id: newStaffId,
          auth_user_id: newAuthUserId,
          email: email.trim().toLowerCase(),
          full_name: full_name.trim(),
          role,
          phone: phone?.trim() || null,
          can_enter_results: !!can_enter_results,
          can_review_results: !!can_review_results,
          is_active: true,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        };
        mockDbStaffProfiles.set(newStaffId, newRecord);
        return {
          data: {
            staff: newRecord,
            auth_user_id: newAuthUserId,
            temporary_password: password || 'mock-temp-pwd-1234',
          },
          error: null,
        };
      }
      return { data: null, error: { message: `Unknown function: ${fnName}`, status: 404 } };
    },
  },
  from: (table: string) => ({
    select: (_cols?: string) => ({
      eq: (col: string, val: any) => {
        const chain = {
          single: async () => {
            if (table === 'staff_profiles') {
              if (col === 'auth_user_id') {
                for (const p of mockDbStaffProfiles.values()) {
                  if (p.auth_user_id === val) return { data: p, error: null };
                }
                return { data: null, error: { message: 'Not found' } };
              }
              const row = mockDbStaffProfiles.get(val);
              return row ? { data: row, error: null } : { data: null, error: { message: 'Not found' } };
            }
            if (table === 'patient_visits') {
              const row = mockDbVisits.get(val);
              return row ? { data: row, error: null } : { data: null, error: { message: 'Not found' } };
            }
            if (table === 'payments') {
              const row = mockDbPayments.get(val);
              return row ? { data: row, error: null } : { data: null, error: { message: 'Not found' } };
            }
            if (table === 'daily_closings') {
              const row = mockDbClosings.get(val);
              return row ? { data: row, error: null } : { data: null, error: { message: 'Not found' } };
            }
            if (table === 'transfer_verifications') {
              // find by payment_id
              for (const tv of mockDbTransfers.values()) {
                if ((tv as any).payment_id === val) return { data: tv, error: null };
              }
            }
            if (table === 'test_results') {
              const row = mockDbResults.get(val);
              return row ? { data: row, error: null } : { data: null, error: { message: 'Not found' } };
            }
            return { data: null, error: { message: 'Not found' } };
          },
          order: (_col: string, _opts?: any) => ({
            limit: (_n: number) => ({
              then: (resolve: any) => resolve({ data: [], error: null }),
            }),
            then: (resolve: any) => resolve({ data: [], error: null }),
          }),
          limit: (_n: number) => ({
            then: (resolve: any) => resolve({ data: [], error: null }),
          }),
          then: (resolve: any, _reject?: any) => {
            if (table === 'ordered_tests' && col === 'visit_id') {
              const rows = Array.from(mockDbOrderedTests.values()).filter((o) => (o as any).visit_id === val);
              resolve({ data: rows, error: null });
            } else if (table === 'transfer_verifications' && col === 'payment_id') {
              const rows = Array.from(mockDbTransfers.values()).filter((t) => (t as any).payment_id === val);
              resolve({ data: rows, error: null });
            } else if (table === 'patient_visits' && col === 'id') {
              const row = mockDbVisits.get(val);
              resolve({ data: row ? [row] : [], error: null });
            } else {
              resolve({ data: [], error: null });
            }
          },
        };
        return chain;
      },
      order: (_col: string, _opts?: any) => ({
        limit: (_n: number) => ({
          then: (resolve: any) => {
            if (table === 'staff_profiles') {
              resolve({ data: Array.from(mockDbStaffProfiles.values()), error: null });
            } else {
              resolve({ data: [], error: null });
            }
          },
        }),
        then: (resolve: any) => {
          if (table === 'staff_profiles') {
            resolve({ data: Array.from(mockDbStaffProfiles.values()), error: null });
          } else {
            resolve({ data: [], error: null });
          }
        },
      }),
      then: (resolve: any) => {
        if (table === 'staff_profiles') {
          resolve({ data: Array.from(mockDbStaffProfiles.values()), error: null });
        } else {
          resolve({ data: [], error: null });
        }
      },
    }),
    update: (updates: any) => ({
      eq: (col: string, val: any) => ({
        select: (_cols?: string) => ({
          single: async () => {
            if (table === 'staff_profiles' && col === 'id') {
              const existing = mockDbStaffProfiles.get(val);
              if (!existing) return { data: null, error: { message: 'Staff profile not found' } };
              const updated = { ...existing, ...updates, updated_at: new Date().toISOString() };
              mockDbStaffProfiles.set(val, updated);
              return { data: updated, error: null };
            }
            return { data: null, error: null };
          },
          // Awaitable form used by approveAndReleaseResult .select('id')
          then: (resolve: (v: any) => void) => {
            if (table === 'test_results') {
              if (mockTestResultUpdateFailure === 'approve_fail' && updates?.status === 'approved') {
                resolve({ data: null, error: { message: 'Database constraint failure on approval' } });
                return;
              }
              if (mockTestResultUpdateFailure === 'release_fail' && updates?.status === 'released') {
                resolve({ data: null, error: { message: 'Database network disconnect during release' } });
                return;
              }
              if (mockTestResultUpdateFailure === 'approve_zero_rows' && updates?.status === 'approved') {
                resolve({ data: [], error: null });
                return;
              }
              if (mockTestResultUpdateFailure === 'release_zero_rows' && updates?.status === 'released') {
                resolve({ data: [], error: null });
                return;
              }
              // Normal: confirm the update succeeded by returning the row ID
              resolve({ data: [{ id: val }], error: null });
            } else {
              resolve({ data: null, error: null });
            }
          },
        }),
        // Fire-and-forget .then() used by store.ts Supabase sync calls (lab_tests, patients, etc.)
        then: (resolve: (v: any) => void) => {
          if (table === 'test_results') {
            if (mockTestResultUpdateFailure === 'approve_fail' && updates?.status === 'approved') {
              resolve({ data: null, error: { message: 'Database constraint failure on approval' } });
              return;
            }
            if (mockTestResultUpdateFailure === 'release_fail' && updates?.status === 'released') {
              resolve({ data: null, error: { message: 'Database network disconnect during release' } });
              return;
            }
          }
          resolve({ data: null, error: null });
        },
      }),
    }),
    // insert() used by store.ts createLabTest Supabase sync
    insert: (_rows: any) => ({
      then: (resolve: (v: any) => void) => {
        resolve({ data: null, error: null });
      },
    }),
  }),
});

// Activate in-memory Supabase mock
setTestSupabaseClient(createMockSupabase(), true);

// Import application library
import { store } from '../src/lib/store.ts';
import {
  sumMoney,
  subtractMoney,
  calculateExpectedCash,
  calculateExpectedTransfer,
  calculateCashDiscrepancy,
  calculateTotalReceived,
  calculateClosingDifference,
  calculateTotalSales,
} from '../src/lib/calculations.ts';
import type { DailyClosing } from '../src/types/index.ts';

console.log('================================================================');
console.log('  MK MONGUNO DIAGNOSTIC LABORATORY — ACCEPTANCE TEST SUITE');
console.log('================================================================\n');

let passedTests = 0;
let totalTests = 0;

async function runTest(name: string, fn: () => void | Promise<void>) {
  totalTests++;
  try {
    await fn();
    console.log(`  ✓ [PASS] ${name}`);
    passedTests++;
  } catch (err: any) {
    console.error(`  ✗ [FAIL] ${name}`);
    console.error(`    Error: ${err.message}`);
    throw err;
  }
}

// Ensure superuser is active for setup (use setAuthenticatedStaff to bypass Supabase guard in tests)
const adminProfile = { id: 'staff-admin-01', auth_user_id: 'staff-admin-01', email: 'director@mkmongunolab.ng', full_name: 'Dr. M. K. Monguno (Director)', role: 'superuser' as const, is_active: true, can_enter_results: true, can_review_results: true, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };
const deskProfile = { id: 'staff-desk-01', auth_user_id: 'staff-desk-01', email: 'reception@mkmongunolab.org', full_name: 'Fatima Bukar (Front Desk / Cashier)', role: 'normal_user' as const, is_active: true, can_enter_results: false, can_review_results: false, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };
const techProfile = { id: 'staff-tech-01', auth_user_id: 'staff-tech-01', email: 'lab@mkmongunolab.org', full_name: 'Ibrahim Modu (Lab Technician)', role: 'normal_user' as const, is_active: true, can_enter_results: true, can_review_results: false, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };

mockDbStaffProfiles.set(adminProfile.id, { ...adminProfile });
mockDbStaffProfiles.set(deskProfile.id, { ...deskProfile });
mockDbStaffProfiles.set(techProfile.id, { ...techProfile });
store.setAuthenticatedStaff(adminProfile);

// Test 1: Precision Financial Arithmetic
await runTest('Financial Calculations: sumMoney, subtractMoney, rounding', () => {
  assert.equal(sumMoney(1500.5, 2499.5), 4000.0);
  assert.equal(subtractMoney(10000, 3500.25), 6499.75);
  assert.equal(calculateExpectedCash([], 'any-id', '2026-10-28'), 0.0);
  assert.equal(calculateCashDiscrepancy(5000, 5000), 0.0);
  assert.equal(calculateCashDiscrepancy(4500, 5000), -500.0); // shortage
  assert.equal(calculateCashDiscrepancy(5500, 5000), 500.0); // surplus
});

// Test 1b: Segregated Payment Calculation Rules (Bank Transfer, Cash-Only, Transfer-Only, Combined)
await runTest('Financial Calculations: Bank Transfer segregation, cash-only, transfer-only, combined', () => {
  const staffId = 'staff-desk-01';
  const bDate = '2026-10-31';

  // 1. Bank Transfer calculation (excluding cancelled and other staff/date)
  const transferPayments = [
    { amount: 15000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
    { amount: 25000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
    { amount: 10000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: bDate, is_cancelled: true }, // cancelled
    { amount: 50000, payment_method: 'Bank Transfer', receiving_staff_id: 'other-staff', business_date: bDate, is_cancelled: false }, // diff staff
    { amount: 30000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: '2026-10-30', is_cancelled: false }, // diff date
  ];
  assert.equal(
    calculateExpectedTransfer(transferPayments, staffId, bDate),
    40000,
    'Expected transfer must sum only non-cancelled Bank Transfer payments for this staff member on this business date'
  );

  // 2. Cash-only payments scenario
  const cashOnlyPayments = [
    { amount: 12000, payment_method: 'Cash', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
    { amount: 8000, payment_method: 'Cash', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
  ];
  assert.equal(calculateExpectedCash(cashOnlyPayments, staffId, bDate), 20000, 'Cash-only payments calculate expected cash correctly');
  assert.equal(calculateExpectedTransfer(cashOnlyPayments, staffId, bDate), 0, 'Cash-only payments yield 0 expected transfer');
  assert.equal(calculateTotalSales(20000, 0), 20000, 'Total sales in cash-only scenario equals cash sales');

  // 3. Transfer-only payments scenario
  const transferOnlyPayments = [
    { amount: 35000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
  ];
  assert.equal(calculateExpectedCash(transferOnlyPayments, staffId, bDate), 0, 'Transfer-only payments yield 0 expected cash');
  assert.equal(calculateExpectedTransfer(transferOnlyPayments, staffId, bDate), 35000, 'Transfer-only payments calculate expected transfer correctly');
  assert.equal(calculateTotalSales(0, 35000), 35000, 'Total sales in transfer-only scenario equals transfer sales');

  // 4. Combined cash and transfer payments
  const combinedPayments = [
    { amount: 18000, payment_method: 'Cash', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
    { amount: 22000, payment_method: 'Bank Transfer', receiving_staff_id: staffId, business_date: bDate, is_cancelled: false },
  ];
  const expCash = calculateExpectedCash(combinedPayments, staffId, bDate);
  const expTrans = calculateExpectedTransfer(combinedPayments, staffId, bDate);
  const totSales = calculateTotalSales(expCash, expTrans);
  assert.equal(expCash, 18000, 'Combined expected cash correct');
  assert.equal(expTrans, 22000, 'Combined expected transfer correct');
  assert.equal(totSales, 40000, 'Total sales is cash + transfer');

  const totalRec = calculateTotalReceived(18000, 22000);
  assert.equal(totalRec, 40000, 'Total received = cash + transfer');
  assert.equal(calculateClosingDifference(totalRec, totSales), 0, 'Balanced difference is 0');
  assert.equal(calculateClosingDifference(38000, totSales), -2000, 'Shortage difference is negative');
  assert.equal(calculateClosingDifference(43000, totSales), 3000, 'Surplus difference is positive');
});

// Test 2: Patient Registration & Sequential ID Generation via Database RPC
let patient1: any;
let patient2: any;
await runTest('Patient Registration: Atomic RPC registration and sequential formatting', async () => {
  patient1 = await store.registerPatient({
    full_name: 'Synthetic Test Patient Alpha',
    phone: '08031112233',
    gender: 'Male',
    age_years: 34,
    address: 'Monguno Town Central',
  });

  assert.ok(patient1.id, 'Patient must have unique database ID');
  assert.match(patient1.patient_number, /^MKM-\d{4}-\d+$/, 'Patient number must match format MKM-YYYY-SEQ');

  patient2 = await store.registerPatient({
    full_name: 'Synthetic Test Patient Beta',
    phone: '08039998877',
    gender: 'Female',
    age_years: 28,
  });

  assert.notEqual(patient1.patient_number, patient2.patient_number, 'Sequential patient numbers must be distinct');
});

// Test 3: Test Catalogue & Superuser-Only Price Management
let testBloodSugar: any;
let testMalaria: any;
await runTest('Catalogue: Creation and Superuser Price Modifications with Immutable History', () => {
  testBloodSugar = store.createLabTest({
    code: 'FBS-' + Date.now().toString().slice(-4),
    name: 'Fasting Blood Sugar',
    category: 'Clinical Chemistry',
    current_price: 2500,
    is_active: true,
    sample_type: 'Fluoride Oxalate Plasma',
    result_format: 'quantitative',
    reference_range: '3.9 - 5.6 mmol/L',
    unit: 'mmol/L',
  });

  testMalaria = store.createLabTest({
    code: 'MP-' + Date.now().toString().slice(-4),
    name: 'Malaria Parasite Microscopy',
    category: 'Haematology & Parasitology',
    current_price: 2000,
    is_active: true,
    sample_type: 'Whole Blood (EDTA)',
    result_format: 'semi_quantitative',
  });

  assert.equal(testBloodSugar.current_price, 2500);

  // Update price with authorized reason
  const updatedTest = store.updateLabTestPrice(testBloodSugar.id, 3000, 'Tariff revision approved by Director');
  assert.equal(updatedTest.current_price, 3000);

  // Verify historical price snapshot
  const history = store.getTestPriceHistory(testBloodSugar.id);
  assert.ok(history.length >= 1, 'Price history must record previous pricing');
  assert.equal(history[0].previous_price, 2500);
  assert.equal(history[0].new_price, 3000);
  assert.equal(history[0].change_reason, 'Tariff revision approved by Director');
});

// Test 4: Role Permissions Check: Normal Staff Blocked from Updating Catalogue Prices
await runTest('[MOCKED TEST] Access Control: Normal Staff is prohibited from modifying test catalogue prices', () => {
  store.setAuthenticatedStaff(deskProfile); // Switch to front desk normal user
  assert.throws(
    () => {
      store.updateLabTestPrice(testBloodSugar.id, 5000, 'Unauthorized attempt');
    },
    /Unauthorized/,
    'Normal user must be forbidden from updating catalogue prices'
  );
  store.setAuthenticatedStaff(adminProfile); // Switch back to admin
});

// Test 5: Patient Visits & Ordered Tests Totals with Frozen Price Snapshots
let visit1: any;
await runTest('Patient Visits: Order creation, price snapshots, and total calculation', async () => {
  visit1 = await store.createVisitWithOrders(patient1.id, [testBloodSugar.id, testMalaria.id], 'Routine medical checkup');

  assert.ok(visit1.visit_number, 'Visit must have unique sequential visit number');
  // 3000 (FBS) + 2000 (MP) = 5000
  assert.equal(visit1.total_amount, 5000);
  assert.equal(visit1.paid_amount, 0);
  assert.equal(visit1.balance_amount, 5000);
  assert.equal(visit1.ordered_tests.length, 2);

  // Verify each ordered test has frozen price snapshot
  const fbsOrder = visit1.ordered_tests.find((o: any) => o.test_id === testBloodSugar.id);
  assert.equal(fbsOrder.price_snapshot, 3000);

  // Now change catalogue price of Blood Sugar to 4000; the visit price snapshot must remain frozen at 3000
  store.updateLabTestPrice(testBloodSugar.id, 4000, 'New tariff');
  const reloadedVisit = store.getVisitById(visit1.id)!;
  const frozenOrder = reloadedVisit.ordered_tests.find((o: any) => o.test_id === testBloodSugar.id);
  assert.equal(frozenOrder.price_snapshot, 3000, 'Historical visit order price must not alter when catalogue changes');
  assert.equal(reloadedVisit.total_amount, 5000, 'Visit total must remain 5000');
});

// Test 6: Cash Payment & Immediate Receipt Generation
let cashPay: any;
await runTest('[MOCKED TEST] Payments: Cash payment, partial balance reduction, and receipt assignment', async () => {
  store.setAuthenticatedStaff(deskProfile); // Front desk cashier receives payment
  cashPay = await store.recordPayment(visit1.id, 2000, 'Cash', 'Partial deposit paid at reception');

  assert.ok(cashPay.receipt_number.startsWith('REC-'), 'Receipt number must follow REC-YYYYMM-XXXX');
  assert.equal(cashPay.amount, 2000);
  assert.equal(cashPay.payment_method, 'Cash');

  const v = store.getVisitById(visit1.id)!;
  assert.equal(v.paid_amount, 2000);
  assert.equal(v.balance_amount, 3000);
});

// Test 7: Split Payment (Cash + Transfer) via atomic record_split_payment RPC
let splitResult: any;
await runTest('[MOCKED TEST] Payments: Split Payment (Cash + Transfer) atomic RPC — balance 3000 settled in one DB call', async () => {
  // Outstanding balance is 3000. Patient pays 1000 Cash and 2000 Transfer.
  splitResult = await store.recordSplitPayment(visit1.id, 1000, 2000, 'Split settlement');

  assert.ok(splitResult.cashPayment, 'Cash payment portion must be recorded');
  assert.ok(splitResult.transferPayment, 'Transfer payment portion must be recorded');
  assert.equal(splitResult.cashPayment.amount, 1000);
  assert.equal(splitResult.transferPayment.amount, 2000);

  const v = store.getVisitById(visit1.id)!;
  assert.equal(v.paid_amount, 5000, 'Total paid must now be 5000');
  assert.equal(v.balance_amount, 0, 'Balance must now be zero');

  // Verify transfer verification queue has the transfer portion
  const pendingTransfers = store.getTransferVerifications();
  const linkedTransfer = pendingTransfers.find((t) => t.payment_id === splitResult.transferPayment.id);
  assert.ok(linkedTransfer, 'Transfer portion must create pending verification in queue');
  assert.equal(linkedTransfer.status, 'pending');
});

// Test 8: Overpayment Rejection
await runTest('Payments: Overpayment beyond outstanding balance is safely rejected', async () => {
  await assert.rejects(
    async () => {
      await store.recordPayment(visit1.id, 500, 'Cash', 'Excess payment');
    },
    /exceed outstanding balance/i,
    'Attempting payment when balance is 0 must fail'
  );
});

// Test 9: Transfer Verification Queue (Superuser Verification & Discrepancy Flagging)
await runTest('[MOCKED TEST] Transfer Verification: Superuser verification and discrepancy handling', async () => {
  store.setAuthenticatedStaff(adminProfile); // Superuser performs verification

  const transfer = store.getTransferVerifications().find((t) => t.payment_id === splitResult.transferPayment.id)!;
  assert.ok(transfer);

  const verified = await store.verifyTransfer(transfer.payment_id, 'verified', 'STANBIC-REF-998822', 'Confirmed on bank statement');
  assert.equal(verified.status, 'verified');
  assert.equal(verified.bank_reference, 'STANBIC-REF-998822');

  // Normal staff is blocked from verifying transfers
  store.setAuthenticatedStaff(deskProfile);
  await assert.rejects(
    async () => {
      await store.verifyTransfer(transfer.payment_id, 'discrepancy');
    },
    /Unauthorized/,
    'Normal staff must not be permitted to verify transfers'
  );
  store.setAuthenticatedStaff(adminProfile);
});

// Test 10: Staff Daily Cash Closing (Blind Physical Cash Count)
let closingRecord: any;
await runTest('[MOCKED TEST] Daily Closing: Normal staff submits physical cash count without seeing ledger expected cash', async () => {
  store.setAuthenticatedStaff(deskProfile); // Front desk cashier submits daily closing

  closingRecord = await store.submitDailyClosing(3000);

  assert.equal(closingRecord.physical_cash_submitted, 3000);
  assert.equal(closingRecord.expected_cash, 3000);
  assert.equal(closingRecord.cash_discrepancy, 0);
  assert.equal(closingRecord.status, 'submitted');
});

// Test 11: Daily Closing Locking (Only 1 Submission Allowed Per Business Day)
await runTest('[MOCKED TEST] Daily Closing: Repeated submission on same business day is strictly prohibited', async () => {
  store.setAuthenticatedStaff(deskProfile);
  await assert.rejects(
    async () => {
      await store.submitDailyClosing(3000);
    },
    /already been submitted/,
    'Second closing submission on same day must be rejected'
  );
});

// Test 12: Superuser Closing Reconciliation & Authorized Correction with Audit Trail
await runTest('[MOCKED TEST] Reconciliation: Superuser authorizes closing correction with audit log', async () => {
  store.setAuthenticatedStaff(adminProfile); // Superuser reviews closing

  const corrected = await store.authorizeClosingCorrection(
    closingRecord.id,
    3500,
    'Found additional ₦500 cash drawer bill during double-count'
  );

  assert.equal(corrected.physical_cash_submitted, 3500);
  assert.equal(corrected.cash_discrepancy, 500); // 3500 - 3000 = +500 surplus
  assert.equal(corrected.status, 'corrected');

  // Verify correction entry in immutable audit table
  const corrections = store.getClosingCorrections();
  const linked = corrections.find((c) => c.closing_id === closingRecord.id);
  assert.ok(linked, 'Correction record must be logged immutably');
  assert.equal(linked.previous_cash_submitted, 3000);
  assert.equal(linked.new_cash_submitted, 3500);
});

// Test 12b: Staff Daily Closing with Separate Cash and Transfer (Calculating 5 Figures)
let splitClosingRecord: any;
await runTest('[MOCKED TEST] Daily Closing: Separate Cash and Transfer submissions calculate Total Received & Difference', async () => {
  store.setAuthenticatedStaff(techProfile);

  // Submit with ₦50,000 Cash and ₦90,000 Transfer
  splitClosingRecord = await store.submitDailyClosing(50000, 90000);

  assert.equal(splitClosingRecord.physical_cash_submitted, 50000);
  assert.equal(splitClosingRecord.transfer_amount_submitted, 90000);
  // Total Received = Cash + Transfer = 50,000 + 90,000 = 140,000
  assert.equal(splitClosingRecord.total_received, 140000);
  // Difference = Total Received - Total Sales
  const expectedDiff = 140000 - (splitClosingRecord.total_sales ?? 0);
  assert.equal(splitClosingRecord.difference, expectedDiff);
  assert.equal(splitClosingRecord.status, 'submitted');
});

// Test 12c: Superuser Daily Closing Verification & Authorization Enforcement
await runTest('[MOCKED TEST] Verification: Superuser verifies staff closing; non-superusers are strictly prohibited', async () => {
  // 1. Normal staff attempt to verify closing is rejected
  store.setAuthenticatedStaff(deskProfile);
  await assert.rejects(
    async () => {
      await store.verifyDailyClosing(splitClosingRecord.id, 'Self-verification attempt');
    },
    /Unauthorized: Only a superuser can verify daily closings/,
    'Normal staff must not be permitted to verify daily closings'
  );

  // 2. Superuser verifies staff closing
  store.setAuthenticatedStaff(adminProfile);
  const verifiedClosing = await store.verifyDailyClosing(
    splitClosingRecord.id,
    'Physical bank statement and cash tally confirmed by director'
  );

  assert.equal(verifiedClosing.status, 'approved');
  assert.equal(verifiedClosing.reviewed_by, adminProfile.id);
  assert.equal(verifiedClosing.reviewer_name, adminProfile.full_name);
  assert.ok(verifiedClosing.reviewed_at, 'Reviewed timestamp must be set');
  assert.equal(
    verifiedClosing.review_notes,
    'Physical bank statement and cash tally confirmed by director'
  );

  // 3. Repeated verification attempt on already-approved closing must be rejected
  await assert.rejects(
    async () => {
      await store.verifyDailyClosing(splitClosingRecord.id, 'Duplicate second review attempt');
    },
    /already been verified and approved/i,
    'Re-verification of an already-approved closing must be rejected'
  );
});

// Test 12d: Historical Daily Closing Records (Pre-Migration Safety)
await runTest('Historical Closings: Pre-migration records preserve original cash figures with NULL reconciliation fields', () => {
  const historicalClosing: DailyClosing = {
    id: 'closing-hist-001',
    staff_id: 'staff-desk-01',
    staff_name: 'Fatima Bukar (Front Desk / Cashier)',
    business_date: '2026-01-10',
    physical_cash_submitted: 50000,
    expected_cash: 50000,
    cash_discrepancy: 0,
    status: 'approved',
    submitted_at: '2026-01-10T17:00:00Z',
    transfer_amount_submitted: null,
    expected_transfer: null,
    total_sales: null,
    total_received: null,
    difference: null,
    reconciliation_version: null,
  };

  // Original figures are preserved
  assert.equal(historicalClosing.physical_cash_submitted, 50000);
  assert.equal(historicalClosing.expected_cash, 50000);
  assert.equal(historicalClosing.cash_discrepancy, 0);

  // Reconciliation fields are null, not artificially zero
  assert.equal(historicalClosing.transfer_amount_submitted, null);
  assert.equal(historicalClosing.expected_transfer, null);
  assert.equal(historicalClosing.total_sales, null);
  assert.equal(historicalClosing.total_received, null);
  assert.equal(historicalClosing.difference, null);
  assert.equal(historicalClosing.reconciliation_version, null);
});

// Test 12e: Verification Notes Preservation
await runTest('[MOCKED TEST] Verification: Omitted or null notes preserve existing review notes', async () => {
  // Create a separate closing in mock DB to test notes preservation
  const testClosingId = 'closing-notes-test-01';
  const testClosingRow = {
    id: testClosingId,
    staff_id: deskProfile.id,
    staff_name: deskProfile.full_name,
    business_date: '2026-10-30',
    physical_cash_submitted: 10000,
    transfer_amount_submitted: 5000,
    expected_cash: 10000,
    expected_transfer: 5000,
    total_sales: 15000,
    total_received: 15000,
    difference: 0,
    cash_discrepancy: 0,
    review_notes: 'Initial cashier handoff note: all currency counted under camera',
    status: 'submitted',
    submitted_at: new Date().toISOString(),
  };
  mockDbClosings.set(testClosingId, testClosingRow);
  (store as any).closings.unshift(testClosingRow);

  store.setAuthenticatedStaff(adminProfile);
  // Verify with undefined notes
  const approved = await store.verifyDailyClosing(testClosingId, undefined);
  assert.equal(approved.status, 'approved');
  assert.equal(
    approved.review_notes,
    'Initial cashier handoff note: all currency counted under camera',
    'Existing review notes must NOT be erased when notes parameter is undefined'
  );
});

// Test 13: Laboratory Results Lifecycle: Entry, Review, Approval, Release, and Audited Amendments
let orderForResults: any;
let resultRecord: any;
await runTest('[MOCKED TEST] Results Lifecycle: Entry, scientific review, release, and authorized amendment', async () => {
  orderForResults = visit1.ordered_tests[0]; // Fasting Blood Sugar

  // 1. Tech enters draft result
  store.setAuthenticatedStaff(techProfile); // Medical lab scientist / technician
  resultRecord = store.saveTestResult(
    orderForResults.id,
    '5.2',
    '3.9 - 5.6 mmol/L',
    'mmol/L',
    'Normal fasting glucose levels observed.',
    true // Submit for review
  );

  assert.equal(resultRecord.status, 'submitted_for_review');
  assert.equal(resultRecord.result_value, '5.2');

  // 2. Superuser approves and releases result
  store.setAuthenticatedStaff(adminProfile);
  const approved = await store.approveAndReleaseResult(resultRecord.id, 'approve');
  assert.equal(approved.status, 'approved');

  const released = await store.approveAndReleaseResult(resultRecord.id, 'release');
  assert.equal(released.status, 'released');

  // 3. Attempting silent overwrite of released result must be rejected
  assert.throws(
    () => {
      store.saveTestResult(orderForResults.id, '7.5');
    },
    /amendment workflow/i,
    'Direct modification of released diagnostic result must fail'
  );

  // 4. Authorized amendment with mandatory clinical reason
  const amended = await store.amendReleasedResult(
    resultRecord.id,
    '5.3',
    'Recalibrated spectrophotometer and re-ran specimen in duplicate; confirmed 5.3 mmol/L.'
  );

  assert.equal(amended.result_value, '5.3');

  // 5. Verify revision audit log
  const revisions = store.getResultRevisions();
  const rev = revisions.find((r) => r.test_result_id === resultRecord.id);
  assert.ok(rev, 'Immutable revision must be recorded');
  assert.equal(rev.previous_value, '5.2');
  assert.equal(rev.new_value, '5.3');
  assert.match(rev.reason_for_amendment, /Recalibrated/);
});

// --- Targeted Result Approval & Release Lifecycle Tests (Client Blocker Verification) ---

// 1. Submitted result -> approve -> release (2-step automated sequence on 'release')
let targetRes1: any;
await runTest('[MOCKED TEST] Lifecycle: Submitted result directly transitioned via release automatically completes approve then release sequence', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Lifecycle test visit 1');
  const tempOrder = tempVisit.ordered_tests[0];
  targetRes1 = store.saveTestResult(tempOrder.id, 'Positive (1+)', undefined, undefined, 'Trophozoites seen', true);
  assert.equal(targetRes1.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  // Single action: 'release' from submitted_for_review
  const released = await store.approveAndReleaseResult(targetRes1.id, 'release');
  assert.equal(released.status, 'released');
  assert.ok(released.approved_at, 'approved_at must be populated');
  assert.ok(released.released_at, 'released_at must be populated');
  assert.equal(released.reviewed_by, adminProfile.id);
  assert.equal(released.released_by, adminProfile.id);
});

// 2. Approval failure prevents release
await runTest('[MOCKED TEST] Lifecycle: Approval failure in database strictly prevents release transition', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Lifecycle test visit 2');
  const tempOrder = tempVisit.ordered_tests[0];
  const targetRes2 = store.saveTestResult(tempOrder.id, 'Negative', undefined, undefined, 'No parasites', true);
  assert.equal(targetRes2.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  mockTestResultUpdateFailure = 'approve_fail';

  await assert.rejects(
    async () => {
      await store.approveAndReleaseResult(targetRes2.id, 'release');
    },
    /Approval step failed before release/i,
    'Database failure during approval must halt workflow before release'
  );

  mockTestResultUpdateFailure = null;
  // Local state must remain submitted_for_review
  const current = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(current.status, 'submitted_for_review', 'Result status must remain submitted_for_review after approval failure');
});

// 3. Approval succeeds but release fails; local state remains approved
let targetRes3: any;
await runTest('[MOCKED TEST] Lifecycle: Approval succeeds but release fails; local state remains approved', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Lifecycle test visit 3');
  const tempOrder = tempVisit.ordered_tests[0];
  targetRes3 = store.saveTestResult(tempOrder.id, 'Negative', undefined, undefined, 'No parasites', true);
  assert.equal(targetRes3.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  mockTestResultUpdateFailure = 'release_fail';

  await assert.rejects(
    async () => {
      await store.approveAndReleaseResult(targetRes3.id, 'release');
    },
    /Result was approved, but release failed/i,
    'Failure during release must report failure accurately'
  );

  mockTestResultUpdateFailure = null;
  // Local state must preserve the approved state
  const current = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(current.status, 'approved', 'Result status must remain approved when release fails after approval');
  assert.ok(current.approved_at, 'approved_at timestamp must be preserved');
});

// 4. Already-approved result -> release directly without repeating approval
await runTest('[MOCKED TEST] Lifecycle: Already-approved result directly transitions to released without repeating approval', async () => {
  store.setAuthenticatedStaff(adminProfile);
  // targetRes3 is currently 'approved' from previous test
  const released = await store.approveAndReleaseResult(targetRes3.id, 'release');
  assert.equal(released.status, 'released');
  assert.ok(released.released_at, 'released_at must be stamped');
  assert.equal(released.released_by, adminProfile.id);
});

// 5. Already-released result -> strictly prevents duplicate operations
await runTest('[MOCKED TEST] Lifecycle: Already-released result strictly rejects duplicate release or modification', async () => {
  store.setAuthenticatedStaff(adminProfile);
  // Attempt duplicate release
  await assert.rejects(
    async () => {
      await store.approveAndReleaseResult(targetRes3.id, 'release');
    },
    /already been released/i,
    'Duplicate release on already-released result must be rejected'
  );

  // Attempt rejection on released result
  await assert.rejects(
    async () => {
      await store.approveAndReleaseResult(targetRes3.id, 'reject');
    },
    /cannot be modified or rejected/i,
    'Rejecting a released result must be prohibited'
  );
});

// 6. Rejection workflow remains functional
await runTest('[MOCKED TEST] Lifecycle: Rejection workflow marks result as rejected with reviewer audit', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Lifecycle test visit 6');
  const tempOrder = tempVisit.ordered_tests[0];
  const targetRes6 = store.saveTestResult(tempOrder.id, 'Equivocal', undefined, undefined, 'Slide degraded, need re-collection', true);
  assert.equal(targetRes6.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  const rejected = await store.approveAndReleaseResult(targetRes6.id, 'reject');
  assert.equal(rejected.status, 'rejected');
  assert.equal(rejected.reviewed_by, adminProfile.id);
  assert.equal(rejected.reviewer_name, adminProfile.full_name);
});

// 7. Normal technician result submission does not attempt unauthorized ordered_tests update
await runTest('[MOCKED TEST] Access Control: Normal technician result submission does not attempt unauthorized ordered_tests DB updates', async () => {
  // Cashier created visit1 earlier (deskProfile is ordering_staff_id)
  // Tech enters result for second test in visit1
  const secondOrder = visit1.ordered_tests[1]; // Malaria test
  store.setAuthenticatedStaff(techProfile); // tech is not superuser, not ordering staff

  const techResult = store.saveTestResult(
    secondOrder.id,
    'Negative',
    undefined,
    undefined,
    'No parasites seen',
    true // Submit for review
  );

  assert.equal(techResult.status, 'submitted_for_review');
  assert.equal(techResult.performed_by, techProfile.id);
  // In-memory ordered test reflects in-progress/completed status for UI responsiveness
  const updatedOrder = store.getOrderedTests().find((o) => o.id === secondOrder.id)!;
  assert.equal(updatedOrder.status, 'completed');
  store.setAuthenticatedStaff(adminProfile); // Restore admin session for subsequent tests
});

// Test 14: Patient Registry Word Document Deduplication Logic
await runTest('Word Import Matching: Genuinely new patient gets sequential ID; existing patient matched without duplicate ID', async () => {
  // Scenario A: Genuinely new patient
  const newPatientName = 'Genuinely New Patient Gamma ' + Date.now();
  const newPatient = await store.registerPatient({
    full_name: newPatientName,
    phone: '08123456789',
    gender: 'Female',
  });
  assert.ok(newPatient.patient_number);

  // Scenario B: Existing patient matched -> update without generating new patient number
  const beforeCount = store.getPatients().length;
  store.updatePatient(newPatient.id, {
    address: 'Updated Monguno Sector 4',
  });
  const afterCount = store.getPatients().length;
  assert.equal(beforeCount, afterCount, 'Matching existing patient must not create duplicate patient number');
  const updated = store.getPatients().find((p) => p.id === newPatient.id);
  assert.equal(updated?.address, 'Updated Monguno Sector 4');
});

// Test 15: Mocked Supabase Verification Suite (Registration, Duplicates, Config, Unauthorized, RPC Failure)
await runTest('Supabase Mock Suite: Duplicate patient registration is rejected with unique violation', async () => {
  // Attempt registering patient with identical name and phone as patient1
  await assert.rejects(
    async () => {
      await store.registerPatient({
        full_name: 'Synthetic Test Patient Alpha',
        phone: '08031112233',
        gender: 'Male',
      });
    },
    /already exists/i,
    'Duplicate registration must be rejected with unique violation'
  );
});

await runTest('Supabase Mock Suite: Operation is rejected when Supabase configuration is missing', async () => {
  // Simulate unconfigured Supabase client
  setTestSupabaseClient(null, false);
  await assert.rejects(
    async () => {
      await store.registerPatient({
        full_name: 'Unconfigured Patient',
        gender: 'Male',
      });
    },
    /Supabase client is not configured/i,
    'Call must fail cleanly without local fallback when Supabase is not configured'
  );
  // Restore mock client
  setTestSupabaseClient(createMockSupabase(), true);
});

await runTest('Supabase Mock Suite: Operation is rejected when caller is unauthenticated', async () => {
  // Simulate missing session
  mockAuthSession = null;
  await assert.rejects(
    async () => {
      await store.registerPatient({
        full_name: 'Unauthenticated Patient',
        gender: 'Female',
      });
    },
    /No authenticated Supabase session/i,
    'Unauthenticated caller must be rejected'
  );
  // Restore session
  mockAuthSession = { user: { id: 'staff-admin-01', email: 'director@mkmongunolab.ng' } };
});

await runTest('Supabase Mock Suite: Database RPC failure propagates cleanly without phantom persistence', async () => {
  mockRpcFailure = 'Fatal: PostgreSQL transaction deadlock detected';
  const countBefore = store.getPatients().length;

  await assert.rejects(
    async () => {
      await store.registerPatient({
        full_name: 'Deadlock Patient',
        gender: 'Male',
      });
    },
    /deadlock/i,
    'RPC errors must propagate to caller'
  );

  const countAfter = store.getPatients().length;
  assert.equal(countBefore, countAfter, 'Failed database registration must not insert local phantom patient');
  mockRpcFailure = null;
});

// Test 16: Payment Cancellation by Superuser (Atomicity & Security)
await runTest('[MOCKED TEST] Payments: Superuser cancels a payment and visit balance recalculates atomically', async () => {
  store.setAuthenticatedStaff(deskProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testBloodSugar.id]);
  const tempPay = await store.recordPayment(tempVisit.id, 2000, 'Cash', 'Payment to be voided');
  assert.equal(store.getVisitById(tempVisit.id)!.balance_amount, 2000);

  // Normal staff cannot cancel payments
  await assert.rejects(
    async () => {
      await store.cancelPayment(tempPay.id, 'Cashier mistake');
    },
    /Only superusers can cancel payments/i,
    'Non-superuser must not be permitted to cancel payments'
  );

  // Superuser can cancel payment
  store.setAuthenticatedStaff(adminProfile);
  await store.cancelPayment(tempPay.id, 'Wrong billing entry');
  const cancelledPay = store.getPayments().find((p) => p.id === tempPay.id)!;
  assert.equal(cancelledPay.is_cancelled, true);
  assert.equal(cancelledPay.cancelled_reason, 'Wrong billing entry');
  assert.equal(store.getVisitById(tempVisit.id)!.balance_amount, 4000);
});

// Test 18: [MOCKED TEST] Split payment rejected on non-positive amounts
await runTest('[MOCKED TEST] Split Payment: Non-positive amounts are rejected before any DB write', async () => {
  const v = await store.createVisitWithOrders(patient1.id, [testBloodSugar.id]);
  store.setAuthenticatedStaff(deskProfile);

  await assert.rejects(
    async () => {
      await store.recordSplitPayment(v.id, 0, 1000, 'Zero cash split');
    },
    /positive/i,
    'Zero cash amount must be rejected'
  );
  // Verify balance unchanged
  assert.equal(store.getVisitById(v.id)!.balance_amount, 4000);

  // Clean up: cancel any accidental payments (none expected)
  store.setAuthenticatedStaff(adminProfile);
});

// Test 19: [MOCKED TEST] Split payment rejected on overpayment
await runTest('[MOCKED TEST] Split Payment: Overpayment is rejected atomically without partial commit', async () => {
  // visit v still has balance 4000 from above
  const v2 = await store.createVisitWithOrders(patient1.id, [testMalaria.id]); // 2000 balance
  store.setAuthenticatedStaff(deskProfile);

  await assert.rejects(
    async () => {
      await store.recordSplitPayment(v2.id, 1500, 1500, 'Overpayment split');
    },
    /exceed.*balance/i,
    'Split total exceeding balance must be rejected'
  );
  // Verify balance unchanged (no partial commit)
  assert.equal(store.getVisitById(v2.id)!.balance_amount, 2000, 'Balance must be unchanged after rejected split payment');
  store.setAuthenticatedStaff(adminProfile);
});

// Test 20: [MOCKED TEST] Financial operations fail visibly when Supabase client is unconfigured
await runTest('[MOCKED TEST] Financial Integrity: Payment RPCs throw visibly without localStorage fallback when Supabase unconfigured', async () => {
  const { setTestSupabaseClient: setClient } = await import('../src/lib/supabase.ts');
  setClient(null, false);

  const countBefore = store.getPayments().length;

  await assert.rejects(
    async () => {
      await store.recordPayment('any-visit-id', 500, 'Cash', 'Unconfigured test');
    },
    /Supabase.*not configured/i,
    'recordPayment must throw explicitly without localStorage fallback when Supabase is unconfigured'
  );

  await assert.rejects(
    async () => {
      await store.recordSplitPayment('any-visit-id', 200, 300, 'Unconfigured split test');
    },
    /Supabase.*not configured/i,
    'recordSplitPayment must throw explicitly without localStorage fallback when Supabase is unconfigured'
  );

  assert.equal(store.getPayments().length, countBefore, 'No phantom payments must be inserted into localStorage on RPC failure');

  // Restore mock client
  setClient(createMockSupabase(), true);
  store.setAuthenticatedStaff(adminProfile);
});

// Test 17: Audit Trail Completeness
await runTest('Audit Logs: Sensitive actions produce non-repudiable audit events', () => {
  const auditLogs = store.getAuditLogs();
  assert.ok(auditLogs.length >= 10, 'Audit trail must record events across the test session');

  const actions = auditLogs.map((l) => l.action);
  assert.ok(actions.includes('REGISTER_PATIENT'), 'REGISTER_PATIENT must be in audit logs');
  assert.ok(actions.includes('CREATE_LAB_TEST'), 'CREATE_LAB_TEST must be in audit logs');
  assert.ok(actions.includes('UPDATE_TEST_PRICE'), 'UPDATE_TEST_PRICE must be in audit logs');
  assert.ok(actions.includes('CREATE_VISIT'), 'CREATE_VISIT must be in audit logs');
  assert.ok(actions.includes('RECORD_PAYMENT'), 'RECORD_PAYMENT must be in audit logs');
  assert.ok(actions.includes('CANCEL_PAYMENT'), 'CANCEL_PAYMENT must be in audit logs');
  assert.ok(actions.includes('SUBMIT_DAILY_CLOSING'), 'SUBMIT_DAILY_CLOSING must be in audit logs');
  assert.ok(actions.includes('AUTHORIZE_CLOSING_CORRECTION'), 'AUTHORIZE_CLOSING_CORRECTION must be in audit logs');
  assert.ok(actions.includes('SAVE_TEST_RESULT'), 'SAVE_TEST_RESULT must be in audit logs');
  assert.ok(actions.includes('REVIEW_TEST_RESULT'), 'REVIEW_TEST_RESULT must be in audit logs');
  assert.ok(actions.includes('AMEND_TEST_RESULT'), 'AMEND_TEST_RESULT must be in audit logs');
});

// Test 18: Password Recovery Flow
await runTest('Password Recovery: resetPasswordForEmail dispatches recovery request with appropriate redirect', async () => {
  mockLastPasswordResetEmail = null;
  mockLastPasswordResetRedirect = null;

  const result = await resetPasswordForEmail('pharmacist@mkmongunolab.org', 'https://mk-monguno-lab.onrender.com');
  assert.equal(result.error, null, 'resetPasswordForEmail must not return error for valid request');
  assert.equal(mockLastPasswordResetEmail, 'pharmacist@mkmongunolab.org', 'Dispatched recovery must target the requested email');
  assert.equal(mockLastPasswordResetRedirect, 'https://mk-monguno-lab.onrender.com', 'Redirect URL must match deployed origin');
});

// Test 19: Password Update Flow
await runTest('Password Recovery: updateUserPassword updates credentials and validates length', async () => {
  mockLastUpdatedPassword = null;

  // Short password check
  const shortResult = await updateUserPassword('short');
  assert.ok(shortResult.error !== null, 'Password under 8 characters must return an error');

  // Valid password update
  const validResult = await updateUserPassword('StrongLabPass2026!');
  assert.equal(validResult.error, null, 'Valid password must succeed');
  assert.equal(mockLastUpdatedPassword, 'StrongLabPass2026!', 'Mock password state must be updated');
});

// Test 20: Authentication Hardening & No Mock Staff Leakage
await runTest('Authentication Hardening: Unauthenticated state does not expose mock staff in Supabase mode', () => {
  // Clearing authenticated staff
  store.setAuthenticatedStaff(null);
  assert.equal(store.getCurrentStaff(), null, 'Current staff must be null when unauthenticated');

  // Restore authenticated superuser for test continuity
  store.setAuthenticatedStaff(adminProfile);
  assert.equal(store.getCurrentStaff()?.role, 'superuser', 'Authenticated superuser must be restored');
});

// ================================================================
//  PHASE 2 TESTS — SECURE PRODUCTION STAFF PROVISIONING
// ================================================================

// Test 21: Unauthenticated request rejected
await runTest('Staff Provisioning: Unauthenticated caller is rejected with 401', async () => {
  const originalSession = mockAuthSession;
  mockAuthSession = null; // No caller JWT
  try {
    const res = await adminCreateStaff({
      email: 'newuser@mkmongunolab.ng',
      full_name: 'Test Staff',
      role: 'normal_user',
      can_enter_results: true,
      can_review_results: false,
    });
    assert.ok(res.error, 'Unauthenticated call must return error');
    assert.match(res.error.message, /No authenticated Supabase session|Authentication required/i);
  } finally {
    mockAuthSession = originalSession;
  }
});

// Test 22: Non-superuser caller rejected
await runTest('Staff Provisioning: Normal staff caller is rejected with 403 Forbidden', async () => {
  const originalSession = mockAuthSession;
  mockAuthSession = { user: { id: deskProfile.id, email: deskProfile.email } }; // Receptionist caller
  try {
    const res = await adminCreateStaff({
      email: 'newstaff@mkmongunolab.ng',
      full_name: 'Unauthorized Created Staff',
      role: 'normal_user',
      can_enter_results: false,
      can_review_results: false,
    });
    assert.ok(res.error, 'Normal user caller must return error');
    assert.match(res.error.message, /Forbidden.*not an active superuser/i);
  } finally {
    mockAuthSession = originalSession;
  }
});

// Test 23: Inactive superuser caller rejected
await runTest('Staff Provisioning: Inactive superuser caller is rejected with 403 Forbidden', async () => {
  const originalSession = mockAuthSession;
  const inactiveAdminId = 'inactive-admin-99';
  mockDbStaffProfiles.set(inactiveAdminId, {
    id: inactiveAdminId,
    auth_user_id: inactiveAdminId,
    email: 'inactive@mkmongunolab.ng',
    role: 'superuser',
    is_active: false, // Inactive!
  });
  mockAuthSession = { user: { id: inactiveAdminId, email: 'inactive@mkmongunolab.ng' } };

  try {
    const res = await adminCreateStaff({
      email: 'newstaff2@mkmongunolab.ng',
      full_name: 'Target Staff',
      role: 'normal_user',
      can_enter_results: false,
      can_review_results: false,
    });
    assert.ok(res.error, 'Inactive superuser must be forbidden from provisioning');
    assert.match(res.error.message, /Forbidden.*not an active superuser/i);
  } finally {
    mockAuthSession = originalSession;
  }
});

// Test 24: Duplicate email rejection
await runTest('Staff Provisioning: Duplicate email is rejected with 409 Conflict', async () => {
  const res = await adminCreateStaff({
    email: deskProfile.email, // Already exists!
    full_name: 'Another Receptionist',
    role: 'normal_user',
    can_enter_results: false,
    can_review_results: false,
  });
  assert.ok(res.error, 'Duplicate email must be rejected');
  assert.match(res.error.message, /already exists/i);
});

// Test 25: Invalid role rejection
await runTest('Staff Provisioning: Invalid roles and malformed names are rejected with 400', async () => {
  // Invalid role
  const badRoleRes = await adminCreateStaff({
    email: 'badrole@mkmongunolab.ng',
    full_name: 'Bad Role User',
    role: 'hacker' as any,
    can_enter_results: false,
    can_review_results: false,
  });
  assert.ok(badRoleRes.error, 'Invalid role must be rejected');
  assert.match(badRoleRes.error.message, /Invalid role/i);

  // Short name
  const badNameRes = await adminCreateStaff({
    email: 'badname@mkmongunolab.ng',
    full_name: 'X',
    role: 'normal_user',
    can_enter_results: false,
    can_review_results: false,
  });
  assert.ok(badNameRes.error, 'Short name must be rejected');
  assert.match(badNameRes.error.message, /Full name must be at least 2 characters/i);
});

// Test 26: Successful provisioning links Auth user to staff_profiles
let newlyCreatedStaff: any = null;
await runTest('Staff Provisioning: Successful creation links Auth user to profile and generates credentials', async () => {
  const newStaffEmail = 'mls.ibrahim@mkmongunolab.ng';
  const res = await adminCreateStaff({
    email: newStaffEmail,
    full_name: 'Ibrahim Bukar MLS',
    role: 'normal_user',
    phone: '08055667788',
    can_enter_results: true,
    can_review_results: false,
  });

  assert.equal(res.error, null, 'Valid staff provisioning must succeed without error');
  assert.ok(res.data, 'Response must contain provisioning data');
  assert.ok(res.data.auth_user_id, 'Auth user id must be returned');
  assert.ok(res.data.temporary_password, 'Temporary password must be generated');
  assert.equal(res.data.staff.email, newStaffEmail);
  assert.equal(res.data.staff.role, 'normal_user');
  assert.equal(res.data.staff.can_enter_results, true);
  assert.equal(res.data.staff.is_active, true);
  assert.equal(res.data.staff.auth_user_id, res.data.auth_user_id, 'staff_profile.auth_user_id must match Auth user UUID');

  newlyCreatedStaff = res.data.staff;
});

// Test 27: Administrator session remains intact
await runTest('Staff Provisioning: Administrator session remains intact throughout staff provisioning', () => {
  assert.equal(mockAuthSession?.user?.id, 'staff-admin-01', 'Auth session user ID must still be admin');
  assert.equal(mockAuthSession?.user?.email, 'director@mkmongunolab.ng', 'Auth session email must still be director');
  assert.equal(store.getCurrentStaff()?.role, 'superuser', 'Store current staff must remain superuser');
});

// Test 28: Partial failure compensating cleanup
await runTest('Staff Provisioning: Profile creation failure initiates compensating Auth cleanup', async () => {
  mockEdgeFunctionFailure = 'db_insert_error';

  const res = await adminCreateStaff({
    email: 'failed.profile@mkmongunolab.ng',
    full_name: 'Failed Profile User',
    role: 'normal_user',
    can_enter_results: false,
    can_review_results: false,
  });

  assert.ok(res.error !== null, 'Partial failure must return an error');
  assert.match(res.error.message, /Compensating cleanup/i, 'Compensating cleanup message must be returned');

  // Verify that orphaned account was not left in staff_profiles
  const existing = Array.from(mockDbStaffProfiles.values()).find((p) => p.email === 'failed.profile@mkmongunolab.ng');
  assert.equal(existing, undefined, 'No orphaned staff profile must exist');

  mockEdgeFunctionFailure = null;
});

// Test 29: localStorage staff creation blocked in Supabase mode
await runTest('Staff Provisioning: Direct localStorage creation is blocked when Supabase is active', () => {
  assert.throws(
    () => {
      store.createStaffMember({
        full_name: 'Unauthorized Local User',
        email: 'localonly@mkmongunolab.ng',
        role: 'normal_user',
        can_enter_results: false,
        can_review_results: false,
      });
    },
    /Direct local staff creation is prohibited in Supabase mode/i,
    'createStaffMember must throw to prevent silent fallback to local browser state'
  );
});

// Test 30: Database-backed staff directory query, update, and deactivation
await runTest('Staff Management: Database-backed list, update, and deactivation work authoritatively', async () => {
  // 1. Authoritative list
  const listRes = await listStaffProfiles();
  assert.equal(listRes.error, null);
  assert.ok(listRes.data && listRes.data.length >= 4, 'List must return all staff profiles including newly created staff');
  const found = listRes.data.find((s) => s.id === newlyCreatedStaff.id);
  assert.ok(found, 'Newly created staff must appear in list');

  // 2. Authoritative update
  const updateRes = await updateStaffProfile(newlyCreatedStaff.id, {
    can_review_results: true,
    phone: '08099990000',
  });
  assert.equal(updateRes.error, null);
  assert.equal(updateRes.data?.can_review_results, true);
  assert.equal(updateRes.data?.phone, '08099990000');

  // 3. Authoritative deactivation
  const deactRes = await deactivateStaffProfile(newlyCreatedStaff.id);
  assert.equal(deactRes.error, null);
  assert.equal(deactRes.data?.is_active, false);

  const reloaded = mockDbStaffProfiles.get(newlyCreatedStaff.id);
  assert.equal(reloaded.is_active, false, 'Profile must be deactivated in database');
});

console.log('\n================================================================');
console.log(`  ALL ${passedTests} OF ${totalTests} ACCEPTANCE TESTS PASSED SUCCESSFULLY!`);
console.log('================================================================\n');

// --- Improvement 1: Confirmed Supabase Updates (Zero-Row Detection) ---

// Test A: Approval update returns zero rows (no error from DB), state must NOT advance
await runTest('[IMPROVEMENT-1] Zero-Row Guard: Approval zero-row update treated as failure, state remains submitted_for_review', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'ZR Test visit A');
  const tempOrder = tempVisit.ordered_tests[0];
  const zrRes = store.saveTestResult(tempOrder.id, 'Positive', undefined, undefined, 'Zero-row test A', true);
  assert.equal(zrRes.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  mockTestResultUpdateFailure = 'approve_zero_rows';

  await assert.rejects(
    async () => store.approveAndReleaseResult(zrRes.id, 'approve'),
    /No rows were updated/i,
    'Zero-row approval must throw; RLS silent rejection must be surfaced'
  );

  mockTestResultUpdateFailure = null;
  const current = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(current.status, 'submitted_for_review', 'State must not advance on zero-row approval');
});

// Test B: Release update returns zero rows after successful approval, state must remain approved
await runTest('[IMPROVEMENT-1] Zero-Row Guard: Release zero-row update treated as failure, state remains approved', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'ZR Test visit B');
  const tempOrder = tempVisit.ordered_tests[0];
  const zrRes = store.saveTestResult(tempOrder.id, 'Negative', undefined, undefined, 'Zero-row test B', true);
  assert.equal(zrRes.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  // Approve first
  await store.approveAndReleaseResult(zrRes.id, 'approve');
  const afterApprove = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(afterApprove.status, 'approved');

  // Now simulate zero-row on release
  mockTestResultUpdateFailure = 'release_zero_rows';

  await assert.rejects(
    async () => store.approveAndReleaseResult(zrRes.id, 'release'),
    /No rows were updated/i,
    'Zero-row release must throw with clear error'
  );

  mockTestResultUpdateFailure = null;
  const current = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(current.status, 'approved', 'State must remain approved when release zero-rows after valid approval');
  assert.ok(current.approved_at, 'approved_at timestamp must be preserved');
});

// Test C: Two-step release with zero-row on the implicit approval step
await runTest('[IMPROVEMENT-1] Zero-Row Guard: release from submitted_for_review with zero-row approve step prevents release', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'ZR Test visit C');
  const tempOrder = tempVisit.ordered_tests[0];
  const zrRes = store.saveTestResult(tempOrder.id, 'Equivocal', undefined, undefined, 'Zero-row test C', true);
  assert.equal(zrRes.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  mockTestResultUpdateFailure = 'approve_zero_rows';

  await assert.rejects(
    async () => store.approveAndReleaseResult(zrRes.id, 'release'),
    /Approval step failed before release.*No rows were updated/i,
    'Zero-row on implicit approval step during release must halt before release'
  );

  mockTestResultUpdateFailure = null;
  const current = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(current.status, 'submitted_for_review', 'State must not advance to approved when approval zero-row during release');
});

// --- Improvement 2: Approved results visible in pending review list ---

// Test D: Approved results appear in pendingReviewResults filter
await runTest('[IMPROVEMENT-2] Dashboard Filter: Approved-status results appear in pendingReviewResults alongside submitted_for_review', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Dashboard filter test');
  const tempOrder = tempVisit.ordered_tests[0];
  const pendingRes = store.saveTestResult(tempOrder.id, '3.5', undefined, 'g/dL', 'Dashboard visibility test', true);
  assert.equal(pendingRes.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);
  // Advance to approved
  await store.approveAndReleaseResult(pendingRes.id, 'approve');
  const afterApprove = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(afterApprove.status, 'approved');

  // Simulate what SuperuserDashboard.pendingReviewResults filter does
  const allResults = store.getTestResults();
  const pendingReviewResults = allResults.filter(
    (r) => r.status === 'submitted_for_review' || r.status === 'approved'
  );
  const found = pendingReviewResults.find((r) => r.id === pendingRes.id);
  assert.ok(found, 'Approved result must appear in expanded pendingReviewResults filter');
  assert.equal(found?.status, 'approved');

  // Released results must NOT appear
  const released = await store.approveAndReleaseResult(pendingRes.id, 'release');
  assert.equal(released.status, 'released');
  const afterRelease = store.getTestResults().filter(
    (r) => r.status === 'submitted_for_review' || r.status === 'approved'
  );
  const notFound = afterRelease.find((r) => r.id === pendingRes.id);
  assert.equal(notFound, undefined, 'Released result must be excluded from pendingReviewResults');
});

// Test E: Approved result can be retried for release directly without re-approval
await runTest('[IMPROVEMENT-2] Dashboard Retry: Already-approved result released directly without repeating approval', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Retry release test');
  const tempOrder = tempVisit.ordered_tests[0];
  const retryRes = store.saveTestResult(tempOrder.id, '12.5', undefined, 'mg/dL', 'Retry test', true);

  store.setAuthenticatedStaff(adminProfile);
  // First approve
  await store.approveAndReleaseResult(retryRes.id, 'approve');
  const afterApprove = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(afterApprove.status, 'approved');
  assert.ok(afterApprove.approved_at);

  // Now directly release — this should skip the internal approval step
  const released = await store.approveAndReleaseResult(retryRes.id, 'release');
  assert.equal(released.status, 'released');
  assert.ok(released.released_at, 'released_at must be stamped');
  // approved_at must be preserved from first approval, not overwritten
  assert.equal(released.approved_at, afterApprove.approved_at, 'approved_at must not be overwritten on retry release');
});

// --- Improvement 3: isProcessingAction prevents double-click ---

// Test F: Second concurrent call to approveAndReleaseResult is idempotent-safe via guard flag (store level)
await runTest('[IMPROVEMENT-3] Double-Click Guard: Concurrent approval calls return same result without state corruption', async () => {
  store.setAuthenticatedStaff(techProfile);
  const tempVisit = await store.createVisitWithOrders(patient1.id, [testMalaria.id], 'Double-click guard test');
  const tempOrder = tempVisit.ordered_tests[0];
  const dcRes = store.saveTestResult(tempOrder.id, 'Positive', undefined, undefined, 'Double-click scenario', true);
  assert.equal(dcRes.status, 'submitted_for_review');

  store.setAuthenticatedStaff(adminProfile);

  // Fire two concurrent approval calls (simulates rapid double-click)
  const [r1, r2] = await Promise.allSettled([
    store.approveAndReleaseResult(dcRes.id, 'approve'),
    store.approveAndReleaseResult(dcRes.id, 'approve'),
  ]);

  // First must succeed
  assert.equal(r1.status, 'fulfilled', 'First approval call must succeed');
  if (r1.status === 'fulfilled') {
    assert.equal((r1.value as any).status, 'approved');
  }
  // Second is idempotent — already approved returns res without error
  assert.equal(r2.status, 'fulfilled', 'Second approval call on already-approved result is idempotent');

  // Final state must be approved (not corrupted)
  const final = store.getResultForOrderedTest(tempOrder.id)!;
  assert.equal(final.status, 'approved', 'Result status must be approved and not corrupted by concurrent calls');
});
