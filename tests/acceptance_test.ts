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

// 2. In-Memory Mock Supabase Database & Client
const mockDbPatients = new Map<string, any>();
const mockDbVisits = new Map<string, any>();
const mockDbOrderedTests = new Map<string, any>();
const mockDbPayments = new Map<string, any>();
const mockDbTransfers = new Map<string, any>();
const mockDbClosings = new Map<string, any>();
const mockDbResults = new Map<string, any>();
let mockNextPatientSeq = 1001;
let mockNextVisitSeq = 5001;
let mockAuthSession: any = { user: { id: 'staff-admin-01', email: 'director@mkmongunolab.ng' } };
let mockRpcFailure: string | null = null;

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
      const businessDate = args?.p_business_date || new Date().toISOString().split('T')[0];
      // Check duplicate
      for (const c of mockDbClosings.values()) {
        if ((c as any).staff_id === staffId && (c as any).business_date === businessDate) {
          return { data: null, error: { message: `A daily closing for staff ${staffId} on ${businessDate} already exists.`, code: '23505' } };
        }
      }
      // Compute expected cash from mock payments
      const expectedCash = Array.from(mockDbPayments.values())
        .filter((p: any) => p.receiving_staff_id === staffId && p.business_date === businessDate && p.payment_method === 'Cash' && !p.is_cancelled)
        .reduce((s: number, p: any) => s + p.amount, 0);
      const closingRow = {
        id: closingId, staff_id: staffId, staff_name: 'Staff',
        business_date: businessDate, physical_cash_submitted: physicalCash,
        expected_cash: expectedCash, cash_discrepancy: physicalCash - expectedCash,
        status: 'submitted', submitted_at: new Date().toISOString(),
      };
      mockDbClosings.set(closingId, closingRow);
      return { data: closingId, error: null };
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
        patient_id: visitRow.patient_id, amount: transferAmount, payment_method: 'Transfer',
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
  from: (table: string) => ({
    select: (_cols?: string) => ({
      eq: (col: string, val: any) => {
        const chain = {
          single: async () => {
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
          then: (resolve: any) => resolve({ data: [], error: null }),
        }),
      }),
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
  calculateCashDiscrepancy,
} from '../src/lib/calculations.ts';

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
const adminProfile = { id: 'staff-admin-01', email: 'director@mkmongunolab.ng', full_name: 'Dr. M. K. Monguno (Director)', role: 'superuser' as const, is_active: true, can_enter_results: true, can_review_results: true, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };
const deskProfile = { id: 'staff-desk-01', email: 'reception@mkmongunolab.org', full_name: 'Fatima Bukar (Front Desk / Cashier)', role: 'normal_user' as const, is_active: true, can_enter_results: false, can_review_results: false, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };
const techProfile = { id: 'staff-tech-01', email: 'lab@mkmongunolab.org', full_name: 'Ibrahim Modu (Lab Technician)', role: 'normal_user' as const, is_active: true, can_enter_results: true, can_review_results: false, phone: '', created_at: new Date().toISOString(), updated_at: new Date().toISOString() };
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
  const approved = store.approveAndReleaseResult(resultRecord.id, 'approve');
  assert.equal(approved.status, 'approved');

  const released = store.approveAndReleaseResult(resultRecord.id, 'release');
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

console.log('\n================================================================');
console.log(`  ALL ${passedTests} OF ${totalTests} ACCEPTANCE TESTS PASSED SUCCESSFULLY!`);
console.log('================================================================\n');
