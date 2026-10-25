import type {
  StaffProfile,
  LabSettings,
  Patient,
  PatientVisit,
  LabTest,
  TestPriceHistory,
  OrderedTest,
  Payment,
  TransferVerification,
  DailyClosing,
  ClosingCorrection,
  TestResult,
  ResultRevision,
  AuditLog,
  ImportBatch,
} from '../types';
import {
  sumMoney,
  subtractMoney,
  calculateExpectedCash,
  calculateCashDiscrepancy,
  getBusinessDate,
} from './calculations';

// Local storage keys
const STORAGE_KEYS = {
  STAFF: 'mk_lab_staff',
  CURRENT_USER: 'mk_lab_current_user',
  SETTINGS: 'mk_lab_settings',
  PATIENTS: 'mk_lab_patients',
  VISITS: 'mk_lab_visits',
  TESTS: 'mk_lab_tests',
  PRICE_HISTORY: 'mk_lab_price_history',
  ORDERED_TESTS: 'mk_lab_ordered_tests',
  PAYMENTS: 'mk_lab_payments',
  TRANSFERS: 'mk_lab_transfers',
  CLOSINGS: 'mk_lab_closings',
  CLOSING_CORRECTIONS: 'mk_lab_closing_corrections',
  RESULTS: 'mk_lab_results',
  RESULT_REVISIONS: 'mk_lab_result_revisions',
  AUDIT_LOGS: 'mk_lab_audit_logs',
  IMPORT_BATCHES: 'mk_lab_import_batches',
};

// Initial default settings
const defaultSettings: LabSettings = {
  id: 'default',
  lab_name: 'MK MONGUNO DIAGNOSTIC LABORATORY',
  lab_tagline: 'Precision Diagnostics & Clinical Pathology Services',
  lab_address: 'Medical Centre Complex, Diagnostic Wing, Monguno',
  lab_phone: '+234 803 000 1234',
  lab_email: 'clinical@mkmongunolab.org',
  patient_number_prefix: 'MKM',
  patient_number_format: '{PREFIX}-{YYYY}-{SEQ}',
  next_patient_seq: 1001,
  currency_code: 'NGN',
  currency_symbol: '₦',
  business_day_cutoff_hour: 0,
  created_at: new Date().toISOString(),
  updated_at: new Date().toISOString(),
};

// Initial default superuser for system bootstrap
const defaultStaff: StaffProfile[] = [
  {
    id: 'staff-admin-01',
    email: 'admin@mkmongunolab.org',
    full_name: 'Dr. M. K. Monguno (Director)',
    role: 'superuser',
    is_active: true,
    can_enter_results: true,
    can_review_results: true,
    phone: '+234 803 111 2233',
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  },
  {
    id: 'staff-desk-01',
    email: 'reception@mkmongunolab.org',
    full_name: 'Fatima Bukar (Front Desk / Cashier)',
    role: 'normal_user',
    is_active: true,
    can_enter_results: false,
    can_review_results: false,
    phone: '+234 803 222 3344',
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  },
  {
    id: 'staff-tech-01',
    email: 'labtech@mkmongunolab.org',
    full_name: 'Ibrahim Ali (Medical Laboratory Scientist)',
    role: 'normal_user',
    is_active: true,
    can_enter_results: true,
    can_review_results: false,
    phone: '+234 803 333 4455',
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  },
];

class Store {
  private staff: StaffProfile[] = [];
  private currentStaff: StaffProfile | null = null;
  private settings: LabSettings = defaultSettings;
  private patients: Patient[] = [];
  private visits: PatientVisit[] = [];
  private tests: LabTest[] = [];
  private priceHistory: TestPriceHistory[] = [];
  private orderedTests: OrderedTest[] = [];
  private payments: Payment[] = [];
  private transfers: TransferVerification[] = [];
  private closings: DailyClosing[] = [];
  private closingCorrections: ClosingCorrection[] = [];
  private results: TestResult[] = [];
  private resultRevisions: ResultRevision[] = [];
  private auditLogs: AuditLog[] = [];
  private importBatches: ImportBatch[] = [];
  private listeners: Array<() => void> = [];

  constructor() {
    this.loadFromStorage();
  }

  private loadFromStorage() {
    try {
      this.staff = this.getItem(STORAGE_KEYS.STAFF, defaultStaff);
      this.settings = this.getItem(STORAGE_KEYS.SETTINGS, defaultSettings);
      this.currentStaff = this.getItem(STORAGE_KEYS.CURRENT_USER, this.staff[0] || null);
      this.patients = this.getItem(STORAGE_KEYS.PATIENTS, []);
      this.visits = this.getItem(STORAGE_KEYS.VISITS, []);
      this.tests = this.getItem(STORAGE_KEYS.TESTS, []);
      this.priceHistory = this.getItem(STORAGE_KEYS.PRICE_HISTORY, []);
      this.orderedTests = this.getItem(STORAGE_KEYS.ORDERED_TESTS, []);
      this.payments = this.getItem(STORAGE_KEYS.PAYMENTS, []);
      this.transfers = this.getItem(STORAGE_KEYS.TRANSFERS, []);
      this.closings = this.getItem(STORAGE_KEYS.CLOSINGS, []);
      this.closingCorrections = this.getItem(STORAGE_KEYS.CLOSING_CORRECTIONS, []);
      this.results = this.getItem(STORAGE_KEYS.RESULTS, []);
      this.resultRevisions = this.getItem(STORAGE_KEYS.RESULT_REVISIONS, []);
      this.auditLogs = this.getItem(STORAGE_KEYS.AUDIT_LOGS, []);
      this.importBatches = this.getItem(STORAGE_KEYS.IMPORT_BATCHES, []);
    } catch (e) {
      console.error('Failed to load store from local storage', e);
    }
  }

  private getItem<T>(key: string, fallback: T): T {
    try {
      const data = localStorage.getItem(key);
      return data ? JSON.parse(data) : fallback;
    } catch {
      return fallback;
    }
  }

  private setItem<T>(key: string, data: T) {
    try {
      localStorage.setItem(key, JSON.stringify(data));
    } catch (e) {
      console.error(`Failed to set item for key ${key}`, e);
    }
  }

  public subscribe(listener: () => void): () => void {
    this.listeners.push(listener);
    return () => {
      this.listeners = this.listeners.filter((l) => l !== listener);
    };
  }

  private notify() {
    this.listeners.forEach((listener) => listener());
  }

  // --- Audit Logging ---
  public logAudit(
    action: string,
    entityType: string,
    entityId?: string,
    oldValues?: Record<string, unknown>,
    newValues?: Record<string, unknown>
  ) {
    const entry: AuditLog = {
      id: 'audit-' + Date.now() + '-' + Math.random().toString(36).substring(2, 7),
      action,
      entity_type: entityType,
      entity_id: entityId,
      staff_id: this.currentStaff?.id,
      staff_name: this.currentStaff?.full_name,
      old_values: oldValues,
      new_values: newValues,
      ip_address: '127.0.0.1 (Session Client)',
      created_at: new Date().toISOString(),
    };
    this.auditLogs.unshift(entry);
    this.setItem(STORAGE_KEYS.AUDIT_LOGS, this.auditLogs);
    this.notify();
  }

  // --- Authentication & Staff Management ---
  public getCurrentStaff(): StaffProfile | null {
    return this.currentStaff;
  }

  public setCurrentStaff(staffId: string) {
    const target = this.staff.find((s) => s.id === staffId);
    if (target && target.is_active) {
      this.currentStaff = target;
      this.setItem(STORAGE_KEYS.CURRENT_USER, target);
      this.logAudit('AUTH_SWITCH_USER', 'staff_profiles', staffId, undefined, {
        email: target.email,
        role: target.role,
      });
      this.notify();
    }
  }

  public getStaffMembers(): StaffProfile[] {
    return [...this.staff];
  }

  public createStaffMember(data: Omit<StaffProfile, 'id' | 'created_at' | 'updated_at'>): StaffProfile {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only a superuser can create staff accounts.');
    }
    const existing = this.staff.find((s) => s.email.toLowerCase() === data.email.toLowerCase());
    if (existing) {
      throw new Error(`Staff with email ${data.email} already exists.`);
    }

    const newStaff: StaffProfile = {
      ...data,
      id: 'staff-' + Date.now(),
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };

    this.staff.push(newStaff);
    this.setItem(STORAGE_KEYS.STAFF, this.staff);
    this.logAudit('CREATE_STAFF_ACCOUNT', 'staff_profiles', newStaff.id, undefined, newStaff as unknown as Record<string, unknown>);
    this.notify();
    return newStaff;
  }

  public updateStaffMember(id: string, updates: Partial<StaffProfile>): StaffProfile {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only a superuser can update staff accounts.');
    }
    const idx = this.staff.findIndex((s) => s.id === id);
    if (idx === -1) throw new Error('Staff member not found.');

    const old = { ...this.staff[idx] };
    const updated: StaffProfile = {
      ...old,
      ...updates,
      updated_at: new Date().toISOString(),
    };

    this.staff[idx] = updated;
    this.setItem(STORAGE_KEYS.STAFF, this.staff);
    if (this.currentStaff?.id === id) {
      this.currentStaff = updated;
      this.setItem(STORAGE_KEYS.CURRENT_USER, updated);
    }
    this.logAudit('UPDATE_STAFF_ACCOUNT', 'staff_profiles', id, old as unknown as Record<string, unknown>, updates as unknown as Record<string, unknown>);
    this.notify();
    return updated;
  }

  public deactivateStaffMember(id: string, reason = 'Deactivated by Administrator'): void {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only a superuser can deactivate staff accounts.');
    }
    if (this.currentStaff.id === id) {
      throw new Error('Cannot deactivate your own active superuser account.');
    }
    this.updateStaffMember(id, { is_active: false });
    this.logAudit('DEACTIVATE_STAFF_ACCOUNT', 'staff_profiles', id, undefined, { reason });
  }

  // --- Settings ---
  public getSettings(): LabSettings {
    return { ...this.settings };
  }

  public updateSettings(updates: Partial<LabSettings>): LabSettings {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only a superuser can update laboratory settings.');
    }
    const old = { ...this.settings };
    this.settings = {
      ...this.settings,
      ...updates,
      updated_at: new Date().toISOString(),
    };
    this.setItem(STORAGE_KEYS.SETTINGS, this.settings);
    this.logAudit('UPDATE_SETTINGS', 'lab_settings', 'default', old as unknown as Record<string, unknown>, updates as unknown as Record<string, unknown>);
    this.notify();
    return this.settings;
  }

  // --- Patient Number Generator ---
  public generateNextPatientNumber(): string {
    const year = new Date().getFullYear();
    const seq = this.settings.next_patient_seq;
    const prefix = this.settings.patient_number_prefix;
    const format = this.settings.patient_number_format || '{PREFIX}-{YYYY}-{SEQ}';

    const formatted = format
      .replace('{PREFIX}', prefix)
      .replace('{YYYY}', String(year))
      .replace('{SEQ}', String(seq).padStart(4, '0'));

    // Increment sequence atomically
    this.settings.next_patient_seq += 1;
    this.setItem(STORAGE_KEYS.SETTINGS, this.settings);
    return formatted;
  }

  // --- Patients Management ---
  public getPatients(): Patient[] {
    return [...this.patients];
  }

  public findPatientById(id: string): Patient | undefined {
    return this.patients.find((p) => p.id === id);
  }

  public searchPatients(query: string): Patient[] {
    const q = query.trim().toLowerCase();
    if (!q) return [...this.patients];
    return this.patients.filter(
      (p) =>
        p.patient_number.toLowerCase().includes(q) ||
        p.full_name.toLowerCase().includes(q) ||
        (p.phone && p.phone.toLowerCase().includes(q))
    );
  }

  public checkDuplicatePatients(phone?: string, fullName?: string): {
    exactMatch?: Patient;
    ambiguousMatches: Patient[];
  } {
    const normPhone = phone ? phone.replace(/\D/g, '') : '';
    const normName = fullName ? fullName.trim().toLowerCase() : '';

    let exactMatch: Patient | undefined;
    const ambiguousMatches: Patient[] = [];

    for (const p of this.patients) {
      const pPhone = p.phone ? p.phone.replace(/\D/g, '') : '';
      const pName = p.full_name.trim().toLowerCase();

      // Reliable exact match: identical non-empty phone and identical name
      if (normPhone && pPhone && normPhone.length >= 7 && normPhone === pPhone && normName === pName) {
        exactMatch = p;
        break;
      }

      // Ambiguous candidate match: same phone but different/partial name, or exact same name with different phone
      if (
        (normPhone && pPhone && normPhone.length >= 7 && normPhone === pPhone) ||
        (normName.length > 5 && (normName === pName || (pName.includes(normName) && normName.split(' ').length > 1)))
      ) {
        ambiguousMatches.push(p);
      }
    }

    return { exactMatch, ambiguousMatches };
  }

  public registerPatient(data: Omit<Patient, 'id' | 'patient_number' | 'created_at' | 'updated_at'>): Patient {
    const patientNumber = this.generateNextPatientNumber();
    const newPatient: Patient = {
      ...data,
      id: 'pat-' + Date.now() + '-' + Math.random().toString(36).substring(2, 6),
      patient_number: patientNumber,
      created_by: this.currentStaff?.id,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };

    this.patients.unshift(newPatient);
    this.setItem(STORAGE_KEYS.PATIENTS, this.patients);
    this.logAudit('REGISTER_PATIENT', 'patients', newPatient.id, undefined, {
      patient_number: patientNumber,
      full_name: newPatient.full_name,
    });
    this.notify();
    return newPatient;
  }

  public updatePatient(id: string, updates: Partial<Patient>): Patient {
    const idx = this.patients.findIndex((p) => p.id === id);
    if (idx === -1) throw new Error('Patient not found.');

    const old = { ...this.patients[idx] };
    // Prevent changing permanent patient number
    delete updates.patient_number;
    delete updates.id;

    const updated: Patient = {
      ...old,
      ...updates,
      updated_at: new Date().toISOString(),
    };

    this.patients[idx] = updated;
    this.setItem(STORAGE_KEYS.PATIENTS, this.patients);
    this.logAudit('UPDATE_PATIENT', 'patients', id, old as unknown as Record<string, unknown>, updates as unknown as Record<string, unknown>);
    this.notify();
    return updated;
  }

  // --- Laboratory Test Catalogue ---
  public getLabTests(includeInactive = false): LabTest[] {
    if (includeInactive || this.currentStaff?.role === 'superuser') {
      return [...this.tests];
    }
    return this.tests.filter((t) => t.is_active);
  }

  public createLabTest(data: Omit<LabTest, 'id' | 'created_at' | 'updated_at'>): LabTest {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only superusers can create test catalogue items.');
    }
    const code = data.code.trim().toUpperCase();
    if (this.tests.some((t) => t.code === code)) {
      throw new Error(`Test with code ${code} already exists.`);
    }

    const newTest: LabTest = {
      ...data,
      code,
      id: 'test-' + Date.now(),
      current_price: Number(data.current_price) || 0,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };

    this.tests.push(newTest);
    this.setItem(STORAGE_KEYS.TESTS, this.tests);
    this.logAudit('CREATE_LAB_TEST', 'lab_tests', newTest.id, undefined, newTest as unknown as Record<string, unknown>);
    this.notify();
    return newTest;
  }

  public updateLabTestPrice(testId: string, newPrice: number, changeReason: string): LabTest {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only superusers can update test prices.');
    }
    const idx = this.tests.findIndex((t) => t.id === testId);
    if (idx === -1) throw new Error('Test not found.');

    const oldPrice = this.tests[idx].current_price;
    if (oldPrice === newPrice) return this.tests[idx];

    this.tests[idx].current_price = newPrice;
    this.tests[idx].updated_at = new Date().toISOString();
    this.setItem(STORAGE_KEYS.TESTS, this.tests);

    // Record immutable price history
    const historyEntry: TestPriceHistory = {
      id: 'price-hist-' + Date.now(),
      test_id: testId,
      previous_price: oldPrice,
      new_price: newPrice,
      changed_by: this.currentStaff.id,
      changer_name: this.currentStaff.full_name,
      change_reason: changeReason || 'Price updated in catalogue',
      changed_at: new Date().toISOString(),
    };
    this.priceHistory.unshift(historyEntry);
    this.setItem(STORAGE_KEYS.PRICE_HISTORY, this.priceHistory);

    this.logAudit('UPDATE_TEST_PRICE', 'lab_tests', testId, { current_price: oldPrice }, {
      current_price: newPrice,
      change_reason: changeReason,
    });
    this.notify();
    return this.tests[idx];
  }

  public toggleLabTestActive(testId: string): LabTest {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only superusers can activate or deactivate tests.');
    }
    const idx = this.tests.findIndex((t) => t.id === testId);
    if (idx === -1) throw new Error('Test not found.');

    const wasActive = this.tests[idx].is_active;
    this.tests[idx].is_active = !wasActive;
    this.tests[idx].updated_at = new Date().toISOString();
    this.setItem(STORAGE_KEYS.TESTS, this.tests);

    this.logAudit('TOGGLE_TEST_ACTIVE', 'lab_tests', testId, { is_active: wasActive }, { is_active: !wasActive });
    this.notify();
    return this.tests[idx];
  }

  public getTestPriceHistory(testId: string): TestPriceHistory[] {
    return this.priceHistory.filter((h) => h.test_id === testId);
  }

  // --- Laboratory Visits and Test Orders ---
  public getVisits(): PatientVisit[] {
    // Hydrate visits with patient and ordered test details
    return this.visits.map((v) => ({
      ...v,
      patient: this.patients.find((p) => p.id === v.patient_id),
      ordered_tests: this.orderedTests.filter((o) => o.visit_id === v.id),
      payments: this.payments.filter((p) => p.visit_id === v.id && !p.is_cancelled),
    }));
  }

  public getVisitById(id: string): PatientVisit | undefined {
    const v = this.visits.find((visit) => visit.id === id);
    if (!v) return undefined;
    return {
      ...v,
      patient: this.patients.find((p) => p.id === v.patient_id),
      ordered_tests: this.orderedTests.filter((o) => o.visit_id === v.id).map((ot) => ({
        ...ot,
        test_result: this.results.find((r) => r.ordered_test_id === ot.id),
      })),
      payments: this.payments.filter((p) => p.visit_id === v.id),
    };
  }

  public createVisitWithOrders(
    patientId: string,
    testIds: string[],
    notes?: string
  ): PatientVisit {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    const patient = this.patients.find((p) => p.id === patientId);
    if (!patient) throw new Error('Patient record not found.');

    const selectedTests = this.tests.filter((t) => testIds.includes(t.id));
    if (selectedTests.length === 0) throw new Error('At least one laboratory test must be selected.');

    const visitNumber = `VIS-${new Date().getFullYear()}${String(new Date().getMonth() + 1).padStart(2, '0')}-${Math.floor(1000 + Math.random() * 9000)}`;
    const visitId = 'vis-' + Date.now();

    // Exact total using price snapshots
    let totalAmount = 0;
    const newOrders: OrderedTest[] = selectedTests.map((t) => {
      totalAmount = sumMoney(totalAmount, t.current_price);
      return {
        id: 'ord-' + Date.now() + '-' + Math.random().toString(36).substring(2, 6),
        visit_id: visitId,
        test_id: t.id,
        test_code: t.code,
        test_name: t.name,
        price_snapshot: t.current_price, // Fixed snapshot
        status: 'pending',
        ordering_staff_id: this.currentStaff!.id,
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      };
    });

    const newVisit: PatientVisit = {
      id: visitId,
      visit_number: visitNumber,
      patient_id: patientId,
      visit_date: getBusinessDate(this.settings.business_day_cutoff_hour),
      status: 'registered',
      total_amount: totalAmount,
      paid_amount: 0,
      balance_amount: totalAmount,
      notes,
      created_by: this.currentStaff.id,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };

    this.visits.unshift(newVisit);
    this.orderedTests.push(...newOrders);
    this.setItem(STORAGE_KEYS.VISITS, this.visits);
    this.setItem(STORAGE_KEYS.ORDERED_TESTS, this.orderedTests);

    this.logAudit('CREATE_VISIT', 'patient_visits', visitId, undefined, {
      visit_number: visitNumber,
      patient_id: patientId,
      ordered_count: newOrders.length,
      total_amount: totalAmount,
    });
    this.notify();
    return this.getVisitById(visitId)!;
  }

  // --- Payments & Transfer Verifications ---
  public getPayments(): Payment[] {
    return this.payments.map((p) => ({
      ...p,
      patient: this.patients.find((pat) => pat.id === p.patient_id),
      transfer_verification: this.transfers.find((t) => t.payment_id === p.id),
      receiving_staff_name: this.staff.find((s) => s.id === p.receiving_staff_id)?.full_name,
    }));
  }

  public recordPayment(
    visitId: string,
    amount: number,
    paymentMethod: 'Cash' | 'Transfer',
    notes?: string
  ): Payment {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    const visit = this.visits.find((v) => v.id === visitId);
    if (!visit) throw new Error('Visit record not found.');
    if (amount <= 0) throw new Error('Payment amount must be greater than zero.');

    const paymentId = 'pay-' + Date.now();
    const receiptNumber = `REC-${new Date().getFullYear()}${String(new Date().getMonth() + 1).padStart(2, '0')}-${Math.floor(1000 + Math.random() * 9000)}`;
    const businessDate = getBusinessDate(this.settings.business_day_cutoff_hour);

    const newPayment: Payment = {
      id: paymentId,
      receipt_number: receiptNumber,
      visit_id: visitId,
      patient_id: visit.patient_id,
      amount: Number(amount),
      payment_method: paymentMethod,
      receiving_staff_id: this.currentStaff.id,
      receiving_staff_name: this.currentStaff.full_name,
      business_date: businessDate,
      notes,
      is_cancelled: false,
      created_at: new Date().toISOString(),
    };

    this.payments.unshift(newPayment);

    // If payment method is Transfer, create unverified transfer verification record
    if (paymentMethod === 'Transfer') {
      const transferRecord: TransferVerification = {
        id: 'trans-' + Date.now(),
        payment_id: paymentId,
        status: 'pending',
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      };
      this.transfers.unshift(transferRecord);
      this.setItem(STORAGE_KEYS.TRANSFERS, this.transfers);
    }

    // Update Visit paid & balance amounts
    const validPayments = this.payments.filter((p) => p.visit_id === visitId && !p.is_cancelled);
    const newPaid = sumMoney(...validPayments.map((p) => p.amount));
    visit.paid_amount = newPaid;
    visit.balance_amount = subtractMoney(visit.total_amount, newPaid);
    if (visit.balance_amount < 0) visit.balance_amount = 0;
    if (visit.balance_amount === 0 && visit.status === 'registered') {
      visit.status = 'in_progress';
    }
    visit.updated_at = new Date().toISOString();

    this.setItem(STORAGE_KEYS.PAYMENTS, this.payments);
    this.setItem(STORAGE_KEYS.VISITS, this.visits);

    this.logAudit('RECORD_PAYMENT', 'payments', paymentId, undefined, {
      receipt_number: receiptNumber,
      amount,
      payment_method: paymentMethod,
      visit_id: visitId,
    });
    this.notify();
    return newPayment;
  }

  public verifyTransfer(
    paymentId: string,
    status: 'verified' | 'discrepancy',
    bankReference?: string,
    notes?: string
  ): TransferVerification {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only superusers can verify bank transfers.');
    }
    const idx = this.transfers.findIndex((t) => t.payment_id === paymentId);
    if (idx === -1) throw new Error('Transfer verification record not found.');

    const oldStatus = this.transfers[idx].status;
    const updated: TransferVerification = {
      ...this.transfers[idx],
      status,
      verified_by: this.currentStaff.id,
      verifier_name: this.currentStaff.full_name,
      verified_at: new Date().toISOString(),
      bank_reference: bankReference || this.transfers[idx].bank_reference,
      notes: notes || this.transfers[idx].notes,
      updated_at: new Date().toISOString(),
    };

    this.transfers[idx] = updated;
    this.setItem(STORAGE_KEYS.TRANSFERS, this.transfers);
    this.logAudit('VERIFY_TRANSFER', 'transfer_verifications', updated.id, { status: oldStatus }, {
      status,
      bank_reference: bankReference,
      notes,
    });
    this.notify();
    return updated;
  }

  public getTransferVerifications(): Array<TransferVerification & { payment?: Payment }> {
    return this.transfers.map((t) => ({
      ...t,
      payment: this.payments.find((p) => p.id === t.payment_id),
    }));
  }

  // --- Daily Closings ---
  public getDailyClosings(): DailyClosing[] {
    return this.closings.map((c) => ({
      ...c,
      staff_name: this.staff.find((s) => s.id === c.staff_id)?.full_name,
      reviewer_name: this.staff.find((s) => s.id === c.reviewed_by)?.full_name,
    }));
  }

  public getClosingForStaffAndDate(staffId: string, businessDate: string): DailyClosing | undefined {
    return this.closings.find((c) => c.staff_id === staffId && c.business_date === businessDate);
  }

  public submitDailyClosing(physicalCashSubmitted: number): DailyClosing {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    if (physicalCashSubmitted < 0 || isNaN(physicalCashSubmitted)) {
      throw new Error('Physical cash amount cannot be negative or invalid.');
    }

    const businessDate = getBusinessDate(this.settings.business_day_cutoff_hour);
    const existing = this.getClosingForStaffAndDate(this.currentStaff.id, businessDate);
    if (existing) {
      throw new Error('Closing for this business day has already been submitted. Repeated submissions are prohibited.');
    }

    // Exact reconciliation: Expected cash from cash payments
    const expectedCash = calculateExpectedCash(
      this.payments,
      this.currentStaff.id,
      businessDate
    );
    const discrepancy = calculateCashDiscrepancy(physicalCashSubmitted, expectedCash);

    const closing: DailyClosing = {
      id: 'close-' + Date.now(),
      staff_id: this.currentStaff.id,
      staff_name: this.currentStaff.full_name,
      business_date: businessDate,
      physical_cash_submitted: physicalCashSubmitted,
      expected_cash: expectedCash,
      cash_discrepancy: discrepancy,
      status: 'submitted',
      submitted_at: new Date().toISOString(),
    };

    this.closings.unshift(closing);
    this.setItem(STORAGE_KEYS.CLOSINGS, this.closings);
    this.logAudit('SUBMIT_DAILY_CLOSING', 'daily_closings', closing.id, undefined, {
      staff_id: this.currentStaff.id,
      business_date: businessDate,
      physical_cash_submitted: physicalCashSubmitted,
    });
    this.notify();
    return closing;
  }

  public authorizeClosingCorrection(
    closingId: string,
    newCashSubmitted: number,
    reason: string
  ): DailyClosing {
    if (this.currentStaff?.role !== 'superuser') {
      throw new Error('Unauthorized: Only a superuser can authorize daily closing corrections.');
    }
    const idx = this.closings.findIndex((c) => c.id === closingId);
    if (idx === -1) throw new Error('Daily closing record not found.');

    const oldCash = this.closings[idx].physical_cash_submitted;
    const expectedCash = this.closings[idx].expected_cash;
    const newDiscrepancy = calculateCashDiscrepancy(newCashSubmitted, expectedCash);

    this.closings[idx].physical_cash_submitted = newCashSubmitted;
    this.closings[idx].cash_discrepancy = newDiscrepancy;
    this.closings[idx].status = 'corrected';
    this.closings[idx].reviewed_by = this.currentStaff.id;
    this.closings[idx].reviewed_at = new Date().toISOString();
    this.closings[idx].review_notes = reason;
    this.setItem(STORAGE_KEYS.CLOSINGS, this.closings);

    // Record immutable closing correction entry
    const correction: ClosingCorrection = {
      id: 'corr-' + Date.now(),
      closing_id: closingId,
      previous_cash_submitted: oldCash,
      new_cash_submitted: newCashSubmitted,
      reason,
      authorized_by: this.currentStaff.id,
      authorized_name: this.currentStaff.full_name,
      authorized_at: new Date().toISOString(),
    };
    this.closingCorrections.unshift(correction);
    this.setItem(STORAGE_KEYS.CLOSING_CORRECTIONS, this.closingCorrections);

    this.logAudit('AUTHORIZE_CLOSING_CORRECTION', 'daily_closings', closingId, {
      physical_cash_submitted: oldCash,
    }, {
      physical_cash_submitted: newCashSubmitted,
      reason,
      new_discrepancy: newDiscrepancy,
    });
    this.notify();
    return this.closings[idx];
  }

  public getClosingCorrections(closingId?: string): ClosingCorrection[] {
    if (closingId) {
      return this.closingCorrections.filter((c) => c.closing_id === closingId);
    }
    return [...this.closingCorrections];
  }

  // --- Test Results ---
  public getTestResults(): TestResult[] {
    return [...this.results];
  }

  public getResultForOrderedTest(orderedTestId: string): TestResult | undefined {
    return this.results.find((r) => r.ordered_test_id === orderedTestId);
  }

  public saveTestResult(
    orderedTestId: string,
    resultValue: string,
    referenceRangeUsed?: string,
    unit?: string,
    clinicalNotes?: string,
    submitForReview = false
  ): TestResult {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    if (!this.currentStaff.can_enter_results && this.currentStaff.role !== 'superuser') {
      throw new Error('Unauthorized: Your staff role is not permitted to enter laboratory test results.');
    }

    const orderedTest = this.orderedTests.find((o) => o.id === orderedTestId);
    if (!orderedTest) throw new Error('Ordered test record not found.');
    const visit = this.visits.find((v) => v.id === orderedTest.visit_id);
    if (!visit) throw new Error('Associated visit record not found.');

    const idx = this.results.findIndex((r) => r.ordered_test_id === orderedTestId);
    let resultRecord: TestResult;

    if (idx !== -1) {
      const existing = this.results[idx];
      // If result is already released, require amendment process
      if (existing.status === 'released') {
        throw new Error('Released results cannot be silently overwritten. Use the amendment workflow with authorization.');
      }
      resultRecord = {
        ...existing,
        result_value: resultValue,
        reference_range_used: referenceRangeUsed,
        unit,
        clinical_notes: clinicalNotes,
        status: submitForReview ? 'submitted_for_review' : 'draft',
        performed_by: this.currentStaff.id,
        performer_name: this.currentStaff.full_name,
        updated_at: new Date().toISOString(),
      };
      this.results[idx] = resultRecord;
    } else {
      resultRecord = {
        id: 'res-' + Date.now(),
        ordered_test_id: orderedTestId,
        visit_id: orderedTest.visit_id,
        patient_id: visit.patient_id,
        result_value: resultValue,
        reference_range_used: referenceRangeUsed,
        unit,
        clinical_notes: clinicalNotes,
        status: submitForReview ? 'submitted_for_review' : 'draft',
        performed_by: this.currentStaff.id,
        performer_name: this.currentStaff.full_name,
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      };
      this.results.push(resultRecord);
    }

    orderedTest.status = submitForReview ? 'completed' : 'in_progress';
    this.setItem(STORAGE_KEYS.RESULTS, this.results);
    this.setItem(STORAGE_KEYS.ORDERED_TESTS, this.orderedTests);
    this.logAudit('SAVE_TEST_RESULT', 'test_results', resultRecord.id, undefined, {
      orderedTestId,
      status: resultRecord.status,
    });
    this.notify();
    return resultRecord;
  }

  public approveAndReleaseResult(
    resultId: string,
    action: 'approve' | 'release' | 'reject'
  ): TestResult {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    if (!this.currentStaff.can_review_results && this.currentStaff.role !== 'superuser') {
      throw new Error('Unauthorized: Only authorized result reviewers or superusers can approve/release results.');
    }

    const idx = this.results.findIndex((r) => r.id === resultId);
    if (idx === -1) throw new Error('Test result record not found.');

    const res = this.results[idx];
    if (action === 'approve') {
      res.status = 'approved';
      res.reviewed_by = this.currentStaff.id;
      res.reviewer_name = this.currentStaff.full_name;
      res.approved_at = new Date().toISOString();
    } else if (action === 'release') {
      res.status = 'released';
      res.released_by = this.currentStaff.id;
      res.releaser_name = this.currentStaff.full_name;
      res.released_at = new Date().toISOString();
    } else if (action === 'reject') {
      res.status = 'rejected';
      res.reviewed_by = this.currentStaff.id;
      res.reviewer_name = this.currentStaff.full_name;
    }

    res.updated_at = new Date().toISOString();
    this.results[idx] = res;
    this.setItem(STORAGE_KEYS.RESULTS, this.results);
    this.logAudit('REVIEW_TEST_RESULT', 'test_results', resultId, undefined, { action, status: res.status });
    this.notify();
    return res;
  }

  public amendReleasedResult(
    resultId: string,
    newResultValue: string,
    amendmentReason: string
  ): TestResult {
    if (this.currentStaff?.role !== 'superuser' && !this.currentStaff?.can_review_results) {
      throw new Error('Unauthorized: Only superusers or authorized reviewers can amend released results.');
    }
    const idx = this.results.findIndex((r) => r.id === resultId);
    if (idx === -1) throw new Error('Test result not found.');

    const prevResult = this.results[idx];
    const previousVal = prevResult.result_value;

    const revision: ResultRevision = {
      id: 'rev-' + Date.now(),
      test_result_id: resultId,
      revision_number: this.resultRevisions.filter((r) => r.test_result_id === resultId).length + 1,
      previous_value: previousVal,
      new_value: newResultValue,
      reason_for_amendment: amendmentReason,
      amended_by: this.currentStaff.id,
      amender_name: this.currentStaff.full_name,
      created_at: new Date().toISOString(),
    };

    this.resultRevisions.unshift(revision);
    this.setItem(STORAGE_KEYS.RESULT_REVISIONS, this.resultRevisions);

    prevResult.result_value = newResultValue;
    prevResult.updated_at = new Date().toISOString();
    this.results[idx] = prevResult;
    this.setItem(STORAGE_KEYS.RESULTS, this.results);

    this.logAudit('AMEND_TEST_RESULT', 'test_results', resultId, { result_value: previousVal }, {
      result_value: newResultValue,
      reason: amendmentReason,
    });
    this.notify();
    return prevResult;
  }

  public getResultRevisions(resultId: string): ResultRevision[] {
    return this.resultRevisions.filter((r) => r.test_result_id === resultId);
  }

  // --- Historical Import Batches ---
  public getImportBatches(): ImportBatch[] {
    return [...this.importBatches];
  }

  public recordImportBatch(batch: Omit<ImportBatch, 'id' | 'created_at'>): ImportBatch {
    if (!this.currentStaff) throw new Error('Unauthenticated staff.');
    const newBatch: ImportBatch = {
      ...batch,
      id: 'batch-' + Date.now(),
      created_at: new Date().toISOString(),
    };
    this.importBatches.unshift(newBatch);
    this.setItem(STORAGE_KEYS.IMPORT_BATCHES, this.importBatches);
    this.logAudit('RECORD_IMPORT_BATCH', 'import_batches', newBatch.id, undefined, {
      file_name: newBatch.file_name,
      imported_count: newBatch.imported_count,
    });
    this.notify();
    return newBatch;
  }

  // --- Audit Logs ---
  public getAuditLogs(): AuditLog[] {
    return [...this.auditLogs];
  }
}

export const store = new Store();
