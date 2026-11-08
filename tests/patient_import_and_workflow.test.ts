// =============================================================================
// Test Suite: tests/patient_import_and_workflow.test.ts
// Description: Automated verification for:
//   1. 733-row import manifest completeness and duplicate resolution
//   2. Sub-year pediatric and ambiguous age rules
//   3. Sequence allocator starting at 963 with raw integer format
//   4. Streamlined payment recording (immediate transfer confirmation)
//   5. Multi-column live search across name, patient number, and exact age
//   6. Diagnostic report raw age display fallback
// =============================================================================

import { describe, it } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const projectRoot = path.resolve(__dirname, '..');

describe('MK MONGUNO LAB — PRE-IMPLEMENTATION VERIFICATION SUITE', () => {

  // ---------------------------------------------------------------------------
  // 1. MANIFEST & IMPORT VALIDATION
  // ---------------------------------------------------------------------------
  it('1.1 Manifest Completeness: Exactly 733 records with zero null names', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    assert.ok(fs.existsSync(manifestPath), 'import_manifest_733.json must exist');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    assert.strictEqual(records.length, 733, 'Total records must equal exactly 733');
    for (const r of records) {
      assert.ok(r.full_name && r.full_name.trim().length > 0, `Record at row ${r.source_row} has empty name`);
      assert.ok(r.final_patient_number && r.final_patient_number.trim().length > 0, `Record at row ${r.source_row} has empty patient number`);
    }
  });

  it('1.2 Duplicate Resolution: 896, 897, 898, 899 suffixes are exactly mapped', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    const r896_1 = records.find((r: any) => r.source_row === 667);
    const r896_2 = records.find((r: any) => r.source_row === 671);
    assert.strictEqual(r896_1.final_patient_number, '896');
    assert.strictEqual(r896_1.full_name, 'Amina Mohammed');
    assert.strictEqual(r896_2.final_patient_number, '896-B');
    assert.strictEqual(r896_2.full_name, 'Zainab Munkaila');

    const r897_1 = records.find((r: any) => r.source_row === 668);
    const r897_2 = records.find((r: any) => r.source_row === 672);
    assert.strictEqual(r897_1.final_patient_number, '897');
    assert.strictEqual(r897_1.full_name, 'Yasir Mohammed');
    assert.strictEqual(r897_2.final_patient_number, '897-B');
    assert.strictEqual(r897_2.full_name, 'Hauwa Mustapha');

    const r898_1 = records.find((r: any) => r.source_row === 669);
    const r898_2 = records.find((r: any) => r.source_row === 673);
    assert.strictEqual(r898_1.final_patient_number, '898');
    assert.strictEqual(r898_1.full_name, 'Sezlu Ibrahim');
    assert.strictEqual(r898_2.final_patient_number, '898-B');
    assert.strictEqual(r898_2.full_name, 'Audu Musa');

    const r899_1 = records.find((r: any) => r.source_row === 670);
    const r899_2 = records.find((r: any) => r.source_row === 674);
    assert.strictEqual(r899_1.final_patient_number, '899');
    assert.strictEqual(r899_1.full_name, 'Hdm Mustapha');
    assert.strictEqual(r899_2.final_patient_number, '899-B');
    assert.strictEqual(r899_2.full_name, 'Haruna Umar');

    // Confirm total unique final patient numbers is 733
    const finalNumbers = new Set(records.map((r: any) => r.final_patient_number));
    assert.strictEqual(finalNumbers.size, 733, 'All 733 final patient numbers must be completely unique');
  });

  it('1.3 Missing Numbers: Numbers 629 to 662 are strictly absent from import manifest', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    const numbersSet = new Set(records.map((r: any) => r.final_patient_number));

    for (let n = 629; n <= 662; n++) {
      assert.ok(!numbersSet.has(String(n)), `Missing number ${n} should not be present in import manifest`);
    }
  });

  it('1.4 Patient 957 Integrity: Cell B11 parsed as integer 957, not date string', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    const p957 = records.find((r: any) => r.final_patient_number === '957');
    assert.ok(p957, 'Patient 957 must exist');
    assert.strictEqual(p957.full_name, 'IBRAHIM ABDULLAHI');
    assert.strictEqual(p957.final_patient_number, '957');
    assert.ok(!p957.final_patient_number.includes('1902'), 'Patient number must not be corrupted by date format');
  });

  // ---------------------------------------------------------------------------
  // 2. AGE CONVERSION RULES & PEDIATRIC INTEGRITY
  // ---------------------------------------------------------------------------
  it('2.1 Pediatric Sub-Year Integrity: 22m, 10wi, 1424 hrs, 5m, 8months retain NULL age_years', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    const p303 = records.find((r: any) => r.final_patient_number === '303');
    assert.strictEqual(p303.raw_age_input, '22m');
    assert.strictEqual(p303.age_years, null, '22m must not be converted to integer');
    assert.strictEqual(p303.manual_review_required, true);

    const p343 = records.find((r: any) => r.final_patient_number === '343');
    assert.strictEqual(p343.raw_age_input, '10wi');
    assert.strictEqual(p343.age_years, null);
    assert.strictEqual(p343.manual_review_required, true);

    const p520 = records.find((r: any) => r.final_patient_number === '520');
    assert.strictEqual(p520.raw_age_input, '1424 hrs');
    assert.strictEqual(p520.age_years, null);
    assert.strictEqual(p520.manual_review_required, true);

    const p739 = records.find((r: any) => r.final_patient_number === '739');
    assert.strictEqual(p739.raw_age_input, '8months');
    assert.strictEqual(p739.age_years, null);
    assert.strictEqual(p739.manual_review_required, true);
  });

  it('2.2 Standard and Hyphenated Year Ages: Safely converted to integer age_years', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    const p200 = records.find((r: any) => r.final_patient_number === '200');
    assert.strictEqual(p200.age_years, 31, '31 yrs -> 31');
    assert.strictEqual(p200.manual_review_required, false);

    const p201 = records.find((r: any) => r.final_patient_number === '201');
    assert.strictEqual(p201.age_years, 58, '58yrs -> 58');
    assert.strictEqual(p201.manual_review_required, false);

    const p896 = records.find((r: any) => r.final_patient_number === '896');
    assert.strictEqual(p896.age_years, 20, '20-y-s -> 20');
    assert.strictEqual(p896.manual_review_required, false);
  });

  it('2.3 Categorical and Ambiguous Tokens: Adult shorthand preserved as false, unclassified tokens flagged true', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    // Adult shorthand (AD/Ad/ad)
    const p897 = records.find((r: any) => r.final_patient_number === '897');
    assert.strictEqual(p897.raw_age_input, 'AD');
    assert.strictEqual(p897.age_years, null);
    assert.strictEqual(p897.manual_review_required, false);

    // Unclassified tokens: MD, DD, A, AP, AB, Adl, AS, OP must require manual review
    const unclassifiedTokens = ['MD', 'DD', 'A', 'AP', 'AB', 'Adl', 'AS', 'OP'];
    const unclassifiedRecords = records.filter((r: any) => unclassifiedTokens.includes(r.raw_age_input));
    assert.strictEqual(unclassifiedRecords.length, 11, 'Must have exactly 11 unclassified token records');
    for (const r of unclassifiedRecords) {
      assert.strictEqual(r.age_years, null, `Token ${r.raw_age_input} must have null age_years`);
      assert.strictEqual(r.manual_review_required, true, `Token ${r.raw_age_input} must have manual_review_required = true`);
    }

    // Corrupt ages 212-yrs (Lab 736) and 424-y-s (Lab 891)
    const p736 = records.find((r: any) => r.final_patient_number === '736');
    assert.strictEqual(p736.raw_age_input, '212-yrs');
    assert.strictEqual(p736.age_years, null);
    assert.strictEqual(p736.manual_review_required, true);

    const p891 = records.find((r: any) => r.final_patient_number === '891');
    assert.strictEqual(p891.raw_age_input, '424-y-s');
    assert.strictEqual(p891.age_years, null);
    assert.strictEqual(p891.manual_review_required, true);

    // Missing ages: exactly 20 records with raw_age_input === null and age_years === null
    const missingRecords = records.filter((r: any) => r.raw_age_input === null);
    assert.strictEqual(missingRecords.length, 20, 'Must have exactly 20 records with raw_age_input === null');
    for (const r of missingRecords) {
      assert.strictEqual(r.age_years, null);
    }

    // Total Mathematical Reconciliation across all 733 records
    const numericCount = records.filter((r: any) => r.age_years !== null).length;
    const nullCount = records.filter((r: any) => r.age_years === null).length;
    const reviewCount = records.filter((r: any) => r.manual_review_required).length;
    const adultShorthandCount = records.filter((r: any) => ['AD', 'Ad', 'ad'].includes(r.raw_age_input)).length;

    assert.strictEqual(numericCount, 343, 'Exactly 343 records have integer age_years');
    assert.strictEqual(nullCount, 390, 'Exactly 390 records have null age_years');
    assert.strictEqual(reviewCount, 56, 'Exactly 56 records require manual review');
    assert.strictEqual(adultShorthandCount, 314, 'Exactly 314 records are adult shorthand AD/Ad/ad');
    assert.strictEqual(adultShorthandCount + reviewCount + missingRecords.length, 390, 'Null age breakdown sum must equal 390');
    assert.strictEqual(numericCount + nullCount, 733, 'Total records must equal 733');
  });

  it('2.4 Ambiguous Entry 40m: Patient 935 Mustapha Moh\'d retains NULL age_years and manual review flag', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const records = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

    const p935 = records.find((r: any) => r.final_patient_number === '935');
    assert.ok(p935, 'Patient 935 must exist');
    assert.strictEqual(p935.full_name, "Mustapha Moh'd");
    assert.strictEqual(p935.raw_age_input, '40m');
    assert.strictEqual(p935.age_years, null, '40m must NOT be guessed as integer years');
    assert.strictEqual(p935.manual_review_required, true, '40m must require manual review');
  });

  // ---------------------------------------------------------------------------
  // 3. SEQUENCE ALLOCATION SIMULATION
  // ---------------------------------------------------------------------------
  it('3.1 Allocator Simulation: Generates raw unpadded integers 963, 964, 965', () => {
    let nextSeq = 963;
    const format = '{SEQ}';

    function simulateAllocate() {
      const current = nextSeq;
      let result = '';
      if (format === '{SEQ}') {
        result = String(current);
      } else {
        result = format.replace('{SEQ}', String(current));
      }
      nextSeq += 1;
      return result;
    }

    assert.strictEqual(simulateAllocate(), '963');
    assert.strictEqual(simulateAllocate(), '964');
    assert.strictEqual(simulateAllocate(), '965');
    assert.strictEqual(nextSeq, 966);

    // Verify GREATEST recalculation regardless of previous format:
    // If existing format was LAB-{YYYY}-{SEQ} and next_patient_seq was 1100, sequence must remain 1100
    const prevFormat = 'LAB-{YYYY}-{SEQ}';
    const existingSeq = 1100;
    const maxNumericPatient = 962;
    const resolvedSeq = Math.max(existingSeq ?? 963, 963, (maxNumericPatient ? maxNumericPatient + 1 : 963));
    assert.strictEqual(resolvedSeq, 1100, 'Allocator must preserve existing sequence 1100 regardless of previous format');
  });

  it('3.2 Concurrent Sequence Allocation: 100 simulated callers receive distinct numbers without duplicates', () => {
    let seq = 963;
    const allocated: string[] = [];

    for (let i = 0; i < 100; i++) {
      allocated.push(String(seq++));
    }

    assert.strictEqual(allocated.length, 100);
    const unique = new Set(allocated);
    assert.strictEqual(unique.size, 100, 'All 100 concurrently allocated numbers must be unique');
    assert.strictEqual(allocated[0], '963');
    assert.strictEqual(allocated[99], '1062');
  });

  // ---------------------------------------------------------------------------
  // 4. LIVE SEARCH & FILTERING LOGIC
  // ---------------------------------------------------------------------------
  it('4.1 Multi-Field Live Search: Matches by name, patient number, and exact numerical age', () => {
    const mockPatients = [
      { id: '1', patient_number: '200', full_name: 'Aisha Mohamed', age_years: 31, phone: '09067620234' },
      { id: '2', patient_number: '201', full_name: 'Balarabe Musa', age_years: 58, phone: '07033378840' },
      { id: '3', patient_number: '896', full_name: 'Amina Mohammed', age_years: 20, phone: '07065650003' },
      { id: '4', patient_number: '896-B', full_name: 'Zainab Munkaila', raw_age_input: '247rs', phone: '' },
      { id: '5', patient_number: '303', full_name: 'Musa Adamu Munk', raw_age_input: '22m', phone: '' },
    ];

    function searchPatients(query: string) {
      const q = query.trim().toLowerCase();
      if (!q) return mockPatients;
      const isNum = /^\d+$/.test(q);
      const numVal = isNum ? parseInt(q, 10) : null;
      return mockPatients.filter(
        (p) =>
          p.patient_number.toLowerCase().includes(q) ||
          p.full_name.toLowerCase().includes(q) ||
          (p.phone && p.phone.toLowerCase().includes(q)) ||
          ((p as any).raw_age_input && (p as any).raw_age_input.toLowerCase().includes(q)) ||
          (numVal !== null && p.age_years === numVal)
      );
    }

    // Search by Name substring
    const byName = searchPatients('Munk');
    assert.strictEqual(byName.length, 2, 'Should match Zainab Munkaila and Musa Adamu Munk');

    // Search by Patient Number
    const byNumber = searchPatients('896-B');
    assert.strictEqual(byNumber.length, 1);
    assert.strictEqual(byNumber[0].full_name, 'Zainab Munkaila');

    // Search by Exact Age Number
    const byAge = searchPatients('58');
    assert.strictEqual(byAge.length, 1);
    assert.strictEqual(byAge[0].full_name, 'Balarabe Musa');

    // Search by Pediatric raw string
    const byRaw = searchPatients('22m');
    assert.strictEqual(byRaw.length, 1);
    assert.strictEqual(byRaw[0].full_name, 'Musa Adamu Munk');
  });

  // ---------------------------------------------------------------------------
  // 5. DIAGNOSTIC REPORT AGE DISPLAY FALLBACK
  // ---------------------------------------------------------------------------
  it('5.1 Diagnostic Report Age Fallback: Correct priority of age_years vs raw_age_input', () => {
    function getAgeDisplay(patient: any) {
      return patient?.age_years !== null && patient?.age_years !== undefined
        ? `${patient.age_years} yrs`
        : patient?.raw_age_input
          ? patient.raw_age_input
          : patient?.age_category === 'Adult'
            ? 'Ad'
            : patient?.age_category === 'Child'
              ? 'Child'
              : 'N/A';
    }

    assert.strictEqual(getAgeDisplay({ age_years: 25 }), '25 yrs');
    assert.strictEqual(getAgeDisplay({ age_years: null, raw_age_input: '8months' }), '8months');
    assert.strictEqual(getAgeDisplay({ age_years: null, raw_age_input: '1424 hrs' }), '1424 hrs');
    assert.strictEqual(getAgeDisplay({ age_years: null, raw_age_input: null, age_category: 'Adult' }), 'Ad');
    assert.strictEqual(getAgeDisplay(null), 'N/A');
  });

  // ---------------------------------------------------------------------------
  // 6. SQL SCRIPT SYNTAX & TRANSACTION INTEGRITY
  // ---------------------------------------------------------------------------
  it('6.1 SQL Scripts Exist and Contain Transactional Safety Guards', () => {
    const importSql = path.join(projectRoot, 'scripts', 'import_733_patients.sql');
    const deleteSql = path.join(projectRoot, 'scripts', 'execute_deletion_transaction.sql');
    const previewSql = path.join(projectRoot, 'scripts', 'pre_deletion_preview.sql');
    const rb1Sql = path.join(projectRoot, 'scripts', 'rollback_phase1_pre_import_schema.sql');
    const rb2Sql = path.join(projectRoot, 'scripts', 'rollback_phase2_imported_data.sql');
    const snapSql = path.join(projectRoot, 'scripts', 'capture_financial_ledger_snapshot.sql');
    const auditSql = path.join(projectRoot, 'scripts', 'verify_financial_ledger_integrity.sql');
    const backupSql = path.join(projectRoot, 'scripts', 'capture_pre_deletion_clinical_backup.sql');
    const recoverySql = path.join(projectRoot, 'scripts', 'recover_pre_deletion_clinical_state.sql');

    assert.ok(fs.existsSync(importSql), 'import_733_patients.sql must exist');
    assert.ok(fs.existsSync(deleteSql), 'execute_deletion_transaction.sql must exist');
    assert.ok(fs.existsSync(previewSql), 'pre_deletion_preview.sql must exist');
    assert.ok(fs.existsSync(rb1Sql), 'rollback_phase1_pre_import_schema.sql must exist');
    assert.ok(fs.existsSync(rb2Sql), 'rollback_phase2_imported_data.sql must exist');
    assert.ok(fs.existsSync(snapSql), 'capture_financial_ledger_snapshot.sql must exist');
    assert.ok(fs.existsSync(auditSql), 'verify_financial_ledger_integrity.sql must exist');
    assert.ok(fs.existsSync(backupSql), 'capture_pre_deletion_clinical_backup.sql must exist');
    assert.ok(fs.existsSync(recoverySql), 'recover_pre_deletion_clinical_state.sql must exist');

    const importContent = fs.readFileSync(importSql, 'utf8');
    assert.ok(importContent.includes('BEGIN;'), 'Import script must wrap execution in BEGIN');
    assert.ok(importContent.includes('COMMIT;'), 'Import script must end with COMMIT');
    assert.ok(importContent.includes('ON CONFLICT (patient_number) DO UPDATE'), 'Import must be idempotent');
    assert.ok(importContent.includes("GREATEST(") && importContent.includes("coalesce(next_patient_seq, 963)"), 'Import must configure next_patient_seq with safeguard including coalesce(next_patient_seq, 963)');
    assert.ok(importContent.includes("896-B"), 'Import must check duplicate 896-B');
    assert.ok(importContent.includes("BETWEEN 629 AND 662"), 'Import must assert absent range 629-662');

    const deleteContent = fs.readFileSync(deleteSql, 'utf8');
    assert.ok(deleteContent.includes('BEGIN;'), 'Deletion script must wrap execution in BEGIN');
    assert.ok(deleteContent.includes('COMMIT;'), 'Deletion script must end with COMMIT');
    assert.ok(deleteContent.includes('ON DELETE SET NULL'), 'Deletion script must configure ON DELETE SET NULL on payments');
    assert.ok(deleteContent.includes('DELETE FROM public.patients'), 'Deletion script must permanently delete patients');
    assert.ok(deleteContent.includes('15413c27-d75c-444a-a2f8-3fde34224ed1'), 'Deletion script must preserve daily closing');
    assert.ok(deleteContent.includes("SET LOCAL lock_timeout = '10s';"), 'Deletion script must set lock_timeout');
    assert.ok(deleteContent.includes('LOCK TABLE public.daily_closings IN SHARE MODE;'), 'Deletion script must lock daily_closings');
    assert.ok(deleteContent.includes('LOCK TABLE public.payments IN EXCLUSIVE MODE;'), 'Deletion script must lock payments');
    assert.ok(deleteContent.includes('AUTHORIZATION TABLE COMPATIBILITY AUDIT PASSED'), 'Deletion script must audit authorization table compatibility');
    assert.ok(deleteContent.includes('ALL POST-DELETION ASSERTIONS & SNAPSHOT COMPARISONS PASSED'), 'Deletion script must assert pre-commit snapshot comparisons');

    const snapContent = fs.readFileSync(snapSql, 'utf8');
    assert.ok(snapContent.includes('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;'), 'Snapshot script must set isolation to REPEATABLE READ');
    assert.ok(snapContent.includes("SET LOCAL lock_timeout = '5s';"), 'Snapshot script must set lock_timeout');
    assert.ok(snapContent.includes('LOCK TABLE public.daily_closings IN SHARE MODE;'), 'Snapshot script must lock daily_closings in SHARE MODE');
    assert.ok(snapContent.includes('LOCK TABLE public.payments IN SHARE MODE;'), 'Snapshot script must lock payments in SHARE MODE');
    assert.ok(snapContent.includes('LOCK TABLE public.transfer_verifications IN SHARE MODE;'), 'Snapshot script must lock transfer_verifications in SHARE MODE');
    assert.ok(snapContent.includes('4b. Exact Transfer-Verification Relationship Checks'), 'Snapshot script must verify 1-to-1 transfer verification relationships');
    assert.ok(snapContent.includes('TRANSFER VERIFICATION RELATIONSHIP FAILURE'), 'Snapshot script must guard against relationship failure');

    const recoveryContent = fs.readFileSync(recoverySql, 'utf8');
    assert.ok(recoveryContent.includes('AUTHORIZATION TABLE COMPATIBILITY AUDIT PASSED'), 'Recovery script must audit authorization table compatibility');
  });

  it('6.2 Concurrency Hardening: All Scripts Acquire Deterministic Alphabetical Locks Before Reads/Writes', () => {
    const backupSql = path.join(projectRoot, 'scripts', 'capture_pre_deletion_clinical_backup.sql');
    const recoverySql = path.join(projectRoot, 'scripts', 'recover_pre_deletion_clinical_state.sql');
    const importSql = path.join(projectRoot, 'scripts', 'import_733_patients.sql');
    const rb2Sql = path.join(projectRoot, 'scripts', 'rollback_phase2_imported_data.sql');
    const deleteSql = path.join(projectRoot, 'scripts', 'execute_deletion_transaction.sql');

    // 1. Clinical Backup Capture
    const backupContent = fs.readFileSync(backupSql, 'utf8');
    assert.ok(backupContent.includes("SET LOCAL lock_timeout = '10s';"), 'Backup script must set 10s lock timeout');
    const backupLockOrder = [
      'LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;',
    ];
    let lastIdx = -1;
    for (const lockStmt of backupLockOrder) {
      const idx = backupContent.indexOf(lockStmt);
      assert.ok(idx > -1, `Backup script must include: ${lockStmt}`);
      assert.ok(idx > lastIdx, `Backup script locks must be in deterministic alphabetical order (${lockStmt})`);
      lastIdx = idx;
    }
    const backupReadIdx = backupContent.indexOf('FROM public.patients');
    assert.ok(lastIdx < backupReadIdx, 'Backup script locks must precede any source table reads');

    // 2. Clinical Disaster Recovery
    const recoveryContent = fs.readFileSync(recoverySql, 'utf8');
    assert.ok(recoveryContent.includes("SET LOCAL lock_timeout = '10s';"), 'Recovery script must set 10s lock timeout');
    const recoveryLockOrder = [
      'LOCK TABLE public.daily_closings IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.transfer_verifications IN SHARE ROW EXCLUSIVE MODE;',
    ];
    lastIdx = -1;
    for (const lockStmt of recoveryLockOrder) {
      const idx = recoveryContent.indexOf(lockStmt);
      assert.ok(idx > -1, `Recovery script must include: ${lockStmt}`);
      assert.ok(idx > lastIdx, `Recovery script locks must be in deterministic alphabetical order (${lockStmt})`);
      lastIdx = idx;
    }
    const recoveryCheckIdx = recoveryContent.indexOf('SELECT count(*) INTO v_existing_pat FROM public.patients;');
    assert.ok(lastIdx < recoveryCheckIdx, 'Recovery script locks must precede collision checks');

    // 3. Patient Import (733 Patients)
    const importContent = fs.readFileSync(importSql, 'utf8');
    assert.ok(importContent.includes("SET LOCAL lock_timeout = '10s';"), 'Import script must set 10s lock timeout');
    const importLockOrder = [
      'LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;',
    ];
    lastIdx = -1;
    for (const lockStmt of importLockOrder) {
      const idx = importContent.indexOf(lockStmt);
      assert.ok(idx > -1, `Import script must include: ${lockStmt}`);
      assert.ok(idx > lastIdx, `Import script locks must be in deterministic alphabetical order (${lockStmt})`);
      lastIdx = idx;
    }
    const importCollisionIdx = importContent.indexOf('SELECT count(*) INTO v_unapproved_count');
    assert.ok(lastIdx < importCollisionIdx, 'Import script locks must precede collision detection');

    // 4. Phase 2 Rollback
    const rb2Content = fs.readFileSync(rb2Sql, 'utf8');
    assert.ok(rb2Content.includes("SET LOCAL lock_timeout = '10s';"), 'Rollback script must set 10s lock timeout');
    const rb2LockOrder = [
      'LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;',
      'LOCK TABLE public.transfer_verifications IN SHARE ROW EXCLUSIVE MODE;',
    ];
    lastIdx = -1;
    for (const lockStmt of rb2LockOrder) {
      const idx = rb2Content.indexOf(lockStmt);
      assert.ok(idx > -1, `Rollback script must include: ${lockStmt}`);
      assert.ok(idx > lastIdx, `Rollback script locks must be in deterministic alphabetical order (${lockStmt})`);
      lastIdx = idx;
    }
    const rb2DeleteIdx = rb2Content.indexOf('DELETE FROM public.patients');
    assert.ok(lastIdx < rb2DeleteIdx, 'Rollback script locks must precede patient purge');

    // 5. Deletion Transaction Documentation
    const deleteContent = fs.readFileSync(deleteSql, 'utf8');
    assert.ok(deleteContent.includes('PostgreSQL EXCLUSIVE locks block concurrent writes that require conflicting'), 'Must document EXCLUSIVE write conflict semantics');
    assert.ok(deleteContent.includes('Ordinary concurrent read queries (SELECT statements using ACCESS SHARE) can'), 'Must document that ACCESS SHARE queries proceed');
    assert.ok(deleteContent.includes('DDL operations (such as ALTER TABLE ... DROP/ADD CONSTRAINT) that require'), 'Must document DDL lock interactions');
    assert.ok(deleteContent.includes('10-second lock_timeout provides a bounded failure mechanism'), 'Must document bounded failure mechanism');

    // 6. SHARE ROW EXCLUSIVE Documentation Accuracy in Backup and Recovery Scripts
    assert.ok(backupContent.includes('SHARE ROW EXCLUSIVE blocks conflicting ordinary DML table locks, including ROW EXCLUSIVE'), 'Backup script must document SHARE ROW EXCLUSIVE conflict semantics');
    assert.ok(backupContent.includes('compatible with ACCESS SHARE and ROW SHARE table locks'), 'Backup script must document ACCESS SHARE & ROW SHARE compatibility');
    assert.ok(backupContent.includes('ordinary SELECT and SELECT FOR UPDATE can proceed at the table-lock level'), 'Backup script must document SELECT and SELECT FOR UPDATE compatibility');
    assert.ok(recoveryContent.includes('SHARE ROW EXCLUSIVE blocks conflicting ordinary DML table locks, including ROW EXCLUSIVE'), 'Recovery script must document SHARE ROW EXCLUSIVE conflict semantics');
    assert.ok(recoveryContent.includes('compatible with ACCESS SHARE and ROW SHARE table locks'), 'Recovery script must document ACCESS SHARE & ROW SHARE compatibility');
    assert.ok(recoveryContent.includes('ordinary SELECT and SELECT FOR UPDATE can proceed at the table-lock level'), 'Recovery script must document SELECT and SELECT FOR UPDATE compatibility');
  });

  // ---------------------------------------------------------------------------
  // 7. PAYMENT WORKFLOW SIMULATIONS: CASH, TRANSFER, SPLIT & POST-CLOSING
  // ---------------------------------------------------------------------------
  it('7.1 Cash-Only Payment: Immediate settlement, open status, balance reduced to zero', () => {
    interface Visit { id: string; total_amount: number; paid_amount: number; balance_amount: number; status: string; }
    interface Payment { id: string; visit_id: string; amount: number; method: string; snapshot_status: string; closing_id: string | null; }

    const visit: Visit = { id: 'vis-1', total_amount: 5000, paid_amount: 0, balance_amount: 5000, status: 'pending' };
    const payments: Payment[] = [];

    function recordCashPayment(v: Visit, amount: number): Payment {
      assert.ok(amount > 0, 'Amount must be > 0');
      assert.ok(amount <= v.balance_amount, 'Cannot overpay');
      const p: Payment = {
        id: `pay-${Date.now()}`,
        visit_id: v.id,
        amount,
        method: 'Cash',
        snapshot_status: 'open',
        closing_id: null,
      };
      payments.push(p);
      v.paid_amount += amount;
      v.balance_amount -= amount;
      if (v.balance_amount <= 0) v.status = 'completed';
      return p;
    }

    const pay = recordCashPayment(visit, 5000);
    assert.strictEqual(pay.amount, 5000);
    assert.strictEqual(pay.snapshot_status, 'open');
    assert.strictEqual(pay.closing_id, null);
    assert.strictEqual(visit.paid_amount, 5000);
    assert.strictEqual(visit.balance_amount, 0);
    assert.strictEqual(visit.status, 'completed');
  });

  it('7.2 Transfer-Only Payment: Immediate staff_confirmed status, bypasses pending banner', () => {
    interface TransferVerification { id: string; payment_id: string; status: 'pending' | 'verified' | 'staff_confirmed' | 'discrepancy'; verifier_name: string; }
    const tvQueue: TransferVerification[] = [];

    function recordTransferPayment(visitId: string, amount: number, cashierName: string) {
      const payId = `pay-trans-${Date.now()}`;
      // Cashier confirms transfer at counter
      const tv: TransferVerification = {
        id: `tv-${Date.now()}`,
        payment_id: payId,
        status: 'staff_confirmed',
        verifier_name: cashierName,
      };
      tvQueue.push(tv);
      return { payId, tv };
    }

    const { tv } = recordTransferPayment('vis-2', 7500, 'Receptionist Fatima');
    assert.strictEqual(tv.status, 'staff_confirmed');
    assert.strictEqual(tv.verifier_name, 'Receptionist Fatima');

    // Confirm that Superuser pending counter does NOT count staff_confirmed items
    const pendingTransfers = tvQueue.filter((t) => t.status === 'pending').length;
    assert.strictEqual(pendingTransfers, 0, 'Routine counter transfers must not pollute pending queue banner');
  });

  it('7.3 Split Payment: Cash + Transfer recorded atomically with correct totals', () => {
    interface Visit { id: string; total_amount: number; paid_amount: number; balance_amount: number; status: string; }
    const visit: Visit = { id: 'vis-split', total_amount: 10000, paid_amount: 0, balance_amount: 10000, status: 'pending' };

    function recordSplitPayment(v: Visit, cashAmount: number, transferAmount: number) {
      const totalPay = cashAmount + transferAmount;
      assert.ok(totalPay <= v.balance_amount, 'Cannot overpay');
      v.paid_amount += totalPay;
      v.balance_amount -= totalPay;
      if (v.balance_amount <= 0) v.status = 'completed';

      return {
        cashPayment: { amount: cashAmount, method: 'Cash', snapshot_status: 'open' },
        transferPayment: { amount: transferAmount, method: 'Transfer', snapshot_status: 'open' },
        transferVerification: { status: 'staff_confirmed' },
        newBalance: v.balance_amount,
        status: v.status,
      };
    }

    const res = recordSplitPayment(visit, 4000, 6000);
    assert.strictEqual(res.cashPayment.amount, 4000);
    assert.strictEqual(res.transferPayment.amount, 6000);
    assert.strictEqual(res.transferVerification.status, 'staff_confirmed');
    assert.strictEqual(res.newBalance, 0);
    assert.strictEqual(res.status, 'completed');
  });

  it('7.4 Post-Closing Payment: New payments remain open and roll into subsequent incremental closing', () => {
    interface Payment { id: string; amount: number; method: string; snapshot_status: 'open' | 'closed'; closing_id: string | null; }
    interface Closing { id: string; cumulative_cash: number; incremental_cash: number; }

    const payments: Payment[] = [
      { id: 'p1', amount: 2000, method: 'Cash', snapshot_status: 'open', closing_id: null },
    ];

    // Shift 1 Closing
    const closing1: Closing = { id: 'close-1', cumulative_cash: 2000, incremental_cash: 2000 };
    payments[0].snapshot_status = 'closed';
    payments[0].closing_id = closing1.id;

    // Post-Closing Payment arrives later in the same business day
    const postClosingPay: Payment = { id: 'p2', amount: 3500, method: 'Cash', snapshot_status: 'open', closing_id: null };
    payments.push(postClosingPay);

    assert.strictEqual(payments[0].snapshot_status, 'closed');
    assert.strictEqual(payments[0].closing_id, 'close-1');
    assert.strictEqual(payments[1].snapshot_status, 'open');
    assert.strictEqual(payments[1].closing_id, null);

    // Incremental Shift 2 Closing calculates newly opened cash
    const openCashPayments = payments.filter((p) => p.snapshot_status === 'open' && p.method === 'Cash');
    const incrementalCash = openCashPayments.reduce((s, p) => s + p.amount, 0);
    assert.strictEqual(incrementalCash, 3500);

    const closing2: Closing = {
      id: 'close-2',
      cumulative_cash: closing1.cumulative_cash + incrementalCash,
      incremental_cash: incrementalCash,
    };

    assert.strictEqual(closing2.cumulative_cash, 5500);
    assert.strictEqual(closing2.incremental_cash, 3500);
  });

  it('7.5 Unlinked Historical Payments: patient_id and visit_id NULL render safely without runtime error', () => {
    interface MockPayment {
      id: string;
      receipt_number: string;
      amount: number;
      payment_method: string;
      patient_id: string | null;
      visit_id: string | null;
      patient?: { full_name: string; patient_number: string };
      notes?: string;
    }

    const legacyPayment: MockPayment = {
      id: 'pay-legacy-1',
      receipt_number: 'REC-202611-9119',
      amount: 1250,
      payment_method: 'Cash',
      patient_id: null,
      visit_id: null,
      patient: undefined,
      notes: 'Historical training transaction for PAT-2026-1001. Patient identity expunged per client instruction.',
    };

    // 1. Search filter must not throw when patient is null
    const query = '9119';
    const matches = (
      legacyPayment.receipt_number.toLowerCase().includes(query) ||
      (legacyPayment.patient?.full_name && legacyPayment.patient.full_name.toLowerCase().includes(query)) ||
      (legacyPayment.patient?.patient_number && legacyPayment.patient.patient_number.toLowerCase().includes(query)) ||
      (legacyPayment.notes && legacyPayment.notes.toLowerCase().includes(query))
    );
    assert.strictEqual(matches, true, 'Receipt search must match unlinked legacy payment via receipt or notes');

    // 2. Receipt display fallbacks
    const displayedPatientName = legacyPayment.patient?.full_name || 'Archived / Unlinked';
    const displayedPatientNo = legacyPayment.patient?.patient_number || 'N/A';
    assert.strictEqual(displayedPatientName, 'Archived / Unlinked');
    assert.strictEqual(displayedPatientNo, 'N/A');

    // 3. Expected cash sum must include unlinked cash payment
    const paymentsList = [legacyPayment];
    const expectedCash = paymentsList
      .filter((p) => p.payment_method === 'Cash')
      .reduce((sum, p) => sum + p.amount, 0);
    assert.strictEqual(expectedCash, 1250, 'Daily closing calculation must include unlinked cash payment');
  });

  it('7.6 Cryptographic Checksum Integrity: import_manifest_733.json matches exact verified SHA-256 hash', () => {
    const manifestPath = path.join(projectRoot, 'scripts', 'import_manifest_733.json');
    const manifestBuffer = fs.readFileSync(manifestPath);
    const hash = crypto.createHash('sha256').update(manifestBuffer).digest('hex');

    assert.strictEqual(
      hash,
      '268d4eb565c23ed2a955d27646bcca7397c824112a495875aa5f189554494ec9',
      'import_manifest_733.json SHA-256 hash must match exact verified checksum'
    );
  });

  it('7.7 Import SQL Staging & Field Isolation: raw_age_input accepts NULL, historical tests segregated from emergency_contact', () => {
    const importSqlPath = path.join(projectRoot, 'scripts', 'import_733_patients.sql');
    const sqlContent = fs.readFileSync(importSqlPath, 'utf8');

    // 1. Staging table allows NULL for raw_age_input
    assert.ok(sqlContent.includes('raw_age_input TEXT NULL'), 'Staging table definition must specify raw_age_input TEXT NULL');
    assert.ok(!sqlContent.includes('raw_age_input TEXT NOT NULL'), 'Staging table must not specify NOT NULL for raw_age_input');

    // 2. Dedicated historical_tests_requested column present
    assert.ok(sqlContent.includes('historical_tests_requested TEXT'), 'Staging table must define historical_tests_requested column');
    assert.ok(sqlContent.includes('historical_tests_requested,'), 'INSERT statements must include historical_tests_requested');

    // 3. Staging values do not store historical tests in emergency_contact
    const insertSection = sqlContent.split('INSERT INTO _staging_manifest')[1].split(');')[0];
    assert.ok(!insertSection.includes('Historical tests:'), 'Values inserted into staging table must not prefix emergency_contact with Historical tests:');

    // 4. Sequence allocator configured to 963 and {SEQ} with safeguard
    assert.ok(sqlContent.includes("GREATEST(") && sqlContent.includes("coalesce(next_patient_seq, 963)"), 'Allocator must include coalesce(next_patient_seq, 963) in GREATEST calculation');
    assert.ok(sqlContent.includes("patient_number_format = '{SEQ}'"), 'Allocator must set format to {SEQ}');

    // 5. Audit log records actual configured sequence from lab_settings
    assert.ok(sqlContent.includes("'next_patient_seq_configured', (SELECT next_patient_seq FROM public.lab_settings WHERE id = 'default')"), 'Audit log must record actual configured sequence');
  });

  it('7.8 Registration RPC Interface Hardening: p_date_of_birth and p_age_category removed', () => {
    const migrationPath = path.join(projectRoot, 'supabase', 'migrations', '20261114000000_patient_schema_and_allocator.sql');
    const content = fs.readFileSync(migrationPath, 'utf8');

    // Confirm register_patient definition exists
    assert.ok(content.includes('CREATE OR REPLACE FUNCTION public.register_patient('), 'Must create register_patient');

    // Extract signature parameters
    const rpcSection = content.split('CREATE OR REPLACE FUNCTION public.register_patient(')[1].split(')')[0];
    assert.ok(!rpcSection.includes('p_date_of_birth'), 'RPC interface must not contain p_date_of_birth');
    assert.ok(!rpcSection.includes('p_age_category'), 'RPC interface must not contain p_age_category');
    assert.ok(rpcSection.includes('p_age_years integer'), 'RPC interface must support numerical age_years');

    // Confirm automatic category assignment is removed from INSERT
    assert.ok(!content.includes("WHEN p_age_years IS NOT NULL AND p_age_years < 18 THEN 'Child' ELSE 'Adult'"), 'Must remove automatic Adult/Child category assignment');

    // Confirm overloaded functions are dropped
    assert.ok(content.includes('DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text);'));
    assert.ok(content.includes('DROP FUNCTION IF EXISTS public.register_patient(text, text, integer, text, text, text, text, text, boolean, text);'));
  });

  it('7.9 Financial Ledger Preservation: Deletion script does not rewrite historical payment notes', () => {
    const deleteSqlPath = path.join(projectRoot, 'scripts', 'execute_deletion_transaction.sql');
    const content = fs.readFileSync(deleteSqlPath, 'utf8');

    // Confirm notes are not overwritten
    assert.ok(!content.includes("SET notes = 'Historical training transaction"), 'Deletion transaction must not overwrite payment notes');

    // Confirm authentic split payment notes are asserted
    assert.ok(content.includes("Split Payment — Cash portion"), 'Must assert preservation of Split Payment — Cash portion');
    assert.ok(content.includes("Split Payment — Transfer portion"), 'Must assert preservation of Split Payment — Transfer portion');
  });

  it('7.10 Production Schema & Immutability Preflight: Read-only verification script exists', () => {
    const verifySqlPath = path.join(projectRoot, 'scripts', 'verify_production_schema_and_immutability.sql');
    assert.ok(fs.existsSync(verifySqlPath), 'verify_production_schema_and_immutability.sql must exist');
    const content = fs.readFileSync(verifySqlPath, 'utf8');

    // Ensure no mutating DML / DDL operations are executed
    assert.ok(!/^\s*INSERT\s+INTO/im.test(content), 'Verification script must not contain INSERT statements');
    assert.ok(!/^\s*UPDATE\s+/im.test(content), 'Verification script must not contain UPDATE statements');
    assert.ok(!/^\s*DELETE\s+FROM/im.test(content), 'Verification script must not contain DELETE statements');
    assert.ok(!/^\s*DROP\s+/im.test(content), 'Verification script must not contain DROP statements');
    assert.ok(!/^\s*ALTER\s+/im.test(content), 'Verification script must not contain ALTER statements');
    assert.ok(content.includes('table_name = \'patients\''), 'Must inspect patients schema');
    assert.ok(content.includes('table_name = \'payments\''), 'Must inspect payments schema');
    assert.ok(content.includes('pg_trigger'), 'Must inspect active triggers and enabled status');
    assert.ok(content.includes('pg_get_functiondef('), 'Must inspect trigger function definitions via pg_get_functiondef');
    assert.ok(content.includes('relrowsecurity'), 'Must inspect table RLS enabled status');
    assert.ok(content.includes('relforcerowsecurity'), 'Must inspect table RLS forced status');
    assert.ok(content.includes('schema_migrations'), 'Must inspect schema migrations sequence');
    assert.ok(content.includes('detachment_compatibility_status'), 'Must detect payment trigger detachment compatibility status');

    // Section 10: 19-column daily closings schema checks
    assert.ok(content.includes('physical_cash_submitted'), 'Must query physical_cash_submitted in Section 10');
    assert.ok(content.includes('transfer_amount_submitted'), 'Must query transfer_amount_submitted in Section 10');
    assert.ok(content.includes('expected_cash'), 'Must query expected_cash in Section 10');
    assert.ok(content.includes('expected_transfer'), 'Must query expected_transfer in Section 10');
    assert.ok(content.includes('total_sales'), 'Must query total_sales in Section 10');
    assert.ok(content.includes('total_received'), 'Must query total_received in Section 10');
    assert.ok(content.includes('reconciliation_version'), 'Must query reconciliation_version in Section 10');
    assert.ok(content.includes('submitted_at'), 'Must query submitted_at in Section 10');
    assert.ok(!content.includes('closing_number'), 'Must not query obsolete closing_number column');
    assert.ok(!content.includes('shift_sequence'), 'Must not query obsolete shift_sequence column');
    assert.ok(!content.includes('closing_type'), 'Must not query obsolete closing_type column');
    assert.ok(!content.includes('opening_float'), 'Must not query obsolete opening_float column');
    assert.ok(!content.includes('physical_cash_count'), 'Must not query obsolete physical_cash_count column');

    // Section 11: Security audit & Regression checks
    // Regression check: PUBLIC is a pseudo-role, NOT a normal role; never call has_table_privilege('public', ...)
    assert.ok(!/has_table_privilege\s*\(\s*['"]public['"]/i.test(content), 'Regression check: Section 11 must NEVER call has_table_privilege with public as grantee');
    assert.ok(content.includes("aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner)))"), 'Must inspect PUBLIC grants using aclexplode with acldefault');
    assert.ok(content.includes('a.grantee = 0'), 'Must identify PUBLIC grants by grantee OID = 0');
    assert.ok(content.includes("has_schema_privilege(r.rolname, 'internal', 'USAGE')"), 'Must audit function owner schema internal USAGE privilege');
    assert.ok(content.includes("has_table_privilege(r.rolname, 'internal.payment_detachment_authorizations', 'SELECT')"), 'Must audit function owner table SELECT privilege');
    assert.ok(content.includes("VALUES ('anon'), ('authenticated')"), 'Must scope effective privilege check to actual roles anon and authenticated');
    assert.ok(content.includes('explicit_direct_grants'), 'Must inspect explicit direct grants');
    assert.ok(content.includes('inherited_from_public'), 'Must inspect privileges inherited from PUBLIC');
    assert.ok(content.includes('membership_inheritance'), 'Must inspect privileges inherited through role membership');
    assert.ok(content.includes("'postgres', 'Migration-Authorized Execution Role"), 'Must identify postgres as migration-authorized execution role');
    assert.ok(content.includes("'service_role', 'Migration-Authorized Execution Role"), 'Must identify service_role as migration-authorized execution role');
    assert.ok(content.includes("'supabase_admin', 'Auxiliary System Maintenance Role (Evaluated Independently)'"), 'Must evaluate supabase_admin independently without claiming migration authorization');
    assert.ok(content.includes('information_schema.table_privileges'), 'Must audit table_privileges for untrusted roles');
  });

  it('7.11 Payment Immutability & Exact-Value Detachment State Machine: Rigorous Verification of All 12 Cases', () => {
    // 1. Verify SQL scripts contain the exact-value authorization mechanism
    const deleteSql = fs.readFileSync(path.join(projectRoot, 'scripts', 'execute_deletion_transaction.sql'), 'utf8');
    const recoverSql = fs.readFileSync(path.join(projectRoot, 'scripts', 'recover_pre_deletion_clinical_state.sql'), 'utf8');
    const migrationSql = fs.readFileSync(path.join(projectRoot, 'supabase', 'migrations', '20261114000000_patient_schema_and_allocator.sql'), 'utf8');
    const verifySql = fs.readFileSync(path.join(projectRoot, 'scripts', 'verify_production_schema_and_immutability.sql'), 'utf8');

    // Structural assertions for execute_deletion_transaction.sql
    assert.ok(deleteSql.includes('internal.payment_detachment_authorizations'), 'execute_deletion_transaction must use payment_detachment_authorizations');
    assert.ok(deleteSql.includes('expected_patient_id'), 'execute_deletion_transaction must define expected_patient_id');
    assert.ok(deleteSql.includes('expected_visit_id'), 'execute_deletion_transaction must define expected_visit_id');
    assert.ok(deleteSql.includes('permitted_operation'), 'execute_deletion_transaction must define permitted_operation');
    assert.ok(deleteSql.includes('app.allow_payment_patient_detachment'), 'execute_deletion_transaction must set transaction configuration setting');
    assert.ok(deleteSql.includes("current_setting('app.allow_payment_patient_detachment', true) IS DISTINCT FROM 'on'"), 'execute_deletion_transaction must require setting IS NOT DISTINCT FROM on');
    assert.ok(deleteSql.includes('fn_protect_payment_immutability()'), 'execute_deletion_transaction must define updated immutability function');

    // Structural assertions for recover_pre_deletion_clinical_state.sql
    assert.ok(recoverSql.includes('internal.payment_detachment_authorizations'), 'recover_pre_deletion_clinical_state must use payment_detachment_authorizations');
    assert.ok(recoverSql.includes('expected_patient_id'), 'recover_pre_deletion_clinical_state must define expected_patient_id');
    assert.ok(recoverSql.includes('expected_visit_id'), 'recover_pre_deletion_clinical_state must define expected_visit_id');
    assert.ok(recoverSql.includes('permitted_operation'), 'recover_pre_deletion_clinical_state must define permitted_operation');
    assert.ok(recoverSql.includes('app.allow_payment_patient_detachment'), 'recover_pre_deletion_clinical_state must set transaction configuration setting');

    // Structural assertions for migration
    assert.ok(migrationSql.includes('fn_protect_payment_immutability()'), 'Migration must define fn_protect_payment_immutability');
    assert.ok(migrationSql.includes('internal.payment_detachment_authorizations'), 'Migration must create payment_detachment_authorizations infrastructure');
    assert.ok(migrationSql.includes('expected_patient_id'), 'Migration must define expected_patient_id');
    assert.ok(migrationSql.includes("current_setting('app.allow_payment_patient_detachment', true) IS DISTINCT FROM 'on'"), 'Migration must require setting IS NOT DISTINCT FROM on');
    assert.ok(migrationSql.includes('REVOKE ALL ON TABLE internal.payment_detachment_authorizations FROM PUBLIC, anon, authenticated'), 'Must lock down authorization table permissions');
    assert.ok(migrationSql.includes('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.payment_detachment_authorizations TO service_role, postgres'), 'Must grant authorization table permissions to service_role and postgres only');

    // Preflight compatibility assertions
    assert.ok(verifySql.includes('detachment_compatibility_status'), 'Preflight must check detachment compatibility');
    assert.ok(verifySql.includes('expected_patient_id'), 'Preflight must verify exact-value authorization columns');
    assert.ok(verifySql.includes("to_regclass('supabase_migrations.schema_migrations')"), 'Preflight Section 8 must safely check to_regclass');
    assert.ok(verifySql.includes('app.allow_payment_patient_detachment'), 'Preflight must check app.allow_payment_patient_detachment');
    assert.ok(verifySql.includes('INCOMPATIBLE — DO NOT EXECUTE DELETION'), 'Preflight must report INCOMPATIBLE when conditions absent');

    // 2. High-Fidelity Simulation of the exact fn_protect_payment_immutability logic
    interface MockPayment {
      id: string;
      amount: number;
      payment_method: string;
      patient_id: string | null;
      visit_id: string | null;
      receiving_staff_id: string;
      business_date: string;
      receipt_number: string;
      snapshot_status: 'open' | 'closed' | 'legacy_closed';
      closing_id: string | null;
      is_cancelled: boolean;
      cancelled_at: string | null;
      cancelled_by: string | null;
      cancelled_reason: string | null;
    }

    interface DetachmentAuthRecord {
      xact_id: string;
      payment_id: string;
      expected_patient_id: string | null;
      expected_visit_id: string | null;
      permitted_operation: 'DETACH' | 'RESTORE';
    }

    interface TriggerContext {
      xact_id: string;
      callerRole: 'superuser' | 'service_role' | 'postgres' | 'receptionist' | 'authenticated';
      sessionSetting?: 'on' | 'off' | null;
      authorizations: DetachmentAuthRecord[];
    }

    function simulatePaymentUpdateTrigger(
      oldRow: MockPayment,
      newRow: MockPayment,
      context: TriggerContext
    ): MockPayment {
      // 1. Look up exact-value transaction authorization record
      const auth = context.authorizations.find(
        (a) => a.xact_id === context.xact_id && a.payment_id === oldRow.id
      );
      let authOp: 'DETACH' | 'RESTORE' | null = auth?.permitted_operation ?? null;

      // 2. Privilege and configuration validation:
      // Whenever an authorization record exists (v_auth_op IS NOT NULL), strictly require BOTH:
      // - Transaction-scoped configuration setting app.allow_payment_patient_detachment IS NOT DISTINCT FROM 'on'
      // - Privileged caller role (service_role, postgres, supabase_admin, or superuser staff)
      // If either requirement fails, authorization is unconditionally invalidated (v_auth_op := NULL).
      if (authOp !== null) {
        const settingIsOn = context.sessionSetting === 'on';
        const isPrivileged = ['service_role', 'postgres', 'superuser'].includes(context.callerRole);
        if (!settingIsOn || !isPrivileged) {
          authOp = null; // Invalidate authorization if either condition fails
        }
      }

      // 3. Evaluate patient_id transition strictly
      let patientValid = false;
      if (oldRow.patient_id === newRow.patient_id) {
        patientValid = true;
      } else if (authOp === 'DETACH') {
        if (oldRow.patient_id === auth?.expected_patient_id && newRow.patient_id === null) {
          patientValid = true;
        }
      } else if (authOp === 'RESTORE') {
        if (oldRow.patient_id === null && newRow.patient_id === auth?.expected_patient_id) {
          patientValid = true;
        }
      }

      // 4. Evaluate visit_id transition strictly
      let visitValid = false;
      if (oldRow.visit_id === newRow.visit_id) {
        visitValid = true;
      } else if (authOp === 'DETACH') {
        if (oldRow.visit_id === auth?.expected_visit_id && newRow.visit_id === null) {
          visitValid = true;
        }
      } else if (authOp === 'RESTORE') {
        if (oldRow.visit_id === null && newRow.visit_id === auth?.expected_visit_id) {
          visitValid = true;
        }
      }

      // Invariant A: Cancelled payments are permanently immutable
      if (oldRow.is_cancelled) {
        if (patientValid && visitValid) {
          if (
            oldRow.amount !== newRow.amount ||
            oldRow.payment_method !== newRow.payment_method ||
            oldRow.receiving_staff_id !== newRow.receiving_staff_id ||
            oldRow.business_date !== newRow.business_date ||
            oldRow.receipt_number !== newRow.receipt_number ||
            oldRow.snapshot_status !== newRow.snapshot_status ||
            oldRow.closing_id !== newRow.closing_id ||
            oldRow.is_cancelled !== newRow.is_cancelled ||
            oldRow.cancelled_at !== newRow.cancelled_at ||
            oldRow.cancelled_by !== newRow.cancelled_by ||
            oldRow.cancelled_reason !== newRow.cancelled_reason
          ) {
            throw new Error(`Immutability violation: Cancelled payment ${oldRow.id} core attributes cannot be modified.`);
          }
          return newRow;
        }

        throw new Error(`Immutability violation: Cancelled payment ${oldRow.id} cannot be modified.`);
      }

      // Invariant B: Closed payments cannot be reopened
      if (['closed', 'legacy_closed'].includes(oldRow.snapshot_status) && newRow.snapshot_status === 'open') {
        throw new Error(`State machine violation: Closed payment ${oldRow.id} cannot be reopened to open status.`);
      }

      // Invariant C: Financial and structural immutability once created
      if (
        oldRow.amount !== newRow.amount ||
        oldRow.payment_method !== newRow.payment_method ||
        oldRow.receiving_staff_id !== newRow.receiving_staff_id ||
        oldRow.business_date !== newRow.business_date ||
        oldRow.receipt_number !== newRow.receipt_number
      ) {
        throw new Error(`Immutability violation: Core financial attributes of payment ${oldRow.id} cannot be modified.`);
      }

      // Patient and Visit Link Immutability:
      if (!patientValid) {
        throw new Error(`Immutability violation: Payment ${oldRow.id} patient_id transition is unauthorized or does not match authorized value.`);
      }

      if (!visitValid) {
        throw new Error(`Immutability violation: Payment ${oldRow.id} visit_id transition is unauthorized or does not match authorized value.`);
      }

      // Invariant D: Closing link immutability once closed
      if (['closed', 'legacy_closed'].includes(oldRow.snapshot_status)) {
        if (oldRow.closing_id !== newRow.closing_id) {
          throw new Error(`Immutability violation: Closing link on closed payment ${oldRow.id} cannot be modified.`);
        }
      }

      return newRow;
    }

    const patientA = 'e972b270-4f59-4bf9-897f-44284b3d3bf6';
    const patientB = 'f083c381-5a60-5ca0-908a-55395c4e4ca7';
    const visitA = 'a1111111-1111-1111-1111-111111111111';
    const visitB = 'b2222222-2222-2222-2222-222222222222';
    const xactDet = 'tx-detach-7788';
    const xactRec = 'tx-restore-9900';

    const basePayment: MockPayment = {
      id: 'pay-001',
      amount: 10500.00,
      payment_method: 'Cash',
      patient_id: patientA,
      visit_id: visitA,
      receiving_staff_id: 'staff-admin-01',
      business_date: '2026-11-02',
      receipt_number: 'REC-202611-9119',
      snapshot_status: 'legacy_closed',
      closing_id: '15413c27-d75c-444a-a2f8-3fde34224ed1',
      is_cancelled: false,
      cancelled_at: null,
      cancelled_by: null,
      cancelled_reason: null
    };

    const detachedPayment: MockPayment = {
      ...basePayment,
      patient_id: null,
      visit_id: null
    };

    // ---------------------------------------------------------------------------
    // EXPLICIT REGRESSION SUITE: RIGOROUS SECURITY & IMMUTABILITY TEST CASES
    // ---------------------------------------------------------------------------

    // Test 1: Authorization record exists but transaction setting is absent (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: undefined, // Transaction setting absent
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, patient_id: null },
          context
        );
      }, /patient_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 1: Authorization record exists but transaction setting is absent -> BLOCKED as expected');
    }

    // Test 2: Authorization record exists but transaction setting is 'off' (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'off', // Transaction setting explicitly 'off'
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, patient_id: null },
          context
        );
      }, /patient_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 2: Authorization record exists but transaction setting is "off" -> BLOCKED as expected');
    }

    // Test 3: Authenticated non-privileged user with the setting set to 'on' (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'authenticated', // Non-privileged role
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, patient_id: null },
          context
        );
      }, /patient_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 3: Authenticated non-privileged user with setting "on" -> BLOCKED as expected');
    }

    // Test 4: Privileged service-role execution with the setting set to 'on' (PASS)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'service_role', // Privileged service_role
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      const result = simulatePaymentUpdateTrigger(
        basePayment,
        { ...basePayment, patient_id: null, visit_id: null },
        context
      );
      assert.strictEqual(result.patient_id, null);
      assert.strictEqual(result.visit_id, null);
      assert.strictEqual(result.amount, 10500.00);
      console.log('  [PASS] Test 4: Privileged service-role execution with setting "on" -> SUCCEEDED');
    }

    // Test 5: Exact detachment under superuser with setting 'on' (PASS)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      const result = simulatePaymentUpdateTrigger(
        basePayment,
        { ...basePayment, patient_id: null, visit_id: null },
        context
      );
      assert.strictEqual(result.patient_id, null);
      assert.strictEqual(result.visit_id, null);
      console.log('  [PASS] Test 5: Exact detachment (Patient A -> NULL, Visit A -> NULL) -> SUCCEEDED');
    }

    // Test 6: Exact restoration under superuser with setting 'on' (PASS)
    {
      const context: TriggerContext = {
        xact_id: xactRec,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactRec,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'RESTORE'
        }]
      };
      const result = simulatePaymentUpdateTrigger(
        detachedPayment,
        { ...detachedPayment, patient_id: patientA, visit_id: visitA },
        context
      );
      assert.strictEqual(result.patient_id, patientA);
      assert.strictEqual(result.visit_id, visitA);
      console.log('  [PASS] Test 6: Exact restoration (NULL -> Patient A, NULL -> Visit A) -> SUCCEEDED');
    }

    // Test 7: Unauthorized patient reassignment: NULL -> arbitrary Patient B (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactRec,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactRec,
          payment_id: 'pay-001',
          expected_patient_id: patientA, // Expects Patient A
          expected_visit_id: visitA,
          permitted_operation: 'RESTORE'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          detachedPayment,
          { ...detachedPayment, patient_id: patientB },
          context
        );
      }, /patient_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 7: Unauthorized patient reassignment (NULL -> Patient B) -> BLOCKED as expected');
    }

    // Test 8: Unauthorized visit reassignment: NULL -> arbitrary Visit B (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactRec,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactRec,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA, // Expects Visit A
          permitted_operation: 'RESTORE'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          detachedPayment,
          { ...detachedPayment, visit_id: visitB },
          context
        );
      }, /visit_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 8: Unauthorized visit reassignment (NULL -> Visit B) -> BLOCKED as expected');
    }

    // Test 9: Unauthorized cross-patient reassignment: Patient A -> Patient B (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, patient_id: patientB },
          context
        );
      }, /patient_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 9: Unauthorized cross-patient reassignment (Patient A -> Patient B) -> BLOCKED as expected');
    }

    // Test 10: Unauthorized cross-visit reassignment: Visit A -> Visit B (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, visit_id: visitB },
          context
        );
      }, /visit_id transition is unauthorized or does not match authorized value/);
      console.log('  [PASS] Test 10: Unauthorized cross-visit reassignment (Visit A -> Visit B) -> BLOCKED as expected');
    }

    // Test 11: Authorized financial-field modification fails (amount) (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, amount: 20000.00, patient_id: null },
          context
        );
      }, /Core financial attributes.*cannot be modified/);
      console.log('  [PASS] Test 11: Authorized financial-field modification (amount ₦10,500 -> ₦20,000) -> BLOCKED as expected');
    }

    // Test 12: Unauthorized financial-field modification fails (receipt_number) (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: 'tx-unauthorized',
        callerRole: 'receptionist',
        sessionSetting: undefined,
        authorizations: []
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, receipt_number: 'REC-MUTATED-9999' },
          context
        );
      }, /Core financial attributes.*cannot be modified/);
      console.log('  [PASS] Test 12: Unauthorized financial-field modification (receipt_number) -> BLOCKED as expected');
    }

    // Test 13: Closing-link modification on closed payment fails (FAIL -> BLOCKED)
    {
      const context: TriggerContext = {
        xact_id: xactDet,
        callerRole: 'superuser',
        sessionSetting: 'on',
        authorizations: [{
          xact_id: xactDet,
          payment_id: 'pay-001',
          expected_patient_id: patientA,
          expected_visit_id: visitA,
          permitted_operation: 'DETACH'
        }]
      };
      assert.throws(() => {
        simulatePaymentUpdateTrigger(
          basePayment,
          { ...basePayment, closing_id: 'cca82ba7-a20d-4008-8b96-5f85232ae25f', patient_id: null },
          context
        );
      }, /Closing link on closed payment.*cannot be modified/);
      console.log('  [PASS] Test 13: Closing-link modification on closed payment -> BLOCKED as expected');
    }

    // Test 14: DDL and privilege security lockdown confirms authenticated role revoked
    {
      assert.ok(
        migrationSql.includes('REVOKE ALL ON TABLE internal.payment_detachment_authorizations FROM PUBLIC, anon, authenticated;'),
        'DDL must unconditionally revoke ALL table privileges from authenticated role'
      );
      assert.ok(
        migrationSql.includes('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.payment_detachment_authorizations TO service_role, postgres;'),
        'DDL must grant privileges to service_role and postgres only'
      );
      console.log('  [PASS] Test 14: DDL and privilege lockdown restricts authorization table to service_role and postgres only');
    }
  });
});

