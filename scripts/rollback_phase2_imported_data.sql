-- =============================================================================
-- Script: scripts/rollback_phase2_imported_data.sql
-- Description:
--   Rollback script for Phase 2 (Imported Data).
--   PURGES the 733 imported Excel patients ONLY after strict precondition checks:
--   - Asserts exactly 733 imported patients exist in public.patients.
--   - VERIFIES THE COMPLETE SET OF ALL 733 PATIENT NUMBERS (zero missing, zero unexpected).
--   - CHECKS FOR ACTIVE CLINICAL & FINANCIAL DEPENDENT ENCOUNTERS:
--     Aborts immediately if ANY imported patient has acquired visits, test orders,
--     test results, result revisions, payments, or transfer verifications.
--   - Restores all captured columns of lab_settings from pre-migration backup.
--
-- DISASTER RECOVERY SEQUENCE & SCHEMA INDEPENDENCE:
--   - Phase 2 rollback purges only imported patient data.
--   - It DOES NOT depend on any schema objects that Phase 1 rollback modifies or removes
--     (such as trigram indexes or allocator functions).
--   - It DOES NOT restore the original 2 legacy training patients (LAB-2026-1001 and LAB-2026-1002)
--     or their clinical history.
--   - Complete recovery sequence to revert to pre-deletion legacy database state:
--     Step 1: Execute scripts/rollback_phase2_imported_data.sql (this script) to purge imported patients.
--     Step 2: Execute scripts/recover_pre_deletion_clinical_state.sql to restore the 2 legacy
--             patients, 5 visits, 7 ordered tests, 3 results, revisions, and reconnect 7 payments (₦29,000.00).
--     Step 3: (Optional) Execute scripts/rollback_phase1_pre_import_schema.sql to revert allocator logic.
--     Note: Step 2 recovery operates on core clinical tables and does NOT require Phase 1 schema additions.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set local lock_timeout to 10s to safely abort if locks cannot be acquired.
-- Acquire write-blocking locks in deterministic alphabetical order immediately
-- after BEGIN and before staging table creation, dependency checks,
-- patient deletions, or allocator restoration.
--
-- Concurrency & Lock Modes:
-- Uses SHARE ROW EXCLUSIVE on all 8 affected clinical, settings, and financial tables:
--   - lab_settings, ordered_tests, patient_visits, patients, payments,
--     result_revisions, test_results, transfer_verifications
-- Strictly prevents concurrent patient registrations, visit creation, test orders,
-- results, payments, or sequence alterations during rollback, while allowing
-- ordinary concurrent read queries (SELECT with ACCESS SHARE) to proceed.
-- -----------------------------------------------------------------------------
SET LOCAL lock_timeout = '10s';

LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.transfer_verifications IN SHARE ROW EXCLUSIVE MODE;

-- -----------------------------------------------------------------------------
-- 1. Create Staging Table with the Complete Expected Set of 733 Patient Numbers
-- -----------------------------------------------------------------------------
CREATE TEMP TABLE _expected_imported_patient_numbers (
  patient_number TEXT PRIMARY KEY
) ON COMMIT DROP;

INSERT INTO _expected_imported_patient_numbers (patient_number) VALUES
  ('200'), ('201'), ('202'), ('203'), ('204'), ('205'), ('206'), ('207'), ('208'), ('209'),
  ('210'), ('211'), ('212'), ('213'), ('214'), ('215'), ('216'), ('217'), ('218'), ('219'),
  ('220'), ('221'), ('222'), ('223'), ('224'), ('225'), ('226'), ('227'), ('228'), ('229'),
  ('230'), ('231'), ('232'), ('233'), ('234'), ('235'), ('236'), ('237'), ('238'), ('239'),
  ('240'), ('241'), ('242'), ('243'), ('244'), ('245'), ('246'), ('247'), ('248'), ('249'),
  ('250'), ('251'), ('252'), ('253'), ('254'), ('255'), ('256'), ('257'), ('258'), ('259'),
  ('260'), ('261'), ('262'), ('263'), ('264'), ('265'), ('266'), ('267'), ('268'), ('269'),
  ('270'), ('271'), ('272'), ('273'), ('274'), ('275'), ('276'), ('277'), ('278'), ('279'),
  ('280'), ('281'), ('282'), ('283'), ('284'), ('285'), ('286'), ('287'), ('288'), ('289'),
  ('290'), ('291'), ('292'), ('293'), ('294'), ('295'), ('296'), ('297'), ('298'), ('299'),
  ('300'), ('301'), ('302'), ('303'), ('304'), ('305'), ('306'), ('307'), ('308'), ('309'),
  ('310'), ('311'), ('312'), ('313'), ('314'), ('315'), ('316'), ('317'), ('318'), ('319'),
  ('320'), ('321'), ('322'), ('323'), ('324'), ('325'), ('326'), ('327'), ('328'), ('329'),
  ('330'), ('331'), ('332'), ('333'), ('334'), ('335'), ('336'), ('337'), ('338'), ('339'),
  ('340'), ('341'), ('342'), ('343'), ('344'), ('345'), ('346'), ('347'), ('348'), ('349'),
  ('350'), ('351'), ('352'), ('353'), ('354'), ('355'), ('356'), ('357'), ('358'), ('359'),
  ('360'), ('361'), ('362'), ('363'), ('364'), ('365'), ('366'), ('367'), ('368'), ('369'),
  ('370'), ('371'), ('372'), ('373'), ('374'), ('375'), ('376'), ('377'), ('378'), ('379'),
  ('380'), ('381'), ('382'), ('383'), ('384'), ('385'), ('386'), ('387'), ('388'), ('389'),
  ('390'), ('391'), ('392'), ('393'), ('394'), ('395'), ('396'), ('397'), ('398'), ('399'),
  ('400'), ('401'), ('402'), ('403'), ('404'), ('405'), ('406'), ('407'), ('408'), ('409'),
  ('410'), ('411'), ('412'), ('413'), ('414'), ('415'), ('416'), ('417'), ('418'), ('419'),
  ('420'), ('421'), ('422'), ('423'), ('424'), ('425'), ('426'), ('427'), ('428'), ('429'),
  ('430'), ('431'), ('432'), ('433'), ('434'), ('435'), ('436'), ('437'), ('438'), ('439'),
  ('440'), ('441'), ('442'), ('443'), ('444'), ('445'), ('446'), ('447'), ('448'), ('449'),
  ('450'), ('451'), ('452'), ('453'), ('454'), ('455'), ('456'), ('457'), ('458'), ('459'),
  ('460'), ('461'), ('462'), ('463'), ('464'), ('465'), ('466'), ('467'), ('468'), ('469'),
  ('470'), ('471'), ('472'), ('473'), ('474'), ('475'), ('476'), ('477'), ('478'), ('479'),
  ('480'), ('481'), ('482'), ('483'), ('484'), ('485'), ('486'), ('487'), ('488'), ('489'),
  ('490'), ('491'), ('492'), ('493'), ('494'), ('495'), ('496'), ('497'), ('498'), ('499'),
  ('500'), ('501'), ('502'), ('503'), ('504'), ('505'), ('506'), ('507'), ('508'), ('509'),
  ('510'), ('511'), ('512'), ('513'), ('514'), ('515'), ('516'), ('517'), ('518'), ('519'),
  ('520'), ('521'), ('522'), ('523'), ('524'), ('525'), ('526'), ('527'), ('528'), ('529'),
  ('530'), ('531'), ('532'), ('533'), ('534'), ('535'), ('536'), ('537'), ('538'), ('539'),
  ('540'), ('541'), ('542'), ('543'), ('544'), ('545'), ('546'), ('547'), ('548'), ('549'),
  ('550'), ('551'), ('552'), ('553'), ('554'), ('555'), ('556'), ('557'), ('558'), ('559'),
  ('560'), ('561'), ('562'), ('563'), ('564'), ('565'), ('566'), ('567'), ('568'), ('569'),
  ('570'), ('571'), ('572'), ('573'), ('574'), ('575'), ('576'), ('577'), ('578'), ('579'),
  ('580'), ('581'), ('582'), ('583'), ('584'), ('585'), ('586'), ('587'), ('588'), ('589'),
  ('590'), ('591'), ('592'), ('593'), ('594'), ('595'), ('596'), ('597'), ('598'), ('599'),
  ('600'), ('601'), ('602'), ('603'), ('604'), ('605'), ('606'), ('607'), ('608'), ('609'),
  ('610'), ('611'), ('612'), ('613'), ('614'), ('615'), ('616'), ('617'), ('618'), ('619'),
  ('620'), ('621'), ('622'), ('623'), ('624'), ('625'), ('626'), ('627'), ('628'), ('663'),
  ('664'), ('665'), ('666'), ('667'), ('668'), ('669'), ('670'), ('671'), ('672'), ('673'),
  ('674'), ('675'), ('676'), ('677'), ('678'), ('679'), ('680'), ('681'), ('682'), ('683'),
  ('684'), ('685'), ('686'), ('687'), ('688'), ('689'), ('690'), ('691'), ('692'), ('693'),
  ('694'), ('695'), ('696'), ('697'), ('698'), ('699'), ('700'), ('701'), ('702'), ('703'),
  ('704'), ('705'), ('706'), ('707'), ('708'), ('709'), ('710'), ('711'), ('712'), ('713'),
  ('714'), ('715'), ('716'), ('717'), ('718'), ('719'), ('720'), ('721'), ('722'), ('723'),
  ('724'), ('725'), ('726'), ('727'), ('728'), ('729'), ('730'), ('731'), ('732'), ('733'),
  ('734'), ('735'), ('736'), ('737'), ('738'), ('739'), ('740'), ('741'), ('742'), ('743'),
  ('744'), ('745'), ('746'), ('747'), ('748'), ('749'), ('750'), ('751'), ('752'), ('753'),
  ('754'), ('755'), ('756'), ('757'), ('758'), ('759'), ('760'), ('761'), ('762'), ('763'),
  ('764'), ('765'), ('766'), ('767'), ('768'), ('769'), ('770'), ('771'), ('772'), ('773'),
  ('774'), ('775'), ('776'), ('777'), ('778'), ('779'), ('780'), ('781'), ('782'), ('783'),
  ('784'), ('785'), ('786'), ('787'), ('788'), ('789'), ('790'), ('791'), ('792'), ('793'),
  ('794'), ('795'), ('796'), ('797'), ('798'), ('799'), ('800'), ('801'), ('802'), ('803'),
  ('804'), ('805'), ('806'), ('807'), ('808'), ('809'), ('810'), ('811'), ('812'), ('813'),
  ('814'), ('815'), ('816'), ('817'), ('818'), ('819'), ('820'), ('821'), ('822'), ('823'),
  ('824'), ('825'), ('826'), ('827'), ('828'), ('829'), ('830'), ('831'), ('832'), ('833'),
  ('834'), ('835'), ('836'), ('837'), ('838'), ('839'), ('840'), ('841'), ('842'), ('843'),
  ('844'), ('845'), ('846'), ('847'), ('848'), ('849'), ('850'), ('851'), ('852'), ('853'),
  ('854'), ('855'), ('856'), ('857'), ('858'), ('859'), ('860'), ('861'), ('862'), ('863'),
  ('864'), ('865'), ('866'), ('867'), ('868'), ('869'), ('870'), ('871'), ('872'), ('873'),
  ('874'), ('875'), ('876'), ('877'), ('878'), ('879'), ('880'), ('881'), ('882'), ('883'),
  ('884'), ('885'), ('886'), ('887'), ('888'), ('889'), ('890'), ('891'), ('892'), ('893'),
  ('894'), ('895'), ('896'), ('897'), ('898'), ('899'), ('896-B'), ('897-B'), ('898-B'), ('899-B'),
  ('900'), ('901'), ('902'), ('903'), ('904'), ('905'), ('906'), ('907'), ('908'), ('909'),
  ('910'), ('911'), ('912'), ('913'), ('914'), ('915'), ('916'), ('917'), ('918'), ('919'),
  ('920'), ('921'), ('922'), ('923'), ('924'), ('925'), ('926'), ('927'), ('928'), ('929'),
  ('930'), ('931'), ('932'), ('933'), ('934'), ('935'), ('936'), ('937'), ('938'), ('939'),
  ('940'), ('941'), ('942'), ('943'), ('944'), ('945'), ('946'), ('947'), ('948'), ('949'),
  ('950'), ('951'), ('952'), ('953'), ('954'), ('955'), ('956'), ('957'), ('958'), ('959'),
  ('960'), ('961'), ('962');

-- -----------------------------------------------------------------------------
-- 2. Precondition Assertions & Dependent Encounter Safety Verifications
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_settings_count INT;
  v_imported_count INT;
  v_total_patients INT;
  v_post_import_walkin_count INT;
  v_missing_numbers INT;
  v_unexpected_numbers INT;
  v_dep_visits INT;
  v_dep_orders INT;
  v_dep_results INT;
  v_dep_revisions INT;
  v_dep_payments INT;
  v_dep_transfers INT;
BEGIN
  -- A. Verify pre-migration lab_settings backup exists
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = '_migration_backup_lab_settings'
  ) THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Pre-migration backup table _migration_backup_lab_settings not found. Cannot safely restore allocator.';
  END IF;

  SELECT count(*) INTO v_settings_count FROM public._migration_backup_lab_settings;
  IF v_settings_count <> 1 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Backup table _migration_backup_lab_settings contains % rows, expected exactly 1.', v_settings_count;
  END IF;

  -- B. Assert exactly 733 imported Excel patients exist in public.patients
  SELECT count(*) INTO v_imported_count
  FROM public.patients
  WHERE original_excel_number IS NOT NULL;

  IF v_imported_count <> 733 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Expected exactly 733 imported Excel patients in public.patients, found %! Manual investigation required.', v_imported_count;
  END IF;

  -- C. Verify the COMPLETE SET of all 733 patient numbers: zero missing
  SELECT count(*) INTO v_missing_numbers
  FROM _expected_imported_patient_numbers exp
  LEFT JOIN public.patients p ON p.patient_number = exp.patient_number AND p.original_excel_number IS NOT NULL
  WHERE p.patient_number IS NULL;

  IF v_missing_numbers > 0 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: % of the 733 expected patient numbers are missing from public.patients!', v_missing_numbers;
  END IF;

  -- D. Verify no unexpected patient records are marked with original_excel_number
  SELECT count(*) INTO v_unexpected_numbers
  FROM public.patients p
  LEFT JOIN _expected_imported_patient_numbers exp ON p.patient_number = exp.patient_number
  WHERE p.original_excel_number IS NOT NULL AND exp.patient_number IS NULL;

  IF v_unexpected_numbers > 0 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Found % unexpected patients with original_excel_number IS NOT NULL!', v_unexpected_numbers;
  END IF;

  -- D1. HARD SAFETY GUARD: Detect post-import walk-in patients (e.g. sequence >= 963 or original_excel_number IS NULL)
  SELECT count(*) INTO v_post_import_walkin_count
  FROM public.patients p
  WHERE p.patient_number NOT IN (SELECT patient_number FROM _expected_imported_patient_numbers)
     OR p.original_excel_number IS NULL;

  IF v_post_import_walkin_count > 0 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Found % post-import walk-in patient(s) in public.patients not belonging to the 733 imported manifest. Phase 2 rollback cannot proceed because restoring an old allocator value while post-import walk-in patients exist would orphan live patients and cause numbering collisions.', v_post_import_walkin_count;
  END IF;

  -- D2. Assert total patient count in public.patients is EXACTLY 733 (zero extraneous patients)
  SELECT count(*) INTO v_total_patients FROM public.patients;
  IF v_total_patients <> 733 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Total patients in public.patients is % (expected exactly 733). Post-import registrations or missing records detected.', v_total_patients;
  END IF;

  -- E. HARD SAFETY GUARD: Check if imported patients acquired visits
  SELECT count(*) INTO v_dep_visits
  FROM public.patient_visits pv
  JOIN public.patients p ON pv.patient_id = p.id
  WHERE p.original_excel_number IS NOT NULL;

  -- F. HARD SAFETY GUARD: Check if imported patients acquired ordered tests
  SELECT count(*) INTO v_dep_orders
  FROM public.ordered_tests ot
  JOIN public.patient_visits pv ON ot.visit_id = pv.id
  JOIN public.patients p ON pv.patient_id = p.id
  WHERE p.original_excel_number IS NOT NULL;

  -- G. HARD SAFETY GUARD: Check if imported patients acquired test results
  SELECT count(*) INTO v_dep_results
  FROM public.test_results tr
  JOIN public.patients p ON tr.patient_id = p.id
  WHERE p.original_excel_number IS NOT NULL;

  -- H. HARD SAFETY GUARD: Check if imported patients acquired result revisions
  SELECT count(*) INTO v_dep_revisions
  FROM public.result_revisions rr
  JOIN public.test_results tr ON rr.test_result_id = tr.id
  JOIN public.patients p ON tr.patient_id = p.id
  WHERE p.original_excel_number IS NOT NULL;

  -- I. HARD SAFETY GUARD: Check if imported patients acquired payments
  SELECT count(*) INTO v_dep_payments
  FROM public.payments pay
  WHERE pay.patient_id IN (SELECT id FROM public.patients WHERE original_excel_number IS NOT NULL)
     OR pay.visit_id IN (
          SELECT pv.id FROM public.patient_visits pv 
          JOIN public.patients p ON pv.patient_id = p.id 
          WHERE p.original_excel_number IS NOT NULL
        );

  -- J. HARD SAFETY GUARD: Check if imported patients acquired transfer verifications
  SELECT count(*) INTO v_dep_transfers
  FROM public.transfer_verifications tv
  JOIN public.payments pay ON tv.payment_id = pay.id
  WHERE pay.patient_id IN (SELECT id FROM public.patients WHERE original_excel_number IS NOT NULL);

  IF v_dep_visits > 0 OR v_dep_orders > 0 OR v_dep_results > 0 
     OR v_dep_revisions > 0 OR v_dep_payments > 0 OR v_dep_transfers > 0 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Dependent active records detected for imported patients! Visits: %, Orders: %, Results: %, Revisions: %, Payments: %, Transfers: %. Purge cannot proceed without clinical data destruction.',
      v_dep_visits, v_dep_orders, v_dep_results, v_dep_revisions, v_dep_payments, v_dep_transfers;
  END IF;

  RAISE NOTICE 'ROLLBACK SAFETY GUARDS PASSED: All 733 patient numbers verified with ZERO dependent clinical or financial encounters.';
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Purge Only the Verified 733 Imported Excel Patient Records
-- -----------------------------------------------------------------------------
DELETE FROM public.patients
WHERE patient_number IN (SELECT patient_number FROM _expected_imported_patient_numbers)
  AND original_excel_number IS NOT NULL;

-- Post-purge verification
DO $$
DECLARE
  v_remaining_excel INT;
BEGIN
  SELECT count(*) INTO v_remaining_excel
  FROM public.patients
  WHERE original_excel_number IS NOT NULL;

  IF v_remaining_excel <> 0 THEN
    RAISE EXCEPTION 'ROLLBACK VERIFICATION FAILED: % imported excel records still exist after delete!', v_remaining_excel;
  END IF;

  RAISE NOTICE 'PURGE VERIFIED: All 733 imported patient records successfully removed.';
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Restore All Captured Columns of lab_settings from Pre-Migration Backup
-- -----------------------------------------------------------------------------
UPDATE public.lab_settings live
SET lab_name              = snap.lab_name,
    lab_logo_url          = snap.lab_logo_url,
    lab_address           = snap.lab_address,
    lab_phone             = snap.lab_phone,
    lab_email             = snap.lab_email,
    currency_symbol       = snap.currency_symbol,
    next_patient_seq      = snap.next_patient_seq,
    patient_number_prefix = snap.patient_number_prefix,
    patient_number_format = snap.patient_number_format,
    updated_at            = snap.updated_at
FROM public._migration_backup_lab_settings snap
WHERE live.id = 'default' AND snap.id = 'default';

-- Verify lab_settings restored
DO $$
DECLARE
  v_seq INT;
  v_prefix TEXT;
  v_format TEXT;
BEGIN
  SELECT next_patient_seq, patient_number_prefix, patient_number_format
  INTO v_seq, v_prefix, v_format
  FROM public.lab_settings WHERE id = 'default';

  RAISE NOTICE 'Restored lab_settings to: seq=%, prefix=%, format=%', v_seq, v_prefix, v_format;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Audit Log
-- -----------------------------------------------------------------------------
INSERT INTO public.audit_logs (
  action,
  entity_type,
  entity_id,
  staff_id,
  staff_name,
  new_values,
  created_at
) VALUES (
  'ROLLBACK_BULK_PATIENT_IMPORT',
  'patients',
  'rollback_imported_733',
  (SELECT id FROM public.staff_profiles WHERE role = 'superuser' LIMIT 1),
  'System Administrator',
  jsonb_build_object(
    'action', 'purged_733_imported_excel_patients',
    'verified_zero_clinical_activity', true,
    'all_733_patient_numbers_verified', true,
    'allocator_restored', true,
    'timestamp', timezone('utc', now())
  ),
  timezone('utc', now())
);

COMMIT;
