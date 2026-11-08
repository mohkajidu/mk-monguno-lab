# MK Monguno Medical Laboratory — Complete Package File Inventory

**Date:** 8 November 2026  
**Package Purpose:** Independent Technical Audit and Verification  
**Total Included Files:** 103 files across 7 structured directories  

---

## Category: 01_DELETION_AND_IMPORT

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 01_DELETION_AND_IMPORT/execute_deletion_transaction.sql | scripts/execute_deletion_transaction.sql | 56,877 | 2026-11-08T16:51:38.445Z | Active (Hardened) | Atomic deletion transaction with deterministic locking, 8 snapshot assertions, and exact-value payment detachment. |
| 2 | 01_DELETION_AND_IMPORT/import_733_patients.sql | scripts/import_733_patients.sql | 123,111 | 2026-11-08T14:13:45.618Z | Active (Hardened) | Concurrency-hardened staged idempotent upsert of 733 historical patients and allocator sequence configuration. |
| 3 | 01_DELETION_AND_IMPORT/import_manifest_733.json | scripts/import_manifest_733.json | 277,768 | 2026-11-07T16:28:39.945Z | Active (Authoritative) | Authoritative JSON manifest containing normalized clinical data for all 733 historical patients. |
| 4 | 01_DELETION_AND_IMPORT/pre_deletion_preview.sql | scripts/pre_deletion_preview.sql | 3,566 | 2026-11-08T13:38:56.459Z | Active (Diagnostic) | Read-only preview query detailing target clinical records vs preserved financial ledger rows. |
| 5 | 01_DELETION_AND_IMPORT/COMPLETE_733_PATIENT_AGE_MANIFEST.md | scripts/COMPLETE_733_PATIENT_AGE_MANIFEST.md | 58,614 | 2026-11-07T16:28:39.956Z | Active (Documentation) | Exhaustive classification and review documentation for all 733 historical patient ages. |

## Category: 02_BACKUPS

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 02_BACKUPS/capture_pre_deletion_clinical_backup.sql | scripts/capture_pre_deletion_clinical_backup.sql | 16,663 | 2026-11-08T14:41:16.641Z | Active (Hardened) | Write-blocking clinical snapshot capture script creating _backup_pre_deletion_* tables with SHA-256 integrity hashes. |
| 2 | 02_BACKUPS/capture_financial_ledger_snapshot.sql | scripts/capture_financial_ledger_snapshot.sql | 15,101 | 2026-11-08T14:20:22.272Z | Active (Hardened) | Immutable snapshot capture of 7 payments (₦29,000.00), 4 transfer verifications, and 5 daily closings under REPEATABLE READ isolation. |
| 3 | 02_BACKUPS/verify_financial_ledger_integrity.sql | scripts/verify_financial_ledger_integrity.sql | 17,219 | 2026-11-08T14:01:35.561Z | Active (Audit) | Field-by-field verification query comparing live database against pre-deletion financial snapshots. |
| 4 | 02_BACKUPS/verify_production_schema_and_immutability.sql | scripts/verify_production_schema_and_immutability.sql | 32,785 | 2026-11-08T15:10:45.225Z | Active (Audited Preflight) | Comprehensive read-only production preflight inspecting schema, triggers, RLS, 19-column daily closings, and Section 11 security/privileges. |

## Category: 03_ROLLBACK_AND_RECOVERY

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 03_ROLLBACK_AND_RECOVERY/recover_pre_deletion_clinical_state.sql | scripts/recover_pre_deletion_clinical_state.sql | 48,958 | 2026-11-08T14:41:16.844Z | Active (Hardened) | Disaster recovery script restoring pre-deletion clinical records from backup tables and re-linking payments. |
| 2 | 03_ROLLBACK_AND_RECOVERY/rollback_phase1_pre_import_schema.sql | scripts/rollback_phase1_pre_import_schema.sql | 14,892 | 2026-11-08T11:59:17.181Z | Active (Rollback) | Rollback script reverting pre-import schema changes, indexes, and restoring strict original trigger function. |
| 3 | 03_ROLLBACK_AND_RECOVERY/rollback_phase2_imported_data.sql | scripts/rollback_phase2_imported_data.sql | 19,475 | 2026-11-08T14:14:14.061Z | Active (Hardened) | Phase 2 rollback script verifying zero downstream clinical dependencies and safely purging 733 imported patients. |
| 4 | 03_ROLLBACK_AND_RECOVERY/rollback_phase3_frontend.ps1 | scripts/rollback_phase3_frontend.ps1 | 1,080 | 2026-11-06T14:10:25.105Z | Active (Operational) | PowerShell script for reverting frontend assets and build distribution. |
| 5 | 03_ROLLBACK_AND_RECOVERY/OPTION_A_FORWARD_COMPATIBLE_ROLLBACK.sql | OPTION_A_FORWARD_COMPATIBLE_ROLLBACK.sql | 23,958 | 2026-11-05T14:59:25.923Z | Historical (Option A) | Historical rollback script for Option A multiple daily closings schema. |
| 6 | 03_ROLLBACK_AND_RECOVERY/OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql | OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql | 32,400 | 2026-11-05T22:39:04.157Z | Historical (Option A) | Historical production-compatible rollback script for Option A closing reconciliation. |

## Category: 04_SCHEMA_AND_MIGRATIONS

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 04_SCHEMA_AND_MIGRATIONS/20261025000000_init_lab_system.sql | supabase/migrations/20261025000000_init_lab_system.sql | 16,805 | 2026-10-25T13:23:02.969Z | Active (Migration) | Initial database schema: profiles, patients, visits, test catalogue, results, payments, daily closings. |
| 2 | 04_SCHEMA_AND_MIGRATIONS/20261027000000_security_hardening.sql | supabase/migrations/20261027000000_security_hardening.sql | 65,607 | 2026-10-27T17:50:51.413Z | Active (Migration) | Initial security hardening: RLS policies, audit logs table, and trigger foundations. |
| 3 | 04_SCHEMA_AND_MIGRATIONS/20261104000000_add_visit_nonce.sql | supabase/migrations/20261104000000_add_visit_nonce.sql | 2,254 | 2026-10-27T16:06:17.546Z | Active (Migration) | Adds visit nonce for idempotent encounter submission and payment verification. |
| 4 | 04_SCHEMA_AND_MIGRATIONS/20261105000000_add_transactional_rpcs_and_security.sql | supabase/migrations/20261105000000_add_transactional_rpcs_and_security.sql | 26,937 | 2026-10-27T17:29:25.725Z | Active (Migration) | Adds transactional payment, cancellation, and order update RPCs. |
| 5 | 04_SCHEMA_AND_MIGRATIONS/20261106000000_add_register_patient_rpc.sql | supabase/migrations/20261106000000_add_register_patient_rpc.sql | 4,576 | 2026-10-28T16:24:35.905Z | Active (Migration) | Adds atomic patient registration RPC with sequence allocator locking. |
| 6 | 04_SCHEMA_AND_MIGRATIONS/20261107000000_add_record_split_payment_rpc.sql | supabase/migrations/20261107000000_add_record_split_payment_rpc.sql | 8,741 | 2026-10-28T17:52:19.167Z | Active (Migration) | Adds atomic split payment (Cash + Transfer) RPC. |
| 7 | 04_SCHEMA_AND_MIGRATIONS/20261108000000_add_closing_split_fields.sql | supabase/migrations/20261108000000_add_closing_split_fields.sql | 13,906 | 2026-10-31T02:11:28.590Z | Active (Migration) | Adds separate physical cash and transfer fields to daily closings. |
| 8 | 04_SCHEMA_AND_MIGRATIONS/20261109000000_client_requirements_hardening.sql | supabase/migrations/20261109000000_client_requirements_hardening.sql | 9,770 | 2026-11-01T20:24:57.021Z | Active (Migration) | Client requirements hardening: payment cancellation constraints and audit log triggers. |
| 9 | 04_SCHEMA_AND_MIGRATIONS/20261110000000_allow_multiple_daily_closings.sql | supabase/migrations/20261110000000_allow_multiple_daily_closings.sql | 7,163 | 2026-11-02T15:16:55.898Z | Active (Migration) | Option A: allows multiple incremental daily closings on same business date. |
| 10 | 04_SCHEMA_AND_MIGRATIONS/20261111000000_staff_catalogue_perms_and_result_approval.sql | supabase/migrations/20261111000000_staff_catalogue_perms_and_result_approval.sql | 16,641 | 2026-11-03T01:42:35.210Z | Active (Migration) | Restricts test catalogue updates to superusers and adds result review lifecycle. |
| 11 | 04_SCHEMA_AND_MIGRATIONS/20261112000000_correct_staff_catalogue_perms_and_lifecycle.sql | supabase/migrations/20261112000000_correct_staff_catalogue_perms_and_lifecycle.sql | 5,667 | 2026-11-03T01:42:53.432Z | Active (Migration) | Corrections for staff catalogue permissions and results lifecycle RLS. |
| 12 | 04_SCHEMA_AND_MIGRATIONS/20261113000000_enforce_test_results_draft_ownership.sql | supabase/migrations/20261113000000_enforce_test_results_draft_ownership.sql | 4,325 | 2026-11-03T02:12:12.868Z | Active (Migration) | Enforces draft result technician ownership and prevents unauthorized modification. |
| 13 | 04_SCHEMA_AND_MIGRATIONS/20261114000000_patient_schema_and_allocator.sql | supabase/migrations/20261114000000_patient_schema_and_allocator.sql | 22,075 | 2026-11-08T16:19:39.526Z | Active (Patient Replacement) | Phase 1 migration: patient schema extensions, pg_trgm indexes, internal detachment authorizations, hardened payment immutability function. |
| 14 | 04_SCHEMA_AND_MIGRATIONS/20261115000000_streamline_transfer_payment.sql | supabase/migrations/20261115000000_streamline_transfer_payment.sql | 9,915 | 2026-11-06T14:10:30.387Z | Active (Migration) | Streamlines bank transfer payment recording with staff_confirmed initial status. |
| 15 | 04_SCHEMA_AND_MIGRATIONS/OPTION_A_DEFINITIVE_MIGRATION.sql | OPTION_A_DEFINITIVE_MIGRATION.sql | 44,332 | 2026-11-05T14:59:25.922Z | Historical (Root SQL) | Definitive standalone migration script for Option A closing schema. |
| 16 | 04_SCHEMA_AND_MIGRATIONS/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql | OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql | 53,577 | 2026-11-05T23:50:01.113Z | Historical (Root SQL) | Production-compatible version of Option A multiple daily closings migration. |
| 17 | 04_SCHEMA_AND_MIGRATIONS/OPTION_A_SECURITY_HARDENING.sql | OPTION_A_SECURITY_HARDENING.sql | 4,350 | 2026-11-06T01:03:30.131Z | Historical (Root SQL) | Security hardening script for daily closings RLS policies and role restrictions. |
| 18 | 04_SCHEMA_AND_MIGRATIONS/proposals_20261027000000_security_hardening_transaction_wrapped.sql | proposals/20261027000000_security_hardening_transaction_wrapped.sql | 65,625 | 2026-10-29T15:31:31.696Z | Historical (Proposal) | Alternative transaction-wrapped security hardening proposal. |
| 19 | 04_SCHEMA_AND_MIGRATIONS/proposals_proposed_20261025000000_init_lab_system_v2.sql | proposals/proposed_20261025000000_init_lab_system_v2.sql | 18,588 | 2026-10-29T13:48:34.208Z | Historical (Proposal) | Alternative initial schema proposal v2. |
| 20 | 04_SCHEMA_AND_MIGRATIONS/supabase_functions_admin-create-staff_index.ts | supabase/functions/admin-create-staff/index.ts | 10,083 | 2026-11-03T00:37:15.184Z | Active (Edge Function) | Supabase Edge Function for provisioning staff users with profile synchronization. |
| 21 | 04_SCHEMA_AND_MIGRATIONS/supabase_testing_01_preflight.sql | supabase/testing/01_preflight.sql | 8,095 | 2026-10-27T15:00:51.653Z | Historical (Testing) | Early preflight SQL testing script. |
| 22 | 04_SCHEMA_AND_MIGRATIONS/supabase_testing_02_security_tests.sql | supabase/testing/02_security_tests.sql | 40,160 | 2026-10-27T17:54:31.328Z | Historical (Testing) | Early SQL security testing harness. |
| 23 | 04_SCHEMA_AND_MIGRATIONS/supabase_testing_03_concurrency_test_plan.md | supabase/testing/03_concurrency_test_plan.md | 16,599 | 2026-10-27T17:50:52.577Z | Historical (Testing) | Test plan for concurrency verification. |

## Category: 05_APPLICATION_COMPATIBILITY

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 05_APPLICATION_COMPATIBILITY/package.json | package.json | 676 | 2026-10-28T13:31:49.335Z | Active (Config) | NPM package configuration, dependencies, and test scripts. |
| 2 | 05_APPLICATION_COMPATIBILITY/package-lock.json | package-lock.json | 54,720 | 2026-10-25T13:21:39.155Z | Active (Config) | Lockfile for reproducible dependency tree. |
| 3 | 05_APPLICATION_COMPATIBILITY/tsconfig.json | tsconfig.json | 119 | 2026-10-25T13:18:23.532Z | Active (Config) | TypeScript base configuration. |
| 4 | 05_APPLICATION_COMPATIBILITY/tsconfig.app.json | tsconfig.app.json | 655 | 2026-10-25T13:18:23.489Z | Active (Config) | TypeScript application compilation options. |
| 5 | 05_APPLICATION_COMPATIBILITY/tsconfig.node.json | tsconfig.node.json | 558 | 2026-10-25T13:18:23.575Z | Active (Config) | TypeScript build tooling options. |
| 6 | 05_APPLICATION_COMPATIBILITY/vite.config.ts | vite.config.ts | 161 | 2026-10-25T13:18:24.820Z | Active (Config) | Vite bundler configuration. |
| 7 | 05_APPLICATION_COMPATIBILITY/src_lib_dataAccess.ts | src/lib/dataAccess.ts | 17,369 | 2026-11-07T16:15:23.998Z | Active (App Core) | Data access layer mediating Supabase RPC calls with safe fallback. |
| 8 | 05_APPLICATION_COMPATIBILITY/src_lib_store.ts | src/lib/store.ts | 82,762 | 2026-11-07T16:15:32.010Z | Active (App Core) | Global application state store managing patients, visits, orders, payments, closings. |
| 9 | 05_APPLICATION_COMPATIBILITY/src_lib_calculations.ts | src/lib/calculations.ts | 4,455 | 2026-10-31T01:57:35.204Z | Active (App Core) | Financial calculations for cash, transfer, totals, rounding, and discrepancies. |
| 10 | 05_APPLICATION_COMPATIBILITY/src_lib_supabase.ts | src/lib/supabase.ts | 1,126 | 2026-10-28T16:28:49.215Z | Active (App Core) | Supabase client initializer and environment configuration. |
| 11 | 05_APPLICATION_COMPATIBILITY/src_lib_docxParser.ts | src/lib/docxParser.ts | 9,237 | 2026-10-25T14:21:22.399Z | Active (App Core) | Word document parser for patient registration import. |
| 12 | 05_APPLICATION_COMPATIBILITY/src_types_index.ts | src/types/index.ts | 6,717 | 2026-11-07T14:14:49.050Z | Active (App Core) | TypeScript type definitions for clinical, financial, closing, and profile entities. |
| 13 | 05_APPLICATION_COMPATIBILITY/src_types_mammoth.d.ts | src/types/mammoth.d.ts | 504 | 2026-10-25T13:23:33.200Z | Active (App Core) | Type definitions for Mammoth Word doc parser. |
| 14 | 05_APPLICATION_COMPATIBILITY/src_components_patients_PatientManagement.tsx | src/components/patients/PatientManagement.tsx | 35,297 | 2026-11-07T16:15:23.678Z | Active (UI Component) | Patient registration, search, multi-field matching, and sequence allocation interface. |
| 15 | 05_APPLICATION_COMPATIBILITY/src_components_import_WordDocImporter.tsx | src/components/import/WordDocImporter.tsx | 18,988 | 2026-10-30T01:24:39.635Z | Active (UI Component) | Historical patient document importer with duplicate detection. |
| 16 | 05_APPLICATION_COMPATIBILITY/src_components_payments_PaymentManager.tsx | src/components/payments/PaymentManager.tsx | 33,695 | 2026-11-06T14:39:58.987Z | Active (UI Component) | Payment recording, split payments, cancellation, and transfer verification. |
| 17 | 05_APPLICATION_COMPATIBILITY/src_components_visits_VisitOrderManager.tsx | src/components/visits/VisitOrderManager.tsx | 36,411 | 2026-11-06T13:58:08.924Z | Active (UI Component) | Patient visit and test order entry management. |
| 18 | 05_APPLICATION_COMPATIBILITY/src_components_results_ResultsManager.tsx | src/components/results/ResultsManager.tsx | 27,837 | 2026-11-03T01:08:27.184Z | Active (UI Component) | Result entry, approval, release, and amendment lifecycle workflow. |
| 19 | 05_APPLICATION_COMPATIBILITY/src_components_results_DiagnosticReportModal.tsx | src/components/results/DiagnosticReportModal.tsx | 10,906 | 2026-11-06T13:58:06.289Z | Active (UI Component) | Diagnostic report generation with clinical age fallback. |
| 20 | 05_APPLICATION_COMPATIBILITY/src_components_closing_NormalStaffClosingModal.tsx | src/components/closing/NormalStaffClosingModal.tsx | 14,159 | 2026-11-02T15:20:11.293Z | Active (UI Component) | Blind physical cash submission modal for normal staff. |
| 21 | 05_APPLICATION_COMPATIBILITY/src_components_closing_SuperuserClosingReconciliation.tsx | src/components/closing/SuperuserClosingReconciliation.tsx | 29,648 | 2026-11-02T15:24:55.051Z | Active (UI Component) | Daily closing verification and reconciliation dashboard for superusers. |
| 22 | 05_APPLICATION_COMPATIBILITY/src_components_catalogue_TestCatalogueManager.tsx | src/components/catalogue/TestCatalogueManager.tsx | 36,544 | 2026-11-03T01:18:37.357Z | Active (UI Component) | Test catalogue price management with immutable price history. |
| 23 | 05_APPLICATION_COMPATIBILITY/src_components_dashboard_SuperuserDashboard.tsx | src/components/dashboard/SuperuserDashboard.tsx | 43,457 | 2026-11-06T14:39:58.735Z | Active (UI Component) | Administrative dashboard for revenue, audits, and clinical activity. |
| 24 | 05_APPLICATION_COMPATIBILITY/src_components_settings_LabSettingsModal.tsx | src/components/settings/LabSettingsModal.tsx | 8,470 | 2026-10-30T01:21:46.947Z | Active (UI Component) | Lab settings configuration modal (patient numbering format, sequence, lab info). |
| 25 | 05_APPLICATION_COMPATIBILITY/src_components_staff_StaffManager.tsx | src/components/staff/StaffManager.tsx | 35,855 | 2026-11-03T00:40:24.885Z | Active (UI Component) | Staff account provisioning and role management. |
| 26 | 05_APPLICATION_COMPATIBILITY/src_components_auth_LoginScreen.tsx | src/components/auth/LoginScreen.tsx | 19,987 | 2026-11-01T15:01:00.182Z | Active (UI Component) | Staff authentication screen. |
| 27 | 05_APPLICATION_COMPATIBILITY/src_components_auth_PasswordUpdateModal.tsx | src/components/auth/PasswordUpdateModal.tsx | 7,276 | 2026-10-29T19:28:35.184Z | Active (UI Component) | User password reset and update modal. |
| 28 | 05_APPLICATION_COMPATIBILITY/src_components_audit_AuditLogViewer.tsx | src/components/audit/AuditLogViewer.tsx | 7,899 | 2026-10-30T01:24:06.846Z | Active (UI Component) | Audit log viewer for immutable system events. |
| 29 | 05_APPLICATION_COMPATIBILITY/src_components_layout_Header.tsx | src/components/layout/Header.tsx | 9,549 | 2026-10-30T01:16:33.334Z | Active (UI Component) | Application header with user profile and navigation controls. |
| 30 | 05_APPLICATION_COMPATIBILITY/src_App.tsx | src/App.tsx | 20,927 | 2026-11-02T12:08:34.490Z | Active (App Root) | Root application component with tab navigation and state routing. |
| 31 | 05_APPLICATION_COMPATIBILITY/src_main.tsx | src/main.tsx | 209 | 2026-10-25T14:05:57.962Z | Active (Entry Point) | Vite React application entry point. |
| 32 | 05_APPLICATION_COMPATIBILITY/tests_acceptance_test.ts | tests/acceptance_test.ts | 131,046 | 2026-11-07T16:15:37.131Z | Active (Test Harness) | 48 acceptance tests for financial, closing, result lifecycle, and access control. |
| 33 | 05_APPLICATION_COMPATIBILITY/tests_patient_import_and_workflow.test.ts | tests/patient_import_and_workflow.test.ts | 70,209 | 2026-11-08T15:10:45.727Z | Active (Test Harness) | 26 pre-implementation verification tests for import, sequence allocator, and trigger state machines. |
| 34 | 05_APPLICATION_COMPATIBILITY/tests_dataAccess.test.ts | tests/dataAccess.test.ts | 2,327 | 2026-10-28T17:41:45.975Z | Historical (Test) | Unit tests for data access layer. |

## Category: 06_AUDIT_REPORTS_AND_EVIDENCE

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 06_AUDIT_REPORTS_AND_EVIDENCE/PATIENT_REPLACEMENT_PACKAGE_FINAL_AUDIT_REPORT.md | C:/Users/MOHAMMED KAJIDU/.gemini/antigravity/brain/a90efd06-b57b-4a75-97ef-92020f31042a/PATIENT_REPLACEMENT_PACKAGE_FINAL_AUDIT_REPORT.md | 15,737 | 2026-11-08T15:09:53.632Z | Active (Current Audit) | Authoritative audit report for the latest hardened patient replacement package with cryptographic checksums. |
| 2 | 06_AUDIT_REPORTS_AND_EVIDENCE/CLIENT_REQUIREMENTS_IMPLEMENTATION_REPORT.md | CLIENT_REQUIREMENTS_IMPLEMENTATION_REPORT.md | 19,749 | 2026-11-03T00:13:10.770Z | Historical Report | Implementation report detailing client requirement compliance. |
| 3 | 06_AUDIT_REPORTS_AND_EVIDENCE/FINAL_CLIENT_REQUIREMENTS_GAP_AUDIT.md | FINAL_CLIENT_REQUIREMENTS_GAP_AUDIT.md | 19,806 | 2026-11-03T00:20:58.802Z | Historical Report | Gap audit analyzing client requirements vs codebase state. |
| 4 | 06_AUDIT_REPORTS_AND_EVIDENCE/DATA_MIGRATION_PLAN.md | DATA_MIGRATION_PLAN.md | 5,934 | 2026-10-28T15:23:25.054Z | Historical Report | High-level data migration plan. |
| 5 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_FINAL_MIGRATION_CORRECTION_REPORT.md | OPTION_A_FINAL_MIGRATION_CORRECTION_REPORT.md | 12,642 | 2026-11-05T23:51:23.441Z | Historical Report | Option A final migration correction report. |
| 6 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_FINAL_PRODUCTION_DEPLOYMENT_RUNBOOK.md | OPTION_A_FINAL_PRODUCTION_DEPLOYMENT_RUNBOOK.md | 18,634 | 2026-11-06T00:07:57.049Z | Historical Report | Option A production deployment runbook. |
| 7 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_FINAL_READ_ONLY_PRODUCTION_PREFLIGHT.md | OPTION_A_FINAL_READ_ONLY_PRODUCTION_PREFLIGHT.md | 43,242 | 2026-11-05T23:26:01.364Z | Historical Report | Option A read-only production preflight report. |
| 8 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_LEGACY_PAYMENT_LINKAGE_DECISION.md | OPTION_A_LEGACY_PAYMENT_LINKAGE_DECISION.md | 14,427 | 2026-11-05T23:47:01.693Z | Historical Report | Option A payment linkage decision record. |
| 9 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_PRE_DEPLOYMENT_BACKUP_REPORT.md | OPTION_A_PRE_DEPLOYMENT_BACKUP_REPORT.md | 11,997 | 2026-11-06T00:00:14.207Z | Historical Report | Option A pre-deployment backup verification report. |
| 10 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_PRODUCTION_CORRECTION_REPORT.md | OPTION_A_PRODUCTION_CORRECTION_REPORT.md | 18,634 | 2026-11-05T16:08:11.344Z | Historical Report | Option A production correction report. |
| 11 | 06_AUDIT_REPORTS_AND_EVIDENCE/OPTION_A_TARGETED_FINAL_VERIFICATION.md | OPTION_A_TARGETED_FINAL_VERIFICATION.md | 24,877 | 2026-11-05T23:40:20.804Z | Historical Report | Option A targeted final verification report. |
| 12 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_1_AUTH_HARDENING_REPORT.md | PHASE_1_AUTH_HARDENING_REPORT.md | 10,037 | 2026-10-29T19:41:05.676Z | Historical Report | Phase 1 authentication hardening report. |
| 13 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_1_INTEGRATION_REPORT.md | PHASE_1_INTEGRATION_REPORT.md | 9,358 | 2026-10-28T16:48:57.301Z | Historical Report | Phase 1 integration report. |
| 14 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_2_DEPLOYMENT_READINESS_REPORT.md | PHASE_2_DEPLOYMENT_READINESS_REPORT.md | 20,100 | 2026-10-29T20:19:31.984Z | Historical Report | Phase 2 deployment readiness report. |
| 15 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_2_STAFF_PROVISIONING_REPORT.md | PHASE_2_STAFF_PROVISIONING_REPORT.md | 14,176 | 2026-10-29T19:58:33.603Z | Historical Report | Phase 2 staff provisioning report. |
| 16 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_4_1_REVIEW.md | PHASE_4_1_REVIEW.md | 7,177 | 2026-10-28T19:07:37.714Z | Historical Report | Phase 4.1 review document. |
| 17 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_5_6_RECOVERY_AND_MIGRATION_PREFLIGHT.md | PHASE_5_6_RECOVERY_AND_MIGRATION_PREFLIGHT.md | 15,580 | 2026-10-29T12:57:15.191Z | Historical Report | Phase 5 and 6 recovery and preflight plan. |
| 18 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_6_0_MIGRATION_EXECUTION_PLAN.md | PHASE_6_0_MIGRATION_EXECUTION_PLAN.md | 22,763 | 2026-10-29T13:05:51.553Z | Historical Report | Phase 6.0 migration execution plan. |
| 19 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_6_1_DEPLOYMENT_PLAN_VALIDATION.md | PHASE_6_1_DEPLOYMENT_PLAN_VALIDATION.md | 18,765 | 2026-10-29T13:16:37.317Z | Historical Report | Phase 6.1 deployment plan validation. |
| 20 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_6_INVESTIGATION_REPORT.md | PHASE_6_INVESTIGATION_REPORT.md | 15,551 | 2026-10-29T14:21:47.319Z | Historical Report | Phase 6 investigation report. |
| 21 | 06_AUDIT_REPORTS_AND_EVIDENCE/PHASE_6_MIGRATION_1_SECURITY_REVIEW.md | PHASE_6_MIGRATION_1_SECURITY_REVIEW.md | 16,420 | 2026-10-29T13:34:02.557Z | Historical Report | Phase 6 Migration 1 security review. |
| 22 | 06_AUDIT_REPORTS_AND_EVIDENCE/PRODUCTION_DEPLOYMENT_PREFLIGHT.md | PRODUCTION_DEPLOYMENT_PREFLIGHT.md | 12,298 | 2026-10-28T18:50:34.608Z | Historical Report | Production deployment preflight report. |
| 23 | 06_AUDIT_REPORTS_AND_EVIDENCE/PRODUCTION_MIGRATION_AUDIT.md | PRODUCTION_MIGRATION_AUDIT.md | 34,513 | 2026-10-28T18:44:51.098Z | Historical Report | Production migration audit document. |
| 24 | 06_AUDIT_REPORTS_AND_EVIDENCE/PRODUCTION_MIGRATION_DEPLOYMENT_GUIDE.md | PRODUCTION_MIGRATION_DEPLOYMENT_GUIDE.md | 17,773 | 2026-10-29T15:25:17.421Z | Historical Report | Production migration deployment guide. |
| 25 | 06_AUDIT_REPORTS_AND_EVIDENCE/PRODUCTION_MIGRATION_RUNBOOK.md | PRODUCTION_MIGRATION_RUNBOOK.md | 16,783 | 2026-10-28T19:07:03.572Z | Historical Report | Production migration runbook. |
| 26 | 06_AUDIT_REPORTS_AND_EVIDENCE/PRODUCTION_SCHEMA_DIAGNOSTIC_REVIEW_V15.md | PRODUCTION_SCHEMA_DIAGNOSTIC_REVIEW_V15.md | 90,726 | 2026-11-04T15:19:01.593Z | Historical Report | Production schema diagnostic review v15. |
| 27 | 06_AUDIT_REPORTS_AND_EVIDENCE/PROJECT_COMPLETION_REPORT.md | PROJECT_COMPLETION_REPORT.md | 13,499 | 2026-10-28T13:32:37.303Z | Historical Report | Project completion report. |
| 28 | 06_AUDIT_REPORTS_AND_EVIDENCE/supabase_SECURITY_MIGRATION_REVIEW.md | supabase/SECURITY_MIGRATION_REVIEW.md | 18,419 | 2026-10-27T17:50:52.677Z | Historical Report | Supabase security migration review document. |

## Category: 07_HANDOVER_DOCUMENTATION

| # | Relative Path (In Package) | Original Source Path | File Size (Bytes) | Last Modified (UTC) | Status | Relevance & Role |
| :-: | :--- | :--- | :-: | :---: | :---: | :--- |
| 1 | 07_HANDOVER_DOCUMENTATION/PRODUCTION_BASELINE_AND_REQUIREMENTS.md | PRODUCTION_BASELINE_AND_REQUIREMENTS.md | 7844 | 2026-11-08T17:16:42.185Z | Active (Handover) | Definitive baseline specification: clinical records (2 patients, 6 visits, 8 orders, 4 results), financial invariants (7 payments, ₦29,000.00, 4 transfers, 5 closings), and allocator sequence requirements (1003). |
| 2 | 07_HANDOVER_DOCUMENTATION/PACKAGE_FILE_INVENTORY.md | PACKAGE_FILE_INVENTORY.md | 28,218 | 2026-11-08T17:17:13.263Z | Active (Handover) | Complete itemized inventory of all 103 package files with byte sizes, timestamps, lifecycle status, and missing-evidence audit. |
| 3 | 07_HANDOVER_DOCUMENTATION/PACKAGE_HANDOVER_REPORT.md | PACKAGE_HANDOVER_REPORT.md | 18,213 | 2026-11-08T17:18:42.337Z | Active (Handover) | Comprehensive technical handover report detailing architecture, RPC interfaces, known discrepancies (6 visits vs 5 script preconditions), dependencies, and review points. |

---

## Explicit Audit of Missing or Unavailable Expected Evidence

During the preparation of this package, all repository paths and artifact directories were searched. The following items are explicitly recorded as missing or not present in the workspace:

1. **Full Production Database Dump (.dump / .sql):**
   - **Status:** NOT PRESENT in workspace repository.
   - **Impact:** Live database records are audited via read-only SQL scripts (erify_production_schema_and_immutability.sql, pre_deletion_preview.sql) rather than an offline snapshot dump.
   - **Requirement for Auditor:** Independent auditor must execute read-only preflight queries against production or request an offline pg_dump from the database administrator.

2. **Supabase Environment Secrets (.env, .env.production):**
   - **Status:** INTENTIONALLY EXCLUDED per security compliance policy.
   - **Impact:** Package contains only public client initializer (src/lib/supabase.ts) and .env.example template.

3. **Individual Migration Files for Obsolete Intermediary Versions:**
   - **Status:** Previous draft versions 20261111000000_staff_catalogue_perms_and_results_access.sql and 20261113000000_enforce_test_results_draft_owner_update.sql are absent.
   - **Active Counterparts:** The canonical versions are present as 20261111000000_staff_catalogue_perms_and_result_approval.sql and 20261113000000_enforce_test_results_draft_ownership.sql.

