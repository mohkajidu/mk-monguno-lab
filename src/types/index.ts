export type StaffRole = 'superuser' | 'normal_user';

export interface StaffProfile {
  id: string;
  auth_user_id?: string;
  email: string;
  full_name: string;
  role: StaffRole;
  is_active: boolean;
  can_enter_results: boolean;
  can_review_results: boolean;
  can_add_lab_tests?: boolean;
  phone?: string;
  created_at: string;
  updated_at: string;
}

export interface LabSettings {
  id: string;
  lab_name: string;
  lab_tagline: string;
  lab_address: string;
  lab_phone: string;
  lab_email: string;
  patient_number_prefix: string;
  patient_number_format: string; // e.g. "{PREFIX}-{YYYY}-{SEQ}"
  next_patient_seq: number;
  currency_code: string;
  currency_symbol: string;
  business_day_cutoff_hour: number;
  created_at: string;
  updated_at: string;
}

export type GenderType = 'Male' | 'Female' | 'Other' | 'Unknown';

export interface Patient {
  id: string;
  patient_number: string;
  full_name: string;
  date_of_birth?: string;
  age_years?: number;
  raw_age_input?: string;
  manual_review_required?: boolean;
  original_excel_number?: string;
  historical_tests_requested?: string;
  age_category?: 'Adult' | 'Child';
  gender: GenderType;
  phone?: string;
  email?: string;
  address?: string;
  emergency_contact?: string;
  created_by?: string;
  created_at: string;
  updated_at: string;
}

export type VisitStatus = 'registered' | 'in_progress' | 'completed' | 'cancelled';

export interface PatientVisit {
  id: string;
  visit_number: string;
  patient_id: string;
  visit_date: string; // YYYY-MM-DD
  status: VisitStatus;
  total_amount: number;
  paid_amount: number;
  balance_amount: number;
  notes?: string;
  created_by: string;
  created_at: string;
  updated_at: string;
  // Hydrated joins
  patient?: Patient;
  ordered_tests?: OrderedTest[];
  payments?: Payment[];
}

export type ResultFormat = 'numeric' | 'qualitative' | 'descriptive' | 'multivalue';

export interface LabTest {
  id: string;
  code: string;
  name: string;
  category: string;
  current_price: number | null;
  is_active: boolean;
  requires_approval: boolean;
  sample_type?: string;
  result_format: ResultFormat;
  reference_range?: string;
  unit?: string;
  default_template?: string;
  created_at: string;
  updated_at: string;
}

export interface TestPriceHistory {
  id: string;
  test_id: string;
  previous_price: number;
  new_price: number;
  changed_by: string;
  changer_name?: string;
  change_reason?: string;
  changed_at: string;
}

export type OrderStatus = 'pending' | 'sample_collected' | 'in_progress' | 'completed' | 'cancelled';

export interface OrderedTest {
  id: string;
  visit_id: string;
  test_id: string;
  test_code: string;
  test_name: string;
  price_snapshot: number;
  status: OrderStatus;
  ordering_staff_id: string;
  cancelled_reason?: string;
  created_at: string;
  updated_at: string;
  test_result?: TestResult;
}

export type PaymentMethod = 'Cash' | 'Transfer' | 'Bank Transfer';

export interface Payment {
  id: string;
  receipt_number: string;
  visit_id?: string | null;
  patient_id?: string | null;
  amount: number;
  payment_method: PaymentMethod;
  receiving_staff_id: string;
  receiving_staff_name?: string;
  business_date: string; // YYYY-MM-DD
  notes?: string;
  is_cancelled: boolean;
  cancelled_reason?: string;
  cancelled_by?: string;
  created_at: string;
  // Verification join
  transfer_verification?: TransferVerification;
  patient?: Patient;
}

export type TransferStatus = 'pending' | 'verified' | 'staff_confirmed' | 'discrepancy';

export interface TransferVerification {
  id: string;
  payment_id: string;
  status: TransferStatus;
  verified_by?: string;
  verifier_name?: string;
  verified_at?: string;
  bank_reference?: string;
  notes?: string;
  created_at: string;
  updated_at: string;
}

export type ClosingStatus = 'submitted' | 'approved' | 'investigating' | 'corrected';

export interface DailyClosing {
  id: string;
  staff_id: string;
  staff_name?: string;
  business_date: string; // YYYY-MM-DD
  physical_cash_submitted: number;
  transfer_amount_submitted?: number | null;
  total_received?: number | null;
  expected_cash: number;
  expected_transfer?: number | null;
  total_sales?: number | null;
  difference?: number | null;
  cash_discrepancy: number;
  reconciliation_version?: number | null;
  status: ClosingStatus;
  reviewed_by?: string;
  reviewer_name?: string;
  reviewed_at?: string;
  review_notes?: string | null;
  submitted_at: string;
}

export interface ClosingCorrection {
  id: string;
  closing_id: string;
  previous_cash_submitted: number;
  new_cash_submitted: number;
  reason: string;
  authorized_by: string;
  authorized_name?: string;
  authorized_at: string;
}

export type ResultStatus = 'draft' | 'submitted_for_review' | 'approved' | 'released' | 'rejected';

export interface TestResult {
  id: string;
  ordered_test_id: string;
  visit_id: string;
  patient_id: string;
  result_value?: string;
  reference_range_used?: string;
  unit?: string;
  clinical_notes?: string;
  status: ResultStatus;
  performed_by: string;
  performer_name?: string;
  reviewed_by?: string;
  reviewer_name?: string;
  approved_at?: string;
  released_by?: string;
  releaser_name?: string;
  released_at?: string;
  created_at: string;
  updated_at: string;
}

export interface ResultRevision {
  id: string;
  test_result_id: string;
  revision_number: number;
  previous_value?: string;
  new_value?: string;
  reason_for_amendment: string;
  amended_by: string;
  amender_name?: string;
  created_at: string;
}

export interface ExtractedRecord {
  tempId: string;
  patientNumber?: string;
  fullName: string;
  ageYears?: number;
  gender?: GenderType;
  phone?: string;
  address?: string;
  visitDate?: string;
  testName?: string;
  testResult?: string;
  status: 'valid' | 'ambiguous' | 'invalid' | 'duplicate';
  matchedExistingPatientId?: string;
  matchedPatientName?: string;
  matchedPatientNumber?: string;
  validationErrors: string[];
  selectedForImport: boolean;
}

export interface ImportBatch {
  id: string;
  file_name: string;
  file_hash?: string;
  total_records_extracted: number;
  imported_count: number;
  updated_count: number;
  skipped_count: number;
  rejected_count: number;
  ambiguous_count: number;
  status: 'analyzed' | 'partially_imported' | 'completed' | 'failed';
  summary_log?: Record<string, unknown>;
  imported_by: string;
  created_at: string;
}

export interface AuditLog {
  id: string;
  action: string;
  entity_type: string;
  entity_id?: string;
  staff_id?: string;
  staff_name?: string;
  old_values?: Record<string, unknown>;
  new_values?: Record<string, unknown>;
  ip_address?: string;
  created_at: string;
}
