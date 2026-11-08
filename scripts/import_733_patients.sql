-- =============================================================================
-- Script: scripts/import_733_patients.sql
-- Description:
--   Transactionally imports all 733 verified patient records from the approved
--   laboratory register manifests (LAB.xlsx and REGISTER.xlsx).
--   - Uses dedicated staging table _staging_manifest to prevent partial imports.
--   - raw_age_input accepts NULL and preserves missing ages as NULL.
--   - Dedicated field historical_tests_requested stores requested tests (emergency_contact is NULL).
--   - ZERO clinical visits or test orders created (historical tests not converted).
--   - All 733 records with original Excel numbers and agreed duplicate numbering
--     (896-B, 897-B, 898-B, 899-B) and Patient 957 (IBRAHIM ABDULLAHI).
--   - Validates preconditions, performs idempotent upsert, executes strict assertions,
--     and configures next_patient_seq to 963 with {SEQ} bare integer format.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set local lock_timeout to 10s to safely abort if locks cannot be acquired.
-- Acquire write-blocking locks in deterministic alphabetical order immediately
-- after BEGIN and before creating staging table, reading source tables,
-- collision checks, or sequence allocator updates.
--
-- Concurrency & Lock Modes:
-- Uses SHARE ROW EXCLUSIVE on lab_settings, patient_visits, and patients to
-- strictly prevent concurrent patient registrations, visit creations, or sequence
-- changes during the bulk import, while allowing ordinary SELECT queries to proceed.
-- Guarantees atomicity and protects allocator integrity throughout the import.
-- -----------------------------------------------------------------------------
SET LOCAL lock_timeout = '10s';

LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;

-- -----------------------------------------------------------------------------
-- 1. Create Staging Table for Manifest Ingestion
-- -----------------------------------------------------------------------------
CREATE TEMP TABLE _staging_manifest (
  patient_number TEXT PRIMARY KEY,
  full_name TEXT NOT NULL,
  age_years INT,
  raw_age_input TEXT NULL,
  manual_review_required BOOLEAN NOT NULL DEFAULT false,
  gender TEXT NOT NULL,
  phone TEXT,
  emergency_contact TEXT,
  historical_tests_requested TEXT,
  original_excel_number TEXT NOT NULL,
  created_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ
) ON COMMIT DROP;

-- Insert all 733 records into staging table
INSERT INTO _staging_manifest (
  patient_number,
  full_name,
  age_years,
  raw_age_input,
  manual_review_required,
  gender,
  phone,
  emergency_contact,
  historical_tests_requested,
  original_excel_number,
  created_at,
  updated_at
) VALUES
  ('200', 'Aisha Mohamed', 31, '31 yrs', false, 'Female', '09067620234', NULL, 'Urinalysis, Urine MCS, MP, Widal, PCV', '200', timezone('utc', now()), timezone('utc', now())),
  ('201', 'Balarabe Musa', 58, '58yrs', false, 'Male', '07033378840', NULL, 'MP, Widal, PCV', '201', timezone('utc', now()), timezone('utc', now())),
  ('202', 'Rebecca Andrew', 18, '18yrs', false, 'Female', '07063516199', NULL, 'PSA, Urinalysis', '202', timezone('utc', now()), timezone('utc', now())),
  ('203', 'Audu Modu', 68, '68yrs', false, 'Male', '09152332675', NULL, 'Urine, MCS, Stool', '203', timezone('utc', now()), timezone('utc', now())),
  ('204', 'Abdulhamid Abdullah', 32, '32yrs', false, 'Female', '06134003911', NULL, 'HBsAg', '204', timezone('utc', now()), timezone('utc', now())),
  ('205', 'Grace Isimade Locko', NULL, 'AD', false, 'Female', '07037161950', NULL, NULL, '205', timezone('utc', now()), timezone('utc', now())),
  ('206', 'Abdulhamid Abdullahi', 32, '32 yrs', false, 'Male', '07067607934', NULL, 'Stool ag', '206', timezone('utc', now()), timezone('utc', now())),
  ('207', 'Ibrahim Abba', 42, '42yrs', false, 'Male', '07067664950', NULL, 'Lipid profile', '207', timezone('utc', now()), timezone('utc', now())),
  ('208', 'Hauwa Saleh', NULL, 'AD', false, 'Female', '08022352824', NULL, 'Urine Anal.', '208', timezone('utc', now()), timezone('utc', now())),
  ('209', 'Muhammad Jamil', 21, '21yrs', false, 'Male', '08103748168', NULL, 'MP, Widal, PCV, RBS', '209', timezone('utc', now()), timezone('utc', now())),
  ('210', 'Hauwa', NULL, 'AD', false, 'Unknown', NULL, NULL, NULL, '210', timezone('utc', now()), timezone('utc', now())),
  ('211', 'Shuailon Umar', 25, '25', false, 'Male', '08183176426', NULL, 'RVS', '211', timezone('utc', now()), timezone('utc', now())),
  ('212', 'Aisha Abdullahi', NULL, 'AD', false, 'Female', NULL, NULL, 'Serum PT', '212', timezone('utc', now()), timezone('utc', now())),
  ('213', 'Nuhu Dauda', 29, '29yrs', false, 'Male', '05064231216', NULL, 'Genotype', '213', timezone('utc', now()), timezone('utc', now())),
  ('214', 'Bukar Musa', 58, '58yrs', false, 'Male', '07063516297', NULL, 'PCV, RBS', '214', timezone('utc', now()), timezone('utc', now())),
  ('215', 'Al-amin Modu Kua', 20, '20yrs', false, 'Male', '07062449261', NULL, 'PCV, MP, RBS, Blood group', '215', timezone('utc', now()), timezone('utc', now())),
  ('216', 'Ahmed Madube', NULL, 'AD', false, 'Male', '08070850061', NULL, 'EUC, UA, RBS, HBsAg, HCV', '216', timezone('utc', now()), timezone('utc', now())),
  ('217', 'Maryam Abubakar', NULL, 'AD', false, 'Female', '09182387516', NULL, NULL, '217', timezone('utc', now()), timezone('utc', now())),
  ('218', 'Khadija Abubakar', 70, '70yrs', false, 'Female', '07062977928', NULL, 'MP, PCV', '218', timezone('utc', now()), timezone('utc', now())),
  ('219', 'Hadiza Abubakar Bukar', 20, '20yrs', false, 'Female', '09108853659', NULL, 'MP, Widal, PCV, H.pylori, PT', '219', timezone('utc', now()), timezone('utc', now())),
  ('220', 'Kalthim Ali', 53, '53yrs', false, 'Female', '08037353409', NULL, 'EUC, Uric acid, Ca2+, PCV, MP', '220', timezone('utc', now()), timezone('utc', now())),
  ('221', 'Muhammad Abatcha', 57, '57yrs', false, 'Male', '08031163259', NULL, 'Urine MCS', '221', timezone('utc', now()), timezone('utc', now())),
  ('222', 'Amina Abubakar', NULL, 'AD', false, 'Female', '07014075701', NULL, 'PCV, Blood group, EUC, LFT, Urinalysis, MP', '222', timezone('utc', now()), timezone('utc', now())),
  ('223', 'Ibrahim Hamza', NULL, 'AD', false, 'Male', NULL, NULL, 'RVS', '223', timezone('utc', now()), timezone('utc', now())),
  ('224', 'Fatima Sheriff Ali', 25, '25yrs', false, 'Female', '08135257194', NULL, 'Vit B12', '224', timezone('utc', now()), timezone('utc', now())),
  ('225', 'Fatima Umar', 28, '28yrs', false, 'Male', '08038556657', NULL, 'Urinalysis', '225', timezone('utc', now()), timezone('utc', now())),
  ('226', 'Usman Abdullahi Kabir', 23, '23yrs', false, 'Female', '07087482715', NULL, 'Blood group, RVS, HBsAg, HCV', '226', timezone('utc', now()), timezone('utc', now())),
  ('227', 'Khadija Isa Mama', NULL, 'AD', false, 'Female', '08080447992', NULL, 'PT', '227', timezone('utc', now()), timezone('utc', now())),
  ('228', 'Stefan Sansen', 32, '32yrs', false, 'Female', '09032508808', NULL, 'MP', '228', timezone('utc', now()), timezone('utc', now())),
  ('229', 'Patience Sansen', 37, '37yrs', false, 'Male', NULL, NULL, 'MP', '229', timezone('utc', now()), timezone('utc', now())),
  ('230', 'Aisha A.', NULL, 'AD', false, 'Male', '08160926277', NULL, 'Vit B12, Ch A', '230', timezone('utc', now()), timezone('utc', now())),
  ('231', 'Sadiq Modu Kuru', NULL, 'AD', false, 'Male', NULL, NULL, 'HBsAg, HCV, RVS, Syphilis', '231', timezone('utc', now()), timezone('utc', now())),
  ('232', 'Fati Ibrahim', 50, '50yrs', false, 'Female', '07069650206', NULL, 'UA, Cr', '232', timezone('utc', now()), timezone('utc', now())),
  ('233', 'Hafsat Ibrahim', 52, '52yrs', false, 'Female', '09015851576', NULL, 'UA, Cr, Ca2+', '233', timezone('utc', now()), timezone('utc', now())),
  ('234', 'Mustapha Usman', 45, '45yrs', false, 'Male', '07038835044', NULL, 'RBS', '234', timezone('utc', now()), timezone('utc', now())),
  ('235', 'Rogu Pelper', 61, '61yrs', false, 'Male', '09134460084', NULL, 'PCV', '235', timezone('utc', now()), timezone('utc', now())),
  ('236', 'Muhammad Noor', 40, '40yrs', false, 'Male', '07037497341', NULL, 'Premarital Screening, uric acid', '236', timezone('utc', now()), timezone('utc', now())),
  ('237', 'Anas Usman', NULL, 'AD', false, 'Female', NULL, NULL, 'Premarital Screening, UA, Ca2+', '237', timezone('utc', now()), timezone('utc', now())),
  ('238', 'Bafaka Hassan', NULL, 'AD', false, 'Male', '08065670785', NULL, 'Premarital Screening', '238', timezone('utc', now()), timezone('utc', now())),
  ('239', 'Aisha Abubakar', NULL, 'AD', false, 'Male', NULL, NULL, 'HbA1c', '239', timezone('utc', now()), timezone('utc', now())),
  ('240', 'Ramotu Inusa', NULL, 'AD', false, 'Female', NULL, NULL, 'Blood group, Genotype', '240', timezone('utc', now()), timezone('utc', now())),
  ('241', 'Sadiq Modu Kuru', NULL, 'AD', false, 'Male', '07031331828', NULL, 'HbA1c, PCV', '241', timezone('utc', now()), timezone('utc', now())),
  ('242', 'Hyeletimaa Dauda', 22, '22yrs', false, 'Female', '08083693876', NULL, 'PT, RVS', '242', timezone('utc', now()), timezone('utc', now())),
  ('243', 'Aishatu Major', 60, '60yrs', false, 'Female', '07080550504', NULL, 'PCV', '243', timezone('utc', now()), timezone('utc', now())),
  ('244', 'Dorcas Lokchwat', 21, '21yrs', false, 'Female', NULL, NULL, 'PT', '244', timezone('utc', now()), timezone('utc', now())),
  ('245', 'Tijjani Saidana', 44, '44yrs', false, 'Male', '07033489481', NULL, 'PCV, RBS, Ca2+', '245', timezone('utc', now()), timezone('utc', now())),
  ('246', 'Ali Abubakar', 24, '24yrs', false, 'Male', '07025991065', NULL, 'Genotype, Blood grouping', '246', timezone('utc', now()), timezone('utc', now())),
  ('247', 'Lawen Buba Kura', 43, '43yrs', false, 'Male', '07015261670', NULL, 'HbA1c, RBS, H.pylori, UA, Creatinine, PCV', '247', timezone('utc', now()), timezone('utc', now())),
  ('248', 'Abdullahi Saji', 32, '32yrs', false, 'Male', '08035343354', NULL, 'HBsAg, Blood group', '248', timezone('utc', now()), timezone('utc', now())),
  ('249', 'Yahaya Alhaji Msuju', 55, '55yrs', false, 'Female', '08160803600', NULL, 'MP', '249', timezone('utc', now()), timezone('utc', now())),
  ('250', 'Hajiya Aisha Mohamed', NULL, 'AD', false, 'Female', '07033532063', NULL, 'MP, Widal, PCV', '250', timezone('utc', now()), timezone('utc', now())),
  ('251', 'Godiya Teri', 21, '21yrs', false, 'Female', '07049496060', NULL, 'Urine MCS, Urinalysis', '251', timezone('utc', now()), timezone('utc', now())),
  ('252', 'Muhammad Adam', 28, '28yrs', false, 'Male', '08034203395', NULL, 'RVS, Urinalysis &amp; MCS', '252', timezone('utc', now()), timezone('utc', now())),
  ('253', 'Sandra Mangutt', 25, '25yrs', false, 'Female', '08064717895', NULL, 'Blood group, Genotype, PCV', '253', timezone('utc', now()), timezone('utc', now())),
  ('254', 'Fatima Bulama', 19, '19yrs', false, 'Female', '07044430749', NULL, 'Genotype', '254', timezone('utc', now()), timezone('utc', now())),
  ('255', 'Fatima Lawan Bukar', 28, '28yrs', false, 'Female', '08039400247', NULL, 'Genotype', '255', timezone('utc', now()), timezone('utc', now())),
  ('256', 'Fatima Suleiman', NULL, 'AD', false, 'Female', NULL, NULL, NULL, '256', timezone('utc', now()), timezone('utc', now())),
  ('257', 'Ibrahim Gaji', 27, '27yrs', false, 'Male', '09086660014', NULL, 'RVS', '257', timezone('utc', now()), timezone('utc', now())),
  ('258', 'Muhammad Al''amin', 21, '21yrs', false, 'Male', '08068006169', NULL, 'Stool ag', '258', timezone('utc', now()), timezone('utc', now())),
  ('259', 'Ibrahim Yuing', 27, '27yrs', false, 'Male', '07023392288', NULL, 'MP, Widal, PCV', '259', timezone('utc', now()), timezone('utc', now())),
  ('260', 'Muhammad Garba', 14, '14yrs', false, 'Male', '08081482915', NULL, 'FBS', '260', timezone('utc', now()), timezone('utc', now())),
  ('261', 'Adamu Modu Malgui', 35, '35yrs', false, 'Male', '07918053982', NULL, 'H.pylori, Stool ag, Urine MCS', '261', timezone('utc', now()), timezone('utc', now())),
  ('262', 'Abbe Asi Mohamed', 14, '14yrs', false, 'Male', '07034251828', NULL, 'UA, Ca2+, MP, Widal, PCV', '262', timezone('utc', now()), timezone('utc', now())),
  ('263', 'Hajiya Falmata Mala', NULL, 'AD', false, 'Female', '08169507132', NULL, 'Uric Acid', '263', timezone('utc', now()), timezone('utc', now())),
  ('264', 'Charity Hamza', 23, '23yrs', false, 'Female', NULL, NULL, 'UA, Ca2+, PCV', '264', timezone('utc', now()), timezone('utc', now())),
  ('265', 'Dr. Abdulrahman Uzani', 49, '49yrs', false, 'Male', '08103523447', NULL, 'EUC, UA, Lipid profile, HbA1c, LFT, Urinalysis', '265', timezone('utc', now()), timezone('utc', now())),
  ('266', 'Keltu Jirmdu', 17, '17yrs', false, 'Female', '08033538409', NULL, 'RBS', '266', timezone('utc', now()), timezone('utc', now())),
  ('267', 'Zamani Mohd', NULL, 'AD', false, 'Male', NULL, NULL, 'RVS, Blood group', '267', timezone('utc', now()), timezone('utc', now())),
  ('268', 'Fatima Mohd', NULL, 'AD', false, 'Female', NULL, NULL, 'Blood group, Genotype', '268', timezone('utc', now()), timezone('utc', now())),
  ('269', 'Sadiq Abubakar', NULL, 'AD', false, 'Male', '09033455056', NULL, 'MP, Widal, PCV', '269', timezone('utc', now()), timezone('utc', now())),
  ('270', 'Mbas Mohamed', 17, '17yo', false, 'Male', '08038450537', NULL, 'Ca2+, PCV', '270', timezone('utc', now()), timezone('utc', now())),
  ('271', 'Sunday Buka Mcllum', NULL, '424/3', true, 'Male', '07014075701', NULL, 'EUC, Ca', '271', timezone('utc', now()), timezone('utc', now())),
  ('272', 'Ibrahim Ali', 58, '58yo', false, 'Male', '08068325599', NULL, 'UA', '272', timezone('utc', now()), timezone('utc', now())),
  ('273', 'Blessing Usman', 26, '26yo', false, 'Female', '08080086648', NULL, 'HbA1c', '273', timezone('utc', now()), timezone('utc', now())),
  ('274', 'Manghir Iside', 27, '27yo', false, 'Female', '08066201908', NULL, 'HBsAg', '274', timezone('utc', now()), timezone('utc', now())),
  ('275', 'Mandy Sacks', NULL, '248/3', true, 'Female', '08036144014', NULL, 'PCV', '275', timezone('utc', now()), timezone('utc', now())),
  ('276', 'Zainab Musa', 97, '97yo', false, 'Female', '08080276115', NULL, 'MP, Widal', '276', timezone('utc', now()), timezone('utc', now())),
  ('277', 'Fatima Ibrahim', 18, '18yo', false, 'Female', '08060884674', NULL, 'PT, Blood group, Genotype', '277', timezone('utc', now()), timezone('utc', now())),
  ('278', 'Hauwa Abara', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV, MP, Widal', '278', timezone('utc', now()), timezone('utc', now())),
  ('279', 'Abdulrahman Abubakar', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, MP, Widal', '279', timezone('utc', now()), timezone('utc', now())),
  ('280', 'Mohammed Garba', NULL, 'AD', false, 'Male', '08105352826', NULL, 'RBS', '280', timezone('utc', now()), timezone('utc', now())),
  ('281', 'Hauwa Buba Adam', 50, '50yo', false, 'Female', '07030775363', NULL, 'VB12', '281', timezone('utc', now()), timezone('utc', now())),
  ('282', 'Abdullahi Muazu', NULL, 'AD', false, 'Male', '08068063058', NULL, 'PCV, Genotype', '282', timezone('utc', now()), timezone('utc', now())),
  ('283', 'Fatima Mohammed', NULL, 'AD', false, 'Female', '09180081827', NULL, 'Genotype', '283', timezone('utc', now()), timezone('utc', now())),
  ('284', 'Abigail Bitrus', NULL, '204yo', true, 'Female', '08129854549', NULL, 'Sem PT', '284', timezone('utc', now()), timezone('utc', now())),
  ('285', 'Hassan Sani', NULL, 'Ad', false, 'Male', '09169722942', NULL, 'RVS', '285', timezone('utc', now()), timezone('utc', now())),
  ('286', 'Kasim Baba', 29, '29yo', false, 'Male', '08030680625', NULL, 'H.pylori, Urine MCS, EUC, UA, LFT', '286', timezone('utc', now()), timezone('utc', now())),
  ('287', 'Sadiq Adam', 44, '44yo', false, 'Male', '08069158580', NULL, 'Genotype, Blood group', '287', timezone('utc', now()), timezone('utc', now())),
  ('288', 'Rabi Usman', NULL, '12k', true, 'Female', '0836827474', NULL, 'HbG', '288', timezone('utc', now()), timezone('utc', now())),
  ('289', 'Rebi Usman', NULL, '26u/s', true, 'Female', '08026049983', NULL, 'UA, Ca2+, FBS, MP, Widal', '289', timezone('utc', now()), timezone('utc', now())),
  ('290', 'Balarabe', NULL, 'AD', false, 'Male', NULL, NULL, 'EUC, Ca2+', '290', timezone('utc', now()), timezone('utc', now())),
  ('291', 'Halima Muftau', 25, '25yo', false, 'Female', '08135761097', NULL, 'PT', '291', timezone('utc', now()), timezone('utc', now())),
  ('292', 'Jamila Msheliyoh', 26, '26yo', false, 'Female', '08033583524', NULL, 'PT', '292', timezone('utc', now()), timezone('utc', now())),
  ('293', 'Abber', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, Blood group', '293', timezone('utc', now()), timezone('utc', now())),
  ('294', 'Alh. Yawudina', 26, '26yo', false, 'Female', '07035518078', NULL, 'PCV, MP', '294', timezone('utc', now()), timezone('utc', now())),
  ('295', 'Anis Isah', 23, '23', false, 'Male', '0908531959', NULL, 'EUC, Urinalysis, Ca2+, H.pylori, Rbs', '295', timezone('utc', now()), timezone('utc', now())),
  ('296', 'Tairun Marne', 36, '36', false, 'Female', '08031504515', NULL, 'MP, Widal', '296', timezone('utc', now()), timezone('utc', now())),
  ('297', 'Fatima Umar', NULL, 'Ad', false, 'Female', NULL, NULL, 'Sem PT', '297', timezone('utc', now()), timezone('utc', now())),
  ('298', 'Binta Salihu', NULL, 'Ad', false, 'Female', NULL, NULL, 'Urine mcs, Urinalysis', '298', timezone('utc', now()), timezone('utc', now())),
  ('299', 'Musa Garba', 18, '18', false, 'Male', '07078970193', NULL, 'MP, Widal', '299', timezone('utc', now()), timezone('utc', now())),
  ('300', 'Ruqaiya Muhammad', 35, '35', false, 'Female', NULL, NULL, 'FBS', '300', timezone('utc', now()), timezone('utc', now())),
  ('301', 'Mama', NULL, 'AD', false, 'Female', NULL, NULL, 'Urine Acid, RBS', '301', timezone('utc', now()), timezone('utc', now())),
  ('302', 'Alhaj. Habu', NULL, 'AD', false, 'Male', '09023390366', NULL, 'PCV, MP, Widal, H.pylori, M.pest', '302', timezone('utc', now()), timezone('utc', now())),
  ('303', 'Musa Adamu Munk', NULL, '22m', true, 'Male', '07046457498', NULL, 'RVS, Bleeding time, HBsAg', '303', timezone('utc', now()), timezone('utc', now())),
  ('304', 'Hamza Tijjani', NULL, '22m', true, 'Male', '07040688208', NULL, 'RVS, HBsAg, Blood group', '304', timezone('utc', now()), timezone('utc', now())),
  ('305', 'Shuaibu Umar', NULL, '31s', true, 'Male', '08123895926', NULL, 'HBsAg', '305', timezone('utc', now()), timezone('utc', now())),
  ('306', 'Jasini Marcus Madusu', NULL, 'AD', false, 'Male', '070828382187', NULL, 'EUC, UA, calcium, Ing-ph', '306', timezone('utc', now()), timezone('utc', now())),
  ('307', 'Fatima Umar', NULL, 'AD', false, 'Female', '08087482912', NULL, 'Urinalysis', '307', timezone('utc', now()), timezone('utc', now())),
  ('308', 'Waliyat Usman', NULL, 'AD', false, 'Female', '07003233439', NULL, 'PT', '308', timezone('utc', now()), timezone('utc', now())),
  ('309', 'Buhari Alhaji Ali', NULL, 'MD', true, 'Male', '07035578078', NULL, 'EUC, UA, Lipid Profile', '309', timezone('utc', now()), timezone('utc', now())),
  ('310', 'Khalid Saifullah Adamu', NULL, 'AD', false, 'Male', '07083586795', NULL, 'Calcium', '310', timezone('utc', now()), timezone('utc', now())),
  ('311', 'Muhammad Sam da-Jummah', NULL, 'AD', false, 'Male', '090816795012', NULL, 'LFT, UA', '311', timezone('utc', now()), timezone('utc', now())),
  ('312', 'Mohammed Sheriff', NULL, 'AD', false, 'Male', NULL, NULL, 'HB, UA, Hepatitis B', '312', timezone('utc', now()), timezone('utc', now())),
  ('313', 'Jonathan Andrew', NULL, 'AD', false, 'Male', NULL, NULL, 'Urine MCS, Blood group', '313', timezone('utc', now()), timezone('utc', now())),
  ('314', 'James Siles', NULL, 'AD', false, 'Male', '0911662320', NULL, 'MP, Widal, PCV, RVS, HBsAg, VDRL', '314', timezone('utc', now()), timezone('utc', now())),
  ('315', 'Mohammed Abdallal', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '315', timezone('utc', now()), timezone('utc', now())),
  ('316', 'Maxwell Ojene Ojenugwu', NULL, 'AD', false, 'Male', '07033489481', NULL, 'Urine mcs, Urinalysis', '316', timezone('utc', now()), timezone('utc', now())),
  ('317', 'Florence Maxwell', NULL, 'AD', false, 'Female', NULL, NULL, 'Urine mcs, PT, Urinalysis', '317', timezone('utc', now()), timezone('utc', now())),
  ('318', 'Charity Egra Saratu Ege', 39, '39', false, 'Female', '07025991065', NULL, 'RBS, Widal, H.pylori', '318', timezone('utc', now()), timezone('utc', now())),
  ('319', 'Idris Abubakar', 45, '45yo', false, 'Male', '08035343354', NULL, 'UA', '319', timezone('utc', now()), timezone('utc', now())),
  ('320', 'Lami Maidug', 44, '44yo', false, 'Female', '08160803600', NULL, 'UA, MP, Widal', '320', timezone('utc', now()), timezone('utc', now())),
  ('321', 'Sarah Bello', 36, '36yo', false, 'Female', '07033532063', NULL, 'Ca, MP, Widal, PCV', '321', timezone('utc', now()), timezone('utc', now())),
  ('322', 'Tahir Modu', NULL, 'AD', false, 'Male', NULL, NULL, 'Urinalysis, FBC, FBS', '322', timezone('utc', now()), timezone('utc', now())),
  ('323', 'Mohamed Tijjani', NULL, 'AD', false, 'Male', '07049496060', NULL, 'Genotype', '323', timezone('utc', now()), timezone('utc', now())),
  ('324', 'Zara Abu', NULL, 'AD', false, 'Female', '08034203395', NULL, 'PCV, Blood group', '324', timezone('utc', now()), timezone('utc', now())),
  ('325', 'James Laza', NULL, NULL, false, 'Unknown', NULL, NULL, 'MP, Widal, H.pylori', '325', timezone('utc', now()), timezone('utc', now())),
  ('326', 'Abubakar Abu', NULL, NULL, false, 'Unknown', NULL, NULL, 'Blood group', '326', timezone('utc', now()), timezone('utc', now())),
  ('327', 'Kyan Abu', NULL, NULL, false, 'Unknown', NULL, NULL, 'Blood group', '327', timezone('utc', now()), timezone('utc', now())),
  ('328', 'Usman Muhammad', NULL, 'A', true, 'Male', '08064717895', NULL, 'Uric acid, PCV, RBS', '328', timezone('utc', now()), timezone('utc', now())),
  ('329', 'Ali Bukar', 16, '16', false, 'Male', NULL, NULL, 'PCV, calcium', '329', timezone('utc', now()), timezone('utc', now())),
  ('330', 'Yagana Bulca', NULL, 'AD', false, 'Female', NULL, NULL, 'FBS, Ca, UA', '330', timezone('utc', now()), timezone('utc', now())),
  ('331', 'Tijani Ali', NULL, 'AD', false, 'Male', '07044430749', NULL, 'RVS', '331', timezone('utc', now()), timezone('utc', now())),
  ('332', 'Bashir Mustapha', NULL, '170', true, 'Male', '08037400247', NULL, 'Semen Analysis', '332', timezone('utc', now()), timezone('utc', now())),
  ('333', 'Shiktra Malgui', 44, '44yo', false, 'Female', '09086660014', NULL, 'EUC, UA, Cr', '333', timezone('utc', now()), timezone('utc', now())),
  ('334', 'Amina Abdullahi', NULL, 'Ad', false, 'Female', '08068006169', NULL, 'UA, Urea, Cr, Ca2+', '334', timezone('utc', now()), timezone('utc', now())),
  ('335', 'Umar Usman', 23, '23', false, 'Male', '07023392288', NULL, 'PCV, RBS', '335', timezone('utc', now()), timezone('utc', now())),
  ('336', 'Fatima Umar', NULL, 'AD', false, 'Female', '08081482915', NULL, 'Urinalysis, H.pylori', '336', timezone('utc', now()), timezone('utc', now())),
  ('337', 'Rebecca Andrew', 18, '18-ys', false, 'Female', '07918053982', NULL, 'RVS, HBsAg', '337', timezone('utc', now()), timezone('utc', now())),
  ('338', 'Adhuta Mohd Usman', 44, '44yo', false, 'Female', '07034251828', NULL, '—', '338', timezone('utc', now()), timezone('utc', now())),
  ('339', 'Esther Waziri', 45, '45', false, 'Female', '08169507132', NULL, 'EUC, uric acid, calcium', '339', timezone('utc', now()), timezone('utc', now())),
  ('340', 'Peter Hassan', NULL, 'DD', true, 'Male', NULL, NULL, 'PCV', '340', timezone('utc', now()), timezone('utc', now())),
  ('341', 'Hajiya Kalthum', NULL, 'Ad', false, 'Female', NULL, NULL, 'Ca2+, EUC, LFT, Lipid profile, Urinalysis, RBS, UA', '341', timezone('utc', now()), timezone('utc', now())),
  ('342', 'Hassana Hamza Kudio', 22, '22yo', false, 'Female', NULL, NULL, 'PCV, Widal, MP', '342', timezone('utc', now()), timezone('utc', now())),
  ('343', 'Alhaji Abdullahi', NULL, '10wi', true, 'Male', '08063465926', NULL, 'PCV, MP, Widal', '343', timezone('utc', now()), timezone('utc', now())),
  ('344', 'Badiy Bulama', 25, '25yo', false, 'Male', NULL, NULL, 'PCV, MP, Widal', '344', timezone('utc', now()), timezone('utc', now())),
  ('345', 'Laktilat Mallo', NULL, '244o', true, 'Female', '08166608278', NULL, 'RVS, HBsAg, HCV', '345', timezone('utc', now()), timezone('utc', now())),
  ('346', 'Fath Ishiya', 28, '28yo', false, 'Female', NULL, NULL, 'PT', '346', timezone('utc', now()), timezone('utc', now())),
  ('347', 'Moduta Lawan', 31, '31', false, 'Female', NULL, NULL, 'PCV', '347', timezone('utc', now()), timezone('utc', now())),
  ('348', 'Sadiq Awwal', NULL, 'Ad', false, 'Male', '08121621975', NULL, 'Premarital Screening', '348', timezone('utc', now()), timezone('utc', now())),
  ('349', 'Maryam Muhammad', NULL, 'Ad', false, 'Female', NULL, NULL, 'Premarital Screening', '349', timezone('utc', now()), timezone('utc', now())),
  ('350', 'Zainab Alhaji Musa', NULL, 'Ad', false, 'Female', NULL, NULL, 'MP, Widal, uric acid', '350', timezone('utc', now()), timezone('utc', now())),
  ('351', 'Aisha Muhammad', 30, '30yo', false, 'Female', NULL, NULL, 'MP, Widal', '351', timezone('utc', now()), timezone('utc', now())),
  ('352', 'Sadiq Kolo', NULL, '31.4yo', true, 'Male', '08123232346', NULL, 'FBS, FBC, MP', '352', timezone('utc', now()), timezone('utc', now())),
  ('353', 'Hadiza Bulama', NULL, 'Ad', false, 'Female', '070103222315', NULL, 'Hb genotype', '353', timezone('utc', now()), timezone('utc', now())),
  ('354', 'Fanna Mustapha', NULL, 'AD', false, 'Female', '09024129590', NULL, 'MP, Widal', '354', timezone('utc', now()), timezone('utc', now())),
  ('355', 'Umar Abdullahi', NULL, '354yo', true, 'Male', '08034666074', NULL, 'PCV, RBS', '355', timezone('utc', now()), timezone('utc', now())),
  ('356', 'Sarah Bello Barta', NULL, '364o', true, 'Female', '07033532063', NULL, 'EUC, Mg, Alb', '356', timezone('utc', now()), timezone('utc', now())),
  ('357', 'Aisha Abatcha', 63, '63yo', false, 'Female', '07033537437', NULL, 'UA, Ca2+', '357', timezone('utc', now()), timezone('utc', now())),
  ('358', 'Abdullahi Kalai', NULL, 'Ad', false, 'Male', '07035905042', NULL, 'UA, Ca2+', '358', timezone('utc', now()), timezone('utc', now())),
  ('359', 'Bala Atyu', 51, '51yo', false, 'Male', '07036862938', NULL, 'EUCr, LFT, HbA1c', '359', timezone('utc', now()), timezone('utc', now())),
  ('360', 'Aisha Isah', NULL, 'Ad', false, 'Female', '09035110900', NULL, 'MP, Urinalysis, Urin MCS', '360', timezone('utc', now()), timezone('utc', now())),
  ('361', 'Mazinu Lawan', NULL, '284yo', true, 'Male', '08061308504', NULL, 'MP, EUC', '361', timezone('utc', now()), timezone('utc', now())),
  ('362', 'Adamu Sulaiman', 32, '32 yo', false, 'Male', '08035269467', NULL, 'Urinalysis, TSH', '362', timezone('utc', now()), timezone('utc', now())),
  ('363', 'Dr Kaltum Ali', 33, '33yo', false, 'Female', '08033053409', NULL, 'B12, EUC, UA', '363', timezone('utc', now()), timezone('utc', now())),
  ('364', 'Mohamed Abatcha', NULL, 'Ad', false, 'Male', '08036163354', NULL, 'Blood group', '364', timezone('utc', now()), timezone('utc', now())),
  ('365', 'Abubakar Abdurrahman', NULL, '357yo', true, 'Male', '08100909044', NULL, 'UA, Stool antigen', '365', timezone('utc', now()), timezone('utc', now())),
  ('366', 'Modu Ando', 63, '63yo', false, 'Male', '08038746479', NULL, 'Widal, PCV, RBS, Gen, RVS', '366', timezone('utc', now()), timezone('utc', now())),
  ('367', 'Mohamed Umar Magaji', NULL, '264o', true, 'Male', '08068106263', NULL, 'MP, Widal, Urin MCS', '367', timezone('utc', now()), timezone('utc', now())),
  ('368', 'Faith Shelen', NULL, '34-9yo', true, 'Female', NULL, NULL, '—', '368', timezone('utc', now()), timezone('utc', now())),
  ('369', 'Gladis Darjuma', NULL, '34o', true, 'Female', '08062240076', NULL, 'PCV, genotype, RBS, H.pylori', '369', timezone('utc', now()), timezone('utc', now())),
  ('370', 'Rose Philipus', 35, '35yo', false, 'Female', '07017435593', NULL, 'PCV', '370', timezone('utc', now()), timezone('utc', now())),
  ('371', 'Ahmadu Gaji', 48, '48yo', false, 'Male', '08037399607', NULL, 'Old PCV, Widal, RBS, H.pylori, MP', '371', timezone('utc', now()), timezone('utc', now())),
  ('372', 'Ahmadu Gaji', 48, '48yo', false, 'Male', '08033541561', NULL, 'MP, Widal, PCV', '372', timezone('utc', now()), timezone('utc', now())),
  ('373', 'Rabiatu Umar', 24, '24yo', false, 'Female', NULL, NULL, 'PCV, MP', '373', timezone('utc', now()), timezone('utc', now())),
  ('374', 'Umar Idris', NULL, 'Ad', false, 'Male', NULL, NULL, 'Widal', '374', timezone('utc', now()), timezone('utc', now())),
  ('375', 'Muhammad Babagana', NULL, 'Ad', false, 'Male', '08172270969', NULL, 'PCV', '375', timezone('utc', now()), timezone('utc', now())),
  ('376', 'Safiyya Zara Muhammad', NULL, 'Ad', false, 'Female', NULL, NULL, 'RBS, PCV', '376', timezone('utc', now()), timezone('utc', now())),
  ('377', 'Fatima Mustapha', 32, '32yo', false, 'Female', NULL, NULL, '—', '377', timezone('utc', now()), timezone('utc', now())),
  ('378', 'Fanta Lawan', 40, '40yo', false, 'Female', '08039489152', NULL, 'Urine MCS, Urinalysis', '378', timezone('utc', now()), timezone('utc', now())),
  ('379', 'Isah Abubakar Usman', 25, '25yo', false, 'Male', NULL, NULL, 'MP', '379', timezone('utc', now()), timezone('utc', now())),
  ('380', 'Abdullahi Usman Bida', 35, '35yo', false, 'Male', '07066127652', NULL, '—', '380', timezone('utc', now()), timezone('utc', now())),
  ('381', 'Banjumah Musa', 47, '47yo', false, 'Unknown', '08069449850', NULL, 'Stool antigen', '381', timezone('utc', now()), timezone('utc', now())),
  ('382', 'Saleh Iliya', 28, '28yo', false, 'Male', NULL, NULL, 'EUC, UA, Widal', '382', timezone('utc', now()), timezone('utc', now())),
  ('383', 'Isa Musa', NULL, 'Ad', false, 'Male', NULL, NULL, '—', '383', timezone('utc', now()), timezone('utc', now())),
  ('384', 'Muhammad Mustaf Gaji', NULL, 'Ad', false, 'Male', '08136845012', NULL, 'MP, Widal', '384', timezone('utc', now()), timezone('utc', now())),
  ('385', 'Mr Modu Mbusube', 35, '35yo', false, 'Female', NULL, NULL, 'Sem PT', '385', timezone('utc', now()), timezone('utc', now())),
  ('386', 'Sadiya Bashir Tarfa', NULL, 'Ad', false, 'Female', NULL, NULL, 'Widal, PCV, RBS', '386', timezone('utc', now()), timezone('utc', now())),
  ('387', 'Sadiq Kolo', 31, '31', false, 'Male', NULL, NULL, 'm', '387', timezone('utc', now()), timezone('utc', now())),
  ('388', 'Muhammad Sayyina Saleh', NULL, 'Ad', false, 'Male', NULL, NULL, '—', '388', timezone('utc', now()), timezone('utc', now())),
  ('389', 'Yahintu Mustapha', NULL, NULL, false, 'Female', '08038246479', NULL, 'Widal, PCV, RBS, Gen, RVS', '389', timezone('utc', now()), timezone('utc', now())),
  ('390', 'Sadiq Mk', NULL, NULL, false, 'Unknown', '08068106263', NULL, 'Widal, Urine MCS', '390', timezone('utc', now()), timezone('utc', now())),
  ('391', 'Habiba Mohamed bayes', NULL, NULL, false, 'Unknown', NULL, NULL, 'MP', '391', timezone('utc', now()), timezone('utc', now())),
  ('392', 'Adamu Hassan', NULL, 'Ad', false, 'Male', '08061504799', NULL, 'PCV, Genotype, RBS, H.pylori', '392', timezone('utc', now()), timezone('utc', now())),
  ('393', 'Binta Abdullahi', NULL, 'Ad', false, 'Female', '08033843400', NULL, 'Old PCV, Widal, RVS, H.pylori', '393', timezone('utc', now()), timezone('utc', now())),
  ('394', 'Mohammed Kolo', NULL, 'Ad', false, 'Male', '09044042904', NULL, '2hPP', '394', timezone('utc', now()), timezone('utc', now())),
  ('395', 'Bala Alhaji Talbe', NULL, 'ad', false, 'Male', '07013307386', NULL, 'MP, Urinalysis', '395', timezone('utc', now()), timezone('utc', now())),
  ('396', 'Umar Abubakar', NULL, 'ad', false, 'Male', '09060759826', NULL, 'Gen. Group, Widal', '396', timezone('utc', now()), timezone('utc', now())),
  ('397', 'Mudd Saleh', 20, '20', false, 'Male', '08034203395', NULL, 'Genotype', '397', timezone('utc', now()), timezone('utc', now())),
  ('398', 'Usman Gani Hassan', NULL, 'Ad', false, 'Male', NULL, NULL, 'Blood group', '398', timezone('utc', now()), timezone('utc', now())),
  ('399', 'Ababele Musa', NULL, 'Ad', false, 'Male', NULL, NULL, '—', '399', timezone('utc', now()), timezone('utc', now())),
  ('400', 'Adamu Hassan', NULL, 'Ad', false, 'Male', '08061504799', NULL, 'RBS', '400', timezone('utc', now()), timezone('utc', now())),
  ('401', 'Godwin Okoh', NULL, 'Ad', false, 'Male', '07060656294', NULL, 'RBS, RVS', '401', timezone('utc', now()), timezone('utc', now())),
  ('402', 'Ladi Daniel', 31, '31yo', false, 'Female', '07030665130', NULL, 'UA', '402', timezone('utc', now()), timezone('utc', now())),
  ('403', 'Rabily Isa', NULL, 'Ad', false, 'Male', '07012055985', NULL, 'RVS, Genotype, Premarital screening', '403', timezone('utc', now()), timezone('utc', now())),
  ('404', 'Hafsat Danladi', NULL, 'Ad', false, 'Female', '09139200577', NULL, 'Premarital screening', '404', timezone('utc', now()), timezone('utc', now())),
  ('405', 'Fatime Moko', NULL, 'Ad', false, 'Female', '08135979624', NULL, 'PT', '405', timezone('utc', now()), timezone('utc', now())),
  ('406', 'Adamu Muhammed', NULL, NULL, false, 'Male', NULL, NULL, 'MP, Widal, H.pylori, UA, Ca2+', '406', timezone('utc', now()), timezone('utc', now())),
  ('407', 'Samuel Joseph', NULL, NULL, false, 'Female', '07132735577', NULL, 'MP, Widal, UA, Blood group, RVS, H.pylori', '407', timezone('utc', now()), timezone('utc', now())),
  ('408', 'Muhammad Faysal Abdullah', NULL, NULL, false, 'Female', NULL, NULL, 'RBS', '408', timezone('utc', now()), timezone('utc', now())),
  ('409', 'Ira ulu', NULL, NULL, false, 'Unknown', NULL, NULL, 'P. Widal, Hb1c', '409', timezone('utc', now()), timezone('utc', now())),
  ('410', 'Muhammad Sayyina Saleh', NULL, 'Ad', false, 'Male', '07069650150', NULL, 'UA', '410', timezone('utc', now()), timezone('utc', now())),
  ('411', 'Aisha', NULL, 'Ad', false, 'Female', '07037385', NULL, 'MP, UA, PCV', '411', timezone('utc', now()), timezone('utc', now())),
  ('412', 'Bintu Mustapha', NULL, NULL, false, 'Female', NULL, NULL, 'Widal, PCV, RBS, Gen. RVS', '412', timezone('utc', now()), timezone('utc', now())),
  ('413', 'Malan Mulgoammat Bala', 20, '20 yrs', false, 'Female', '08038240076', NULL, 'MP, Widal, PCV', '413', timezone('utc', now()), timezone('utc', now())),
  ('414', 'Fatima Modu', 20, '20 yrs', false, 'Male', '07049459597', NULL, 'MP, Widal, PCV', '414', timezone('utc', now()), timezone('utc', now())),
  ('415', 'Clement Joseph', 29, '29 yrs', false, 'Male', '07025205388', NULL, 'P.Bs, PCV', '415', timezone('utc', now()), timezone('utc', now())),
  ('416', 'Zainabu Kachalla', 25, '25 yrs', false, 'Female', '09060069229', NULL, 'H.pylori', '416', timezone('utc', now()), timezone('utc', now())),
  ('417', 'Hassan Gubi', NULL, 'AD', false, 'Male', '08062732355', NULL, 'Blood group', '417', timezone('utc', now()), timezone('utc', now())),
  ('418', 'Idris Alhaji Idris', NULL, NULL, false, 'Unknown', NULL, NULL, 'PCV, RVS, Cr', '418', timezone('utc', now()), timezone('utc', now())),
  ('419', 'Fatima Adam', 38, '38 yrs', false, 'Female', '08064673798', NULL, 'LFT, Lipid Profile, EUC', '419', timezone('utc', now()), timezone('utc', now())),
  ('420', 'Maryam Sunday', 38, '38 yrs', false, 'Female', '07035436684', NULL, 'EUC, Ca2+, Urinalysis, PT, RBS', '420', timezone('utc', now()), timezone('utc', now())),
  ('421', 'Habiba Abubakar', 50, '50 yrs', false, 'Female', '07067588576', NULL, 'Euc, Ca2+, UA, RBS', '421', timezone('utc', now()), timezone('utc', now())),
  ('422', 'Aishatu Mohammed', 61, '61 yrs', false, 'Female', NULL, NULL, 'HbA1c, LFT, PCV, MP', '422', timezone('utc', now()), timezone('utc', now())),
  ('423', 'Rebeka Abogu', 15, '15 yrs', false, 'Female', NULL, NULL, 'Euc, MP, Widal, PCV, Urinalysis', '423', timezone('utc', now()), timezone('utc', now())),
  ('424', 'Maryam', 60, '60', false, 'Male', NULL, NULL, 'At Widal', '424', timezone('utc', now()), timezone('utc', now())),
  ('425', 'Abubakar Ahmadu Alhaji Modu', 37, '37', false, 'Male', '08032402467', NULL, 'MP, PCV, Widal, HBsAg, HCV, RBS, Genotype, General checkup, Stool UM, PSA, UA, EUC, LFT', '425', timezone('utc', now()), timezone('utc', now())),
  ('426', 'Usman Abubakar', 35, '35', false, 'Unknown', '08133535435', NULL, 'Lipid profile', '426', timezone('utc', now()), timezone('utc', now())),
  ('427', 'Isiyaka Muhammad', NULL, 'AD', false, 'Male', '07035591348', NULL, 'MP', '427', timezone('utc', now()), timezone('utc', now())),
  ('428', 'Shagba Stanley', 38, '38', false, 'Unknown', '08169927762', NULL, 'MP, Widal, PCV, H.pylori', '428', timezone('utc', now()), timezone('utc', now())),
  ('429', 'Nasir Kaumi Sheriff', 19, '19', false, 'Male', '08060543745', NULL, 'Genotype', '429', timezone('utc', now()), timezone('utc', now())),
  ('430', 'Kaumi Sheriff', NULL, 'AD', false, 'Unknown', NULL, NULL, 'Blood group, Genotype', '430', timezone('utc', now()), timezone('utc', now())),
  ('431', 'Elijah Noah Linus', 38, '38 yrs', false, 'Male', NULL, NULL, 'MP, Widal, RVS, Genotype, Blood group', '431', timezone('utc', now()), timezone('utc', now())),
  ('432', 'John Ukpeh', NULL, '31y', true, 'Female', NULL, NULL, 'RVS', '432', timezone('utc', now()), timezone('utc', now())),
  ('433', 'Hajiya Amina Abdulsalam', NULL, 'AD', false, 'Female', '08035048521', NULL, 'Vit B12', '433', timezone('utc', now()), timezone('utc', now())),
  ('434', 'Adila Abubakar', NULL, 'AD', false, 'Female', '07075856992', NULL, 'Genotype', '434', timezone('utc', now()), timezone('utc', now())),
  ('435', 'Moh''d Ali', NULL, 'AD', false, 'Male', NULL, NULL, 'Genotype', '435', timezone('utc', now()), timezone('utc', now())),
  ('436', 'Usman Mustapha', NULL, 'AD', false, 'Female', NULL, NULL, 'UA', '436', timezone('utc', now()), timezone('utc', now())),
  ('437', 'James Siles', 26, '26 yrs', false, 'Unknown', NULL, NULL, 'MP, Widal', '437', timezone('utc', now()), timezone('utc', now())),
  ('438', 'Rakiya mohammed', 35, '35 yrs', false, 'Female', '07049490507', NULL, 'ALS', '438', timezone('utc', now()), timezone('utc', now())),
  ('439', 'Adamu Joseph', NULL, 'AD', false, 'Male', '08068617305', NULL, 'MP, Widal, PCV, RBS', '439', timezone('utc', now()), timezone('utc', now())),
  ('440', 'Hauwa Mustapha', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '440', timezone('utc', now()), timezone('utc', now())),
  ('441', 'Maman Modu', NULL, 'AD', false, 'Female', '08061290831', NULL, 'Genotype', '441', timezone('utc', now()), timezone('utc', now())),
  ('442', 'Mustapha Uba', NULL, 'AD', false, 'Male', NULL, NULL, 'Genotype', '442', timezone('utc', now()), timezone('utc', now())),
  ('443', 'Ali Ali Modu', NULL, 'AD', false, 'Male', '08056560826', NULL, 'MP, Widal', '443', timezone('utc', now()), timezone('utc', now())),
  ('444', 'Babagana Dajimi', 41, '41 yrs', false, 'Male', NULL, NULL, 'MP, Widal, EUC, PCV, Ca2+', '444', timezone('utc', now()), timezone('utc', now())),
  ('445', 'Alura Mohammed', 45, '45 yrs', false, 'Male', NULL, NULL, 'MP, Widal', '445', timezone('utc', now()), timezone('utc', now())),
  ('446', 'Aisha Yacudima', NULL, 'AD', false, 'Female', '08162096056', NULL, 'FBC, HbA1c, RVS, VDRL', '446', timezone('utc', now()), timezone('utc', now())),
  ('447', 'Renatu Musa', NULL, 'AD', false, 'Female', NULL, NULL, 'UA, Ca2+', '447', timezone('utc', now()), timezone('utc', now())),
  ('448', 'Florian Alh Malde', NULL, 'AD', false, 'Male', '07056550003', NULL, 'MP, Widal', '448', timezone('utc', now()), timezone('utc', now())),
  ('449', 'Regrice Stephen', 28, '28 yrs', false, 'Female', '07062291357', NULL, 'Genotype, Blood group, HBsAg, HCV, VDRL, RVS, H.pylori, MP, Widal', '449', timezone('utc', now()), timezone('utc', now())),
  ('450', 'Fatime Titus', 20, '20', false, 'Female', NULL, NULL, 'MP, Widal, PCV', '450', timezone('utc', now()), timezone('utc', now())),
  ('451', 'Deisy Abba', 28, '28', false, 'Female', '08134418467', NULL, 'PT', '451', timezone('utc', now()), timezone('utc', now())),
  ('452', 'Usman Lawan Abubakar', 33, '33 yrs', false, 'Male', NULL, NULL, 'UA', '452', timezone('utc', now()), timezone('utc', now())),
  ('453', 'Abubakar Sani Mohammad', 11, '11 yrs', false, 'Male', NULL, NULL, 'Widal', '453', timezone('utc', now()), timezone('utc', now())),
  ('454', 'Umar Sadiq', 35, '35 yrs', false, 'Male', '07088809102', NULL, 'UA', '454', timezone('utc', now()), timezone('utc', now())),
  ('455', 'Patience Bello', 26, '26 yrs', false, 'Female', '08068998351', NULL, 'MP, PT, Ca2+, PCV', '455', timezone('utc', now()), timezone('utc', now())),
  ('456', 'Yakubu Yuhana', 28, '28 yrs', false, 'Female', NULL, NULL, 'Testosterone, HBsAg, Semen Analysis', '456', timezone('utc', now()), timezone('utc', now())),
  ('457', 'Bashir Mustapha Tijjani', NULL, NULL, false, 'Unknown', NULL, NULL, '—', '457', timezone('utc', now()), timezone('utc', now())),
  ('458', 'Jofiya Dan', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '458', timezone('utc', now()), timezone('utc', now())),
  ('459', 'Amina Yaya Musa', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '459', timezone('utc', now()), timezone('utc', now())),
  ('460', 'Regrice Stephen', NULL, 'AD', false, 'Female', NULL, NULL, 'Urine MCS', '460', timezone('utc', now()), timezone('utc', now())),
  ('461', 'Abdulaziz Abdullahi Mbugu', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal', '461', timezone('utc', now()), timezone('utc', now())),
  ('462', 'Gotima Alhaji Bake', NULL, 'AD', false, 'Male', '08066862271', NULL, 'Genotype', '462', timezone('utc', now()), timezone('utc', now())),
  ('463', 'Mohammed Ali', NULL, 'AD', false, 'Male', NULL, NULL, 'Hepatitis B', '463', timezone('utc', now()), timezone('utc', now())),
  ('464', 'Aisha Abubakar', NULL, 'AD', false, 'Female', NULL, NULL, 'HBsAg', '464', timezone('utc', now()), timezone('utc', now())),
  ('465', 'Asmau Haliru Saleh', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal, H.pylori, Ca2+, UA', '465', timezone('utc', now()), timezone('utc', now())),
  ('466', 'Zarau Shuabu', NULL, NULL, false, 'Unknown', NULL, NULL, 'UA, PCV', '466', timezone('utc', now()), timezone('utc', now())),
  ('467', 'Mrs Keltu Simion', 28, '28', false, 'Female', '07034061917', NULL, 'EUC, UA, Ca', '467', timezone('utc', now()), timezone('utc', now())),
  ('468', 'Mary Isa', 28, '28', false, 'Female', '08030798664', NULL, 'FBS', '468', timezone('utc', now()), timezone('utc', now())),
  ('469', 'Mustapha Musa Garu', NULL, 'AD', false, 'Male', NULL, NULL, 'Widal', '469', timezone('utc', now()), timezone('utc', now())),
  ('470', 'Ibrahim Benedict', 26, '26', false, 'Male', NULL, NULL, 'B12', '470', timezone('utc', now()), timezone('utc', now())),
  ('471', 'Fatima Ibrahim', NULL, 'AD', false, 'Female', NULL, NULL, 'EUC, Ca2+', '471', timezone('utc', now()), timezone('utc', now())),
  ('472', 'Zara Umar', 15, '15 yrs', false, 'Female', NULL, NULL, 'Ali, HBsAg, PT', '472', timezone('utc', now()), timezone('utc', now())),
  ('473', 'Moh''d Sheriff', NULL, 'AD', false, 'Male', NULL, NULL, 'H.pylori', '473', timezone('utc', now()), timezone('utc', now())),
  ('474', 'Rhoda Tanko', NULL, 'AD', false, 'Female', '07064114406', NULL, 'MP, Widal', '474', timezone('utc', now()), timezone('utc', now())),
  ('475', 'Khadija Ali', NULL, 'AD', false, 'Female', '08061375281', NULL, 'MP, Widal, PT', '475', timezone('utc', now()), timezone('utc', now())),
  ('476', 'Hauwa Yahaya', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal, PCV', '476', timezone('utc', now()), timezone('utc', now())),
  ('477', 'Dr. Kaltum Ali', NULL, 'AD', false, 'Female', '080533353409', NULL, 'MP, Widal, LFT, EUC', '477', timezone('utc', now()), timezone('utc', now())),
  ('478', 'Zainab Usman', NULL, 'AD', false, 'Female', '081291642600', NULL, 'PCV', '478', timezone('utc', now()), timezone('utc', now())),
  ('479', 'Joan Dajiyo', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '479', timezone('utc', now()), timezone('utc', now())),
  ('480', 'Abdullahi Mohammed', NULL, 'AD', false, 'Male', NULL, NULL, 'UA, Ca2+', '480', timezone('utc', now()), timezone('utc', now())),
  ('481', 'Mala Abubakar', NULL, '140', true, 'Male', '09067145815', NULL, 'Widal, PCV, RBS', '481', timezone('utc', now()), timezone('utc', now())),
  ('482', 'Muhammad Umar Abubakar', NULL, 'AD', false, 'Female', NULL, NULL, 'Urine m/c/s, FBS', '482', timezone('utc', now()), timezone('utc', now())),
  ('483', 'Khadijatu Adamu Abdullahi', NULL, 'AD', false, 'Male', '08060928013', NULL, 'EUC, LFC', '483', timezone('utc', now()), timezone('utc', now())),
  ('484', 'Abdullahi Mohammed Ayuba', NULL, 'AD', false, 'Male', NULL, NULL, 'HBV, Creatinine, PCV, RBS', '484', timezone('utc', now()), timezone('utc', now())),
  ('485', 'Mohammed Yusuf', NULL, 'AD', false, 'Male', NULL, NULL, 'HBV, Creatinine, RBS', '485', timezone('utc', now()), timezone('utc', now())),
  ('486', 'Sadiq Malik', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS', '486', timezone('utc', now()), timezone('utc', now())),
  ('487', 'Samma Moh''d', 88, '88 yrs', false, 'Female', '08168025136', NULL, 'Genotype, MP, Widal, EUC', '487', timezone('utc', now()), timezone('utc', now())),
  ('488', 'Keltu L Uba', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, ESR, H.pylori', '488', timezone('utc', now()), timezone('utc', now())),
  ('489', 'Idris Mustafa', NULL, 'AD', false, 'Male', '07035373954', NULL, 'PCV', '489', timezone('utc', now()), timezone('utc', now())),
  ('490', 'Sarah Abubakar Ahmed', NULL, 'AD', false, 'Female', NULL, NULL, 'H.pylori', '490', timezone('utc', now()), timezone('utc', now())),
  ('491', 'Zuwaira Abdullahi', 22, '22 yrs', false, 'Female', NULL, NULL, 'HgbA1, Genotype', '491', timezone('utc', now()), timezone('utc', now())),
  ('492', 'Idris Musa', 28, '28 yrs', false, 'Male', NULL, NULL, 'Genotype', '492', timezone('utc', now()), timezone('utc', now())),
  ('493', 'Abbe Moh''d', NULL, 'AD', false, 'Male', '08064980740', NULL, 'Blood group, MP, PCV', '493', timezone('utc', now()), timezone('utc', now())),
  ('494', 'Maryam Abubakar', 18, '18', false, 'Female', NULL, NULL, 'Uric Acid', '494', timezone('utc', now()), timezone('utc', now())),
  ('495', 'Hauwa Isayaku', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '495', timezone('utc', now()), timezone('utc', now())),
  ('496', 'Alhaji bunu bukar', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, PCV', '496', timezone('utc', now()), timezone('utc', now())),
  ('497', 'Mustaphia Mohammed', NULL, 'AD', false, 'Male', NULL, NULL, 'Urine mcs, Urinalysis', '497', timezone('utc', now()), timezone('utc', now())),
  ('498', 'Zaharadeen Umar', NULL, 'AD', false, 'Male', '08068612159', NULL, 'Blood group, Genotype', '498', timezone('utc', now()), timezone('utc', now())),
  ('499', 'Halina Moh''d', 18, '18 yrs', false, 'Female', '09061358113', NULL, 'MP, Widal', '499', timezone('utc', now()), timezone('utc', now())),
  ('500', 'Hamziye Buka Moh''d', NULL, 'AD', false, 'Female', '08030632229', NULL, 'Gen, RVS, HBsAg, HCV', '500', timezone('utc', now()), timezone('utc', now())),
  ('501', 'Ibrahim Bunu', NULL, 'AD', false, 'Male', '07063222222', NULL, 'MP', '501', timezone('utc', now()), timezone('utc', now())),
  ('502', 'Binta Joshun', NULL, 'AD', false, 'Male', '07032974307', NULL, 'PT', '502', timezone('utc', now()), timezone('utc', now())),
  ('503', 'Usman Bitrus', 30, '30', false, 'Male', NULL, NULL, 'Urine Analysis, MCS, Semen Analysis, UA', '503', timezone('utc', now()), timezone('utc', now())),
  ('504', 'Fatima Muhammad', 33, '33', false, 'Female', '07066606105', NULL, 'UA, Ca2+, RBS', '504', timezone('utc', now()), timezone('utc', now())),
  ('505', 'John Saleh', NULL, 'AD', false, 'Male', '08103783318', NULL, 'BS', '505', timezone('utc', now()), timezone('utc', now())),
  ('506', 'Prosperus Samuel', NULL, NULL, false, 'Unknown', NULL, NULL, 'MCS, HBsAg', '506', timezone('utc', now()), timezone('utc', now())),
  ('507', 'Babagana Kyari', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS, Uric acid', '507', timezone('utc', now()), timezone('utc', now())),
  ('508', 'Ali Mohamed', NULL, 'AD', false, 'Male', '07032917499', NULL, 'Gen, Blo, Pbs', '508', timezone('utc', now()), timezone('utc', now())),
  ('509', 'Samuel Joseph', NULL, 'AD', false, 'Male', '07032938094', NULL, 'Gen, RVS, HBsAg, MP, Widal, PCV', '509', timezone('utc', now()), timezone('utc', now())),
  ('510', 'Abubakar Moh''d', NULL, 'AD', false, 'Male', NULL, NULL, 'EUC, Lipid Profile, MP, Widal, PCV', '510', timezone('utc', now()), timezone('utc', now())),
  ('511', 'Abdullahi Hassan', NULL, NULL, false, 'Male', NULL, NULL, 'H.pylori', '511', timezone('utc', now()), timezone('utc', now())),
  ('512', 'Zainabu Isa', NULL, 'AD', false, 'Female', '08181945160', NULL, 'RVS, H.pylori, MP', '512', timezone('utc', now()), timezone('utc', now())),
  ('513', 'Abdullahi Yusuf Sule', 52, '52', false, 'Male', '070382450556', NULL, 'MP, Widal, PCV', '513', timezone('utc', now()), timezone('utc', now())),
  ('514', 'Muhammad Elmustapha', 45, '45', false, 'Male', NULL, NULL, 'C EUC, Lipid profile, UA, MCS, MP, TSH, Widal', '514', timezone('utc', now()), timezone('utc', now())),
  ('515', 'Abdullahi Bukar', 37, '37 yrs', false, 'Male', NULL, NULL, 'UA, PCV', '515', timezone('utc', now()), timezone('utc', now())),
  ('516', 'Umar Ali', NULL, 'AD', false, 'Male', '08075332030', NULL, 'UA, H.pylori, Urine MCS', '516', timezone('utc', now()), timezone('utc', now())),
  ('517', 'Zara Abubakar Musa', 17, '17 yrs', false, 'Female', '07033401161', NULL, 'LFT, PCV, Ca2+, ESR', '517', timezone('utc', now()), timezone('utc', now())),
  ('518', 'Muhammad Ali Mustapha', NULL, 'AD', false, 'Male', NULL, NULL, 'FBC, Vit B12', '518', timezone('utc', now()), timezone('utc', now())),
  ('519', 'Mohammed Alhaji Ahmed', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '519', timezone('utc', now()), timezone('utc', now())),
  ('520', 'Abubakar Moh''d', NULL, '1424 hrs', true, 'Male', '08137596782', NULL, 'HBsAg, HCV, H.pylori, EUC, UA, Ca', '520', timezone('utc', now()), timezone('utc', now())),
  ('521', 'Godwin Mercy', NULL, 'Adl', true, 'Male', '07043554666', NULL, 'H.pylori', '521', timezone('utc', now()), timezone('utc', now())),
  ('522', 'Iliyasu Ahmadi', NULL, 'AD', false, 'Male', '07060406373', NULL, 'PCV', '522', timezone('utc', now()), timezone('utc', now())),
  ('523', 'Maimuna Aliyu', NULL, 'AD', false, 'Female', NULL, NULL, 'EUC, GBC', '523', timezone('utc', now()), timezone('utc', now())),
  ('524', 'Bngr Bunu Buka', NULL, 'AD', false, 'Male', '09030663681', NULL, 'PCV', '524', timezone('utc', now()), timezone('utc', now())),
  ('525', 'Bulama Abba', 70, '70', false, 'Female', NULL, NULL, 'H.pylori, Uric acid', '525', timezone('utc', now()), timezone('utc', now())),
  ('526', 'Amina Ibrahim', NULL, 'AD', false, 'Female', '08038588703', NULL, 'UA', '526', timezone('utc', now()), timezone('utc', now())),
  ('527', 'Musa Ibrahim', NULL, 'AD', false, 'Female', NULL, NULL, 'RVS', '527', timezone('utc', now()), timezone('utc', now())),
  ('528', 'Sulaiba Mohammed', NULL, 'AD', false, 'Male', NULL, NULL, 'RVS', '528', timezone('utc', now()), timezone('utc', now())),
  ('529', 'Iliyse Ali', NULL, 'AD', false, 'Male', '08032091642', NULL, 'MP, Widal, PCV', '529', timezone('utc', now()), timezone('utc', now())),
  ('530', 'Pona Dauda', NULL, 'AD', false, 'Male', NULL, NULL, 'FBS, Blood group, Genotype', '530', timezone('utc', now()), timezone('utc', now())),
  ('531', 'Mohammed Ali', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, Blood group, Urinalysis, RBS', '531', timezone('utc', now()), timezone('utc', now())),
  ('532', 'Halima A Liman', NULL, 'Ad', false, 'Female', '07043450099', NULL, 'PT', '532', timezone('utc', now()), timezone('utc', now())),
  ('533', 'Gadiya Ndaya', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '533', timezone('utc', now()), timezone('utc', now())),
  ('534', 'Bilkisu', NULL, '140', true, 'Female', NULL, NULL, 'PCV, MP', '534', timezone('utc', now()), timezone('utc', now())),
  ('535', 'Salisu bukar Ngulde', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS, MP', '535', timezone('utc', now()), timezone('utc', now())),
  ('536', 'Binta Joshua', NULL, 'AD', false, 'Female', '08068454593', NULL, 'MP, Widal, PCV', '536', timezone('utc', now()), timezone('utc', now())),
  ('537', 'Abdullahi Mohd', NULL, 'AD', false, 'Male', '08027379694', NULL, 'UA', '537', timezone('utc', now()), timezone('utc', now())),
  ('538', 'Aisha Abubakar', NULL, 'AD', false, 'Female', '08029822736', NULL, '2HPP, HbA1c', '538', timezone('utc', now()), timezone('utc', now())),
  ('539', 'Maryam Hassan', NULL, 'AD', false, 'Female', '08036192141', NULL, 'Blood group &amp; Genotype', '539', timezone('utc', now()), timezone('utc', now())),
  ('540', 'Yanfa Andru', NULL, 'AD', false, 'Male', NULL, NULL, '—', '540', timezone('utc', now()), timezone('utc', now())),
  ('541', 'Hauwa Yahaya', NULL, 'AP', true, 'Female', NULL, NULL, 'UA, Widal, MP, PCV, Urine Analysis / MCS', '541', timezone('utc', now()), timezone('utc', now())),
  ('542', 'Manni Moh''d', NULL, 'AD', false, 'Male', '07039803790', NULL, 'BG, Hb genotype', '542', timezone('utc', now()), timezone('utc', now())),
  ('543', 'Aisha mari Sambo', NULL, 'AD', false, 'Female', NULL, NULL, 'VB12, H.pylori', '543', timezone('utc', now()), timezone('utc', now())),
  ('544', 'Fatima Buka Gujun', NULL, '5m', true, 'Female', NULL, NULL, 'Urine D, PCV', '544', timezone('utc', now()), timezone('utc', now())),
  ('545', 'Aisha Modu Kuru', NULL, 'AD', false, 'Female', '09121275921', NULL, 'Genotype', '545', timezone('utc', now()), timezone('utc', now())),
  ('546', 'Saratu Usman Abdullahi', NULL, 'AD', false, 'Female', NULL, NULL, 'HbA1c', '546', timezone('utc', now()), timezone('utc', now())),
  ('547', 'Abdullahi Usman Bida', 57, '57yo', false, 'Male', '08140708140', NULL, 'Creatinine, RVS', '547', timezone('utc', now()), timezone('utc', now())),
  ('548', 'Hafsa Mel''imse', NULL, '18us', true, 'Female', '09039363661', NULL, 'PCV', '548', timezone('utc', now()), timezone('utc', now())),
  ('549', 'Hafsat Ibrahim Hassan', 27, '27yrs', false, 'Female', NULL, NULL, '—', '549', timezone('utc', now()), timezone('utc', now())),
  ('550', 'Shiktira Sauda', 18, '18yrs', false, 'Female', NULL, NULL, 'UA', '550', timezone('utc', now()), timezone('utc', now())),
  ('551', 'Salamatou Mohammed', 26, '26yrs', false, 'Female', NULL, NULL, 'PCV, B12, H.pylori, Ca VDR', '551', timezone('utc', now()), timezone('utc', now())),
  ('552', 'Godiya Joseph', NULL, 'AD', false, 'Female', '07031307383', NULL, 'MP, Widal', '552', timezone('utc', now()), timezone('utc', now())),
  ('553', 'Gideon John', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, PCV', '553', timezone('utc', now()), timezone('utc', now())),
  ('554', 'Mutah Madu', NULL, 'AD', false, 'Male', '08022747543', NULL, 'H.pylori, UA', '554', timezone('utc', now()), timezone('utc', now())),
  ('555', 'Bitrus Ishaya Chiwar', NULL, 'AD', false, 'Male', NULL, NULL, 'Blood group, Hb Genotype', '555', timezone('utc', now()), timezone('utc', now())),
  ('556', 'Deborah John', NULL, 'AB', true, 'Female', NULL, NULL, 'Blood group, Hb Genotype', '556', timezone('utc', now()), timezone('utc', now())),
  ('557', 'Fatima Modu Usman Gana', 19, '19yo', false, 'Female', '08146820239', NULL, 'PT', '557', timezone('utc', now()), timezone('utc', now())),
  ('558', 'Abdullahi Usman Bidda', 57, '57yo', false, 'Male', NULL, NULL, 'FBS', '558', timezone('utc', now()), timezone('utc', now())),
  ('559', 'Fatima Sheriff', NULL, 'AD', false, 'Female', NULL, NULL, 'Vitamin D, UA, Calcium', '559', timezone('utc', now()), timezone('utc', now())),
  ('560', 'Aisha Kura', NULL, 'AD', false, 'Female', NULL, NULL, 'TSH, T3, T4, EUC, RBS, Calcium', '560', timezone('utc', now()), timezone('utc', now())),
  ('561', 'Sadiq Modu Fu-e', NULL, 'AD', false, 'Female', '09017134665', NULL, 'HbA1c, EUC', '561', timezone('utc', now()), timezone('utc', now())),
  ('562', 'Ahmed Ali', 20, '20yrs', false, 'Male', NULL, NULL, 'HUSA', '562', timezone('utc', now()), timezone('utc', now())),
  ('563', 'Aisha Yawudima', NULL, 'AD', false, 'Female', NULL, NULL, 'B Hcg', '563', timezone('utc', now()), timezone('utc', now())),
  ('564', 'Rabeh David Yusuf', 88, '88yo', false, 'Female', NULL, NULL, 'PT', '564', timezone('utc', now()), timezone('utc', now())),
  ('565', 'Hajiya Zara Mustapha', NULL, 'AD', false, 'Female', '08080446919', NULL, 'MP, Widal, H.pylori', '565', timezone('utc', now()), timezone('utc', now())),
  ('566', 'Sarah Kefas', 36, '36yrs', false, 'Female', '07035532063', NULL, 'Urine MCS', '566', timezone('utc', now()), timezone('utc', now())),
  ('567', 'Abdullahi Mohammed', NULL, '24n', true, 'Male', '09026963887', NULL, 'PCV', '567', timezone('utc', now()), timezone('utc', now())),
  ('568', 'Rakiya Abdullahi', NULL, 'AD', false, 'Female', NULL, NULL, 'Creatinine', '568', timezone('utc', now()), timezone('utc', now())),
  ('569', 'Moh''d Wakar', NULL, 'AD', false, 'Male', '08030808805', NULL, '—', '569', timezone('utc', now()), timezone('utc', now())),
  ('570', 'Alhagi Modu', 32, '32yrs', false, 'Male', NULL, NULL, 'HbA1c', '570', timezone('utc', now()), timezone('utc', now())),
  ('571', 'Kefas Melgui', NULL, 'AD', false, 'Male', NULL, NULL, 'Urine MCS, MP', '571', timezone('utc', now()), timezone('utc', now())),
  ('572', 'Zarah Mukhtar', 72, '72yrs', false, 'Female', '08035686602', NULL, 'MP, Widal', '572', timezone('utc', now()), timezone('utc', now())),
  ('573', 'Harun Mukhtar', 10, '10yrs', false, 'Male', NULL, NULL, 'MP, Widal', '573', timezone('utc', now()), timezone('utc', now())),
  ('574', 'Hadiza Yunus', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '574', timezone('utc', now()), timezone('utc', now())),
  ('575', 'Fahad Musa', NULL, 'Ad', false, 'Male', NULL, NULL, 'MP, Widal', '575', timezone('utc', now()), timezone('utc', now())),
  ('576', 'Mercy Sessi', NULL, 'AD', false, 'Female', NULL, NULL, 'HBsAg', '576', timezone('utc', now()), timezone('utc', now())),
  ('577', 'Aisha Hemu', NULL, 'AD', false, 'Female', '07068218055', NULL, 'PT', '577', timezone('utc', now()), timezone('utc', now())),
  ('578', 'Hamza mohammad', 28, '28yo', false, 'Male', NULL, NULL, 'T3, T4, TSH, Prolactin, PSA, Lipid profile', '578', timezone('utc', now()), timezone('utc', now())),
  ('579', 'Deremich Joseph', NULL, 'AD', false, 'Male', NULL, NULL, 'Urine MCS', '579', timezone('utc', now()), timezone('utc', now())),
  ('580', 'Hassan Hamza', NULL, 'AD', false, 'Female', NULL, NULL, 'UA, Ca', '580', timezone('utc', now()), timezone('utc', now())),
  ('581', 'Falmata Mohammed Alkali', NULL, '25y/o', true, 'Female', NULL, NULL, 'Urinalysis, urine m/c/s', '581', timezone('utc', now()), timezone('utc', now())),
  ('582', 'Queen Moses', NULL, '20-4-S', true, 'Female', NULL, NULL, 'PT', '582', timezone('utc', now()), timezone('utc', now())),
  ('583', 'Ismaila Muktari Chidi', 47, '47yrs', false, 'Male', '09061393198', NULL, 'MP, Widal, RVS', '583', timezone('utc', now()), timezone('utc', now())),
  ('584', 'Abraham Jonah', 31, '31yrs', false, 'Male', '08160093443', NULL, 'MP, Widal, RBS', '584', timezone('utc', now()), timezone('utc', now())),
  ('585', 'Joshua Ibrahim', NULL, 'AD', false, 'Male', '07033130554', NULL, 'RVS', '585', timezone('utc', now()), timezone('utc', now())),
  ('586', 'Adamu Harba Yauba', 32, '32yrs', false, 'Male', NULL, NULL, 'MP, Widal, HBsAg, PCV', '586', timezone('utc', now()), timezone('utc', now())),
  ('587', 'Suzana David', 27, '27yrs', false, 'Female', '09158936619', NULL, 'MP, Widal', '587', timezone('utc', now()), timezone('utc', now())),
  ('588', 'Maryam Makan', NULL, 'AD', false, 'Female', '08060578599', NULL, 'MP, Widal', '588', timezone('utc', now()), timezone('utc', now())),
  ('589', 'John Simon', 26, '26yrs', false, 'Male', NULL, NULL, 'MP, Widal, H.pylori', '589', timezone('utc', now()), timezone('utc', now())),
  ('590', 'Maina Zamdai', NULL, '34-y/o', true, 'Male', '08068976665', NULL, 'RBS', '590', timezone('utc', now()), timezone('utc', now())),
  ('591', 'Fatima M.', NULL, 'AD', false, 'Female', NULL, NULL, 'FBC, MP, Widal, H.pylori', '591', timezone('utc', now()), timezone('utc', now())),
  ('592', 'Fatima Malcher', 18, '18yo', false, 'Female', NULL, NULL, 'PT', '592', timezone('utc', now()), timezone('utc', now())),
  ('593', 'Zainab Haruna', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '593', timezone('utc', now()), timezone('utc', now())),
  ('594', 'Mariya Mafru', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '594', timezone('utc', now()), timezone('utc', now())),
  ('595', 'Sadiq Bolon', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '595', timezone('utc', now()), timezone('utc', now())),
  ('596', 'Ahmed A Bukar', NULL, 'AD', false, 'Unknown', '08063439327', NULL, 'H-pylori', '596', timezone('utc', now()), timezone('utc', now())),
  ('597', 'Ibrahim Yusuf', NULL, 'AD', false, 'Male', NULL, NULL, 'FBS, UA', '597', timezone('utc', now()), timezone('utc', now())),
  ('598', 'Ibrahim Niyass Animasahun', NULL, 'AD', false, 'Male', '09037889282', NULL, 'Genotype, Blood group', '598', timezone('utc', now()), timezone('utc', now())),
  ('599', 'Hyelni Ola', NULL, '24-8', true, 'Female', NULL, NULL, 'PCV, Blood group, EUC', '599', timezone('utc', now()), timezone('utc', now())),
  ('600', 'Emmanuel Ola', 28, '28yrs', false, 'Male', '08088553814', NULL, 'RVS, PCV, HBsAg, Blood group, Genotype', '600', timezone('utc', now()), timezone('utc', now())),
  ('601', 'Umar Yawur', NULL, 'AD', false, 'Male', NULL, NULL, 'UA', '601', timezone('utc', now()), timezone('utc', now())),
  ('602', 'Ishaku Joshua', 29, '29-yrs', false, 'Male', '08145878015', NULL, 'MP, Widal, Urine M/C/S', '602', timezone('utc', now()), timezone('utc', now())),
  ('603', 'Fatima Abdulsalam', 22, '22yo', false, 'Female', '08034292245', NULL, 'PCV', '603', timezone('utc', now()), timezone('utc', now())),
  ('604', 'Musa Sandau', NULL, NULL, false, 'Unknown', '08022887500', NULL, 'EUC, Prolactin, Test, Ca, Alb, UA, VDRL, Mg, Lipid profile', '604', timezone('utc', now()), timezone('utc', now())),
  ('605', 'Fatima Ibrahim', NULL, '1010', true, 'Female', NULL, NULL, 'MP, Widal', '605', timezone('utc', now()), timezone('utc', now())),
  ('606', 'Hyghel Oba', 25, '25', false, 'Unknown', NULL, NULL, 'Widal, UA', '606', timezone('utc', now()), timezone('utc', now())),
  ('607', 'Mohammad Isa', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS, Calcium', '607', timezone('utc', now()), timezone('utc', now())),
  ('608', 'Alhaji Iliya', NULL, 'AD', false, 'Male', '070411157848', NULL, 'PT', '608', timezone('utc', now()), timezone('utc', now())),
  ('609', 'Aisha Usman', NULL, 'AS', true, 'Female', NULL, NULL, 'Calcium', '609', timezone('utc', now()), timezone('utc', now())),
  ('610', 'Aisha Ibrahim Hassan', 15, '15-yrs', false, 'Female', NULL, NULL, '—', '610', timezone('utc', now()), timezone('utc', now())),
  ('611', 'Mohammed Alhaji', 70, '70yo', false, 'Male', NULL, NULL, 'Blood group, RVS', '611', timezone('utc', now()), timezone('utc', now())),
  ('612', 'Abby Mara', 22, '22yo', false, 'Male', NULL, NULL, 'Stool, MP, Widal', '612', timezone('utc', now()), timezone('utc', now())),
  ('613', 'Fatima Abdullahi', 24, '24yo', false, 'Female', '07038450556', NULL, 'Blood group, genotype', '613', timezone('utc', now()), timezone('utc', now())),
  ('614', 'Kashim Yerima', 58, '58yo', false, 'Male', '08067501835', NULL, 'MP, Widal', '614', timezone('utc', now()), timezone('utc', now())),
  ('615', 'Mustapha Bone', NULL, 'AD', false, 'Male', NULL, NULL, 'Gen, RBS', '615', timezone('utc', now()), timezone('utc', now())),
  ('616', 'Abubakar Abdullahi', NULL, '17y', true, 'Male', NULL, NULL, 'Genotype', '616', timezone('utc', now()), timezone('utc', now())),
  ('617', 'Garba Adam', NULL, 'AD', false, 'Male', '09123024646', NULL, 'Genotype', '617', timezone('utc', now()), timezone('utc', now())),
  ('618', 'Nathan Maina', NULL, 'AD', false, 'Male', NULL, NULL, 'UA', '618', timezone('utc', now()), timezone('utc', now())),
  ('619', 'Mohammed Ibn', 27, '27yrs', false, 'Male', NULL, NULL, 'MP, Widal', '619', timezone('utc', now()), timezone('utc', now())),
  ('620', 'Kaltumi Alaba', 21, '21-yrs', false, 'Female', '07010821971', NULL, 'PT', '620', timezone('utc', now()), timezone('utc', now())),
  ('621', 'Fatima Kura', NULL, 'A', true, 'Female', NULL, NULL, 'MP, Widal, H.pylori, B12', '621', timezone('utc', now()), timezone('utc', now())),
  ('622', 'Muhammad Guni Kafab', NULL, 'AD', false, 'Male', '08160108394', NULL, 'UA, MP, Widal, PCV', '622', timezone('utc', now()), timezone('utc', now())),
  ('623', 'Ba Shatima', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal', '623', timezone('utc', now()), timezone('utc', now())),
  ('624', 'Keltu Simon', NULL, 'AD', false, 'Female', NULL, NULL, 'FBS', '624', timezone('utc', now()), timezone('utc', now())),
  ('625', 'Amma Yauyo', NULL, '324-1', true, 'Male', '07031983078', NULL, 'PCV, H.pylori', '625', timezone('utc', now()), timezone('utc', now())),
  ('626', 'Zainab Isa', 25, '25yo', false, 'Female', '08181945160', NULL, 'PT', '626', timezone('utc', now()), timezone('utc', now())),
  ('627', 'Abdullahi Bukar', 37, '37yo', false, 'Female', NULL, NULL, 'UA', '627', timezone('utc', now()), timezone('utc', now())),
  ('628', 'Ba Shatima', NULL, 'AD', false, 'Male', NULL, NULL, 'UA, Abs', '628', timezone('utc', now()), timezone('utc', now())),
  ('663', 'Babajo Ahmad', 55, '55yrs', false, 'Male', NULL, NULL, 'LFT, Widal, P/P', '663', timezone('utc', now()), timezone('utc', now())),
  ('664', 'Alhaji Buba Mala', NULL, 'AD', false, 'Male', '08089563236', NULL, 'MP, Widal, H.pylori', '664', timezone('utc', now()), timezone('utc', now())),
  ('665', 'Gambo Mohammed Gambo', 44, '44yrs', false, 'Male', '08130696143', NULL, 'Genotype, Blood group, HbSg', '665', timezone('utc', now()), timezone('utc', now())),
  ('666', 'Ibrahim Mohammed Gambo', 74, '74yrs', false, 'Male', NULL, NULL, 'Genotype, Blood group, HbSg', '666', timezone('utc', now()), timezone('utc', now())),
  ('667', 'Hadiza Mohammed II', 21, '21yrs', false, 'Female', NULL, NULL, 'Genotype, Blood group, HbSg', '667', timezone('utc', now()), timezone('utc', now())),
  ('668', 'Sunday Yusuf', 33, '33yrs', false, 'Male', '07069307304', NULL, 'PCV, MP', '668', timezone('utc', now()), timezone('utc', now())),
  ('669', 'James Joshua', 93, '93yrs', false, 'Male', '08103400403', NULL, 'H.pylori', '669', timezone('utc', now()), timezone('utc', now())),
  ('670', 'Abdullahi Sani', 28, '28yrs', false, 'Male', NULL, NULL, 'HbA1c, VB12', '670', timezone('utc', now()), timezone('utc', now())),
  ('671', 'Tijjani Ali', NULL, '324yo', true, 'Male', '08037161896', NULL, 'UA, Ca2+', '671', timezone('utc', now()), timezone('utc', now())),
  ('672', 'Mohammed Baba', 40, '40yrs', false, 'Male', '08067145947', NULL, 'Urine M/C/S', '672', timezone('utc', now()), timezone('utc', now())),
  ('673', 'Falmata Modu', 32, '32yo', false, 'Female', NULL, NULL, 'B12 &amp; D, Ca2+', '673', timezone('utc', now()), timezone('utc', now())),
  ('674', 'Usman Buba', 40, '40yo', false, 'Male', '08035808619', NULL, 'HbA1c, Vit B12', '674', timezone('utc', now()), timezone('utc', now())),
  ('675', 'Zainab Musa', 25, '25yo', false, 'Female', '07060849091', NULL, 'Gen, B/G', '675', timezone('utc', now()), timezone('utc', now())),
  ('676', 'Hassan Hassan', NULL, 'AD', false, 'Male', '08165496976', NULL, 'MP, Widal, PCV', '676', timezone('utc', now()), timezone('utc', now())),
  ('677', 'Awod Gibra', NULL, 'AD', false, 'Male', '09028703170', NULL, 'B/G', '677', timezone('utc', now()), timezone('utc', now())),
  ('678', 'Amina Buke Kolo', NULL, 'AD', false, 'Female', NULL, NULL, 'Gen, BG, HBsAg, RVS, B/G', '678', timezone('utc', now()), timezone('utc', now())),
  ('679', 'Bachehu Lawan Bukar', NULL, 'AD', false, 'Male', NULL, NULL, '—', '679', timezone('utc', now()), timezone('utc', now())),
  ('680', 'Mohammed Ali', 31, '31-yrs', false, 'Male', '08025255231', NULL, 'Urinalysis, HBsAg, Viral Load', '680', timezone('utc', now()), timezone('utc', now())),
  ('681', 'Hauwa Abubakar Haruna', 29, '29yrs', false, 'Female', NULL, NULL, 'Urine m/c/s, Urinalysis', '681', timezone('utc', now()), timezone('utc', now())),
  ('682', 'Bashir Tijani Bukar', 30, '30yrs', false, 'Male', NULL, NULL, 'E/U/C', '682', timezone('utc', now()), timezone('utc', now())),
  ('683', 'Ibrahim Alhaji Ibrahim', 21, '21yrs', false, 'Male', '09037076537', NULL, 'Genotype', '683', timezone('utc', now()), timezone('utc', now())),
  ('684', 'Aukal Idris', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '684', timezone('utc', now()), timezone('utc', now())),
  ('685', 'Alhaji Modu', NULL, 'AD', false, 'Male', '08022929836', NULL, 'MP, Widal, H.pylori', '685', timezone('utc', now()), timezone('utc', now())),
  ('686', 'Isiyaku Musa', NULL, 'AD', false, 'Male', '07004354166', NULL, 'Uric acid, calcium', '686', timezone('utc', now()), timezone('utc', now())),
  ('687', 'Hajiya Iya', NULL, 'AD', false, 'Male', NULL, NULL, 'RVS', '687', timezone('utc', now()), timezone('utc', now())),
  ('688', 'Ishaka Sanu', NULL, 'AD', false, 'Female', '08133583901', NULL, 'B/G, Genotype', '688', timezone('utc', now()), timezone('utc', now())),
  ('689', 'Nana Manay Philenon', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '689', timezone('utc', now()), timezone('utc', now())),
  ('690', 'Fatma Muhammad', 34, '34yrs', false, 'Female', '08121829555', NULL, 'PCV, Urinalysis', '690', timezone('utc', now()), timezone('utc', now())),
  ('691', 'Patience Paul', 54, '54yrs', false, 'Female', NULL, NULL, 'MP, Widal, HBsAg, Ca', '691', timezone('utc', now()), timezone('utc', now())),
  ('692', 'Musa Abas', NULL, 'AD', false, 'Male', NULL, NULL, '—', '692', timezone('utc', now()), timezone('utc', now())),
  ('693', 'Ladi Stephen', NULL, 'AD', false, 'Female', NULL, NULL, 'FBS', '693', timezone('utc', now()), timezone('utc', now())),
  ('694', 'Abubakar Badri', 32, '32yo', false, 'Male', '08164580580', NULL, 'Lipid profile, Urinalysis, Ca', '694', timezone('utc', now()), timezone('utc', now())),
  ('695', 'Abdul-Rauf Ibrahim', NULL, '354o', true, 'Male', '08135309180', NULL, 'EUC, UA, MP', '695', timezone('utc', now()), timezone('utc', now())),
  ('696', 'Zara Usman', NULL, '239yo', true, 'Female', '07060069229', NULL, 'Urine m/c/s, Urinalysis, HBsAg, m/c/s, RVS', '696', timezone('utc', now()), timezone('utc', now())),
  ('697', 'Shafina Modu Kura', NULL, 'AD', false, 'Male', NULL, NULL, 'Hb Genotype', '697', timezone('utc', now()), timezone('utc', now())),
  ('698', 'Khalid G. Galeri', 27, '27yo', false, 'Male', '09161925295', NULL, 'Genotype, blood group', '698', timezone('utc', now()), timezone('utc', now())),
  ('699', 'Mohammed Haruna Kasalo', NULL, 'AD', false, 'Male', '07032486423', NULL, 'B/G, Hb genotype', '699', timezone('utc', now()), timezone('utc', now())),
  ('700', 'Ramatu Abubakar Ibrahim', NULL, 'AD', false, 'Female', NULL, NULL, 'H.pylori', '700', timezone('utc', now()), timezone('utc', now())),
  ('701', 'Moh''d Ali', 43, '43yo', false, 'Male', NULL, NULL, '—', '701', timezone('utc', now()), timezone('utc', now())),
  ('702', 'Mohammed Ahmed', 59, '59yrs', false, 'Male', NULL, NULL, 'Urinalysis, PSA, Testosterone, Lipid profile, T3, T4, TSH, FBC', '702', timezone('utc', now()), timezone('utc', now())),
  ('703', 'Ishaku Dauda', 52, '52yrs', false, 'Male', '09134642919', NULL, 'RVS', '703', timezone('utc', now()), timezone('utc', now())),
  ('704', 'Abubakar Sale', 23, '23yrs', false, 'Male', '08067463045', NULL, 'PCV', '704', timezone('utc', now()), timezone('utc', now())),
  ('705', 'Tijani Wakili', 55, '55yrs', false, 'Male', '08032283514', NULL, 'MP, Widal', '705', timezone('utc', now()), timezone('utc', now())),
  ('706', 'Madu Gadzama', 35, '35yrs', false, 'Male', '08062602168', NULL, 'MP, Widal, PCV', '706', timezone('utc', now()), timezone('utc', now())),
  ('707', 'Shehu Ibrahim', 30, '30yrs', false, 'Male', '09064002130', NULL, 'H.pylori, RVS, Ab', '707', timezone('utc', now()), timezone('utc', now())),
  ('708', 'Abdullahi Mustapha', 10, '10yo', false, 'Male', '08065191581', NULL, 'PCV', '708', timezone('utc', now()), timezone('utc', now())),
  ('709', 'Fatima Abdullahi', 62, '62yo', false, 'Female', NULL, NULL, '—', '709', timezone('utc', now()), timezone('utc', now())),
  ('710', 'Zainab A Kabir', 41, '41yo', false, 'Female', NULL, NULL, 'PCV', '710', timezone('utc', now()), timezone('utc', now())),
  ('711', 'Moh''d Musa', NULL, NULL, false, 'Unknown', '08066192798', NULL, 'UA, FBS', '711', timezone('utc', now()), timezone('utc', now())),
  ('712', 'Hauwa Abdulsami', 44, '44yo', false, 'Female', NULL, NULL, 'PCV', '712', timezone('utc', now()), timezone('utc', now())),
  ('713', 'Zubairu Hassan', 40, '40yo', false, 'Male', '08069303533', NULL, 'UA, RBS', '713', timezone('utc', now()), timezone('utc', now())),
  ('714', 'Maryam Ibrahim', 25, '25yo', false, 'Female', '08064516952', NULL, 'Ca, Urine', '714', timezone('utc', now()), timezone('utc', now())),
  ('715', 'Kingeyrus Bitrus', 23, '23yo', false, 'Male', '08166814284', NULL, 'HBsAg, Genotype', '715', timezone('utc', now()), timezone('utc', now())),
  ('716', 'Fatime Babagana Shettima', NULL, NULL, false, 'Unknown', '08068075044', NULL, '—', '716', timezone('utc', now()), timezone('utc', now())),
  ('717', 'Aliyu Haidar Yakubi', NULL, NULL, false, 'Unknown', NULL, NULL, '—', '717', timezone('utc', now()), timezone('utc', now())),
  ('718', 'Maimuna Abubakar', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '718', timezone('utc', now()), timezone('utc', now())),
  ('719', 'Muktar Isah', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS', '719', timezone('utc', now()), timezone('utc', now())),
  ('720', 'Ibrahim Muhammad', NULL, 'AD', false, 'Male', '07036050588', NULL, 'MP, Widal', '720', timezone('utc', now()), timezone('utc', now())),
  ('721', 'Timoty Isaas', NULL, 'AD', false, 'Male', '08083149868', NULL, 'H.pylori', '721', timezone('utc', now()), timezone('utc', now())),
  ('722', 'Hadiza Bukar', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '722', timezone('utc', now()), timezone('utc', now())),
  ('723', 'Muhammad Musa Sufema', NULL, 'AD', false, 'Male', '07038450556', NULL, 'Hb, Genotype', '723', timezone('utc', now()), timezone('utc', now())),
  ('724', 'Yakubu Ahmadu', NULL, 'AD', false, 'Male', '08038199969', NULL, 'HbA1c', '724', timezone('utc', now()), timezone('utc', now())),
  ('725', 'Napoleon Efretibor', 30, '30yo', false, 'Male', NULL, NULL, 'EUC', '725', timezone('utc', now()), timezone('utc', now())),
  ('726', 'Hauwa Zamu', 28, '28yo', false, 'Female', '07014145858', NULL, 'PCV', '726', timezone('utc', now()), timezone('utc', now())),
  ('727', 'Fatime Ibrahim', NULL, 'AD', false, 'Female', '09025366387', NULL, 'Genotype, Blood group', '727', timezone('utc', now()), timezone('utc', now())),
  ('728', 'Abubakar Sadiq Moh''d', NULL, 'AD', false, 'Male', '07030828984', NULL, 'Genotype, Blood group', '728', timezone('utc', now()), timezone('utc', now())),
  ('729', 'Lawen Adam', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, H.pylori, LFT', '729', timezone('utc', now()), timezone('utc', now())),
  ('730', 'Ali Tijani Ali', NULL, 'AD', false, 'Male', NULL, NULL, 'H.pylori', '730', timezone('utc', now()), timezone('utc', now())),
  ('731', 'Mohammed Yusuf', NULL, 'AD', false, 'Male', NULL, NULL, 'Widal, MP', '731', timezone('utc', now()), timezone('utc', now())),
  ('732', 'Falmata Modu', 52, '52-y-s', false, 'Female', NULL, NULL, 'Albumin, Calcium', '732', timezone('utc', now()), timezone('utc', now())),
  ('733', 'Alhaji Goni Abba', 55, '55yrs', false, 'Male', '09035919881', NULL, 'Urinalysis, Albumin, Creatinine', '733', timezone('utc', now()), timezone('utc', now())),
  ('734', 'Thank God Nuhu', 25, '25yrs', false, 'Male', '08089469888', NULL, 'MP, Widal, PCV, RVS, HBsAg, H.pylori', '734', timezone('utc', now()), timezone('utc', now())),
  ('735', 'Shehu Ibrahim', 29, '29yrs', false, 'Male', '090793336526', NULL, 'EUC', '735', timezone('utc', now()), timezone('utc', now())),
  ('736', 'Ibrahim Abba', NULL, '212-yrs', true, 'Male', '08022352324', NULL, 'Urinalysis', '736', timezone('utc', now()), timezone('utc', now())),
  ('737', 'Abbas Musa', 54, '54yo', false, 'Male', '08121829555', NULL, 'HBsAg', '737', timezone('utc', now()), timezone('utc', now())),
  ('738', 'Usman Musa', 34, '34yo', false, 'Male', NULL, NULL, 'HBsAg', '738', timezone('utc', now()), timezone('utc', now())),
  ('739', 'Salief Musa Said_musa', NULL, '8months', true, 'Male', NULL, NULL, 'HBsAg', '739', timezone('utc', now()), timezone('utc', now())),
  ('740', 'Usman Jamilu', 16, '16yrs', false, 'Male', '09032892227', NULL, 'Urine m/c/s', '740', timezone('utc', now()), timezone('utc', now())),
  ('741', 'Abbe Moh''d', NULL, 'AD', false, 'Male', '07041319080', NULL, 'PCV', '741', timezone('utc', now()), timezone('utc', now())),
  ('742', 'Mebruka Lawan', NULL, 'AD', false, 'Female', '08037362844', NULL, 'RBS', '742', timezone('utc', now()), timezone('utc', now())),
  ('743', 'Abubakar Gebe', NULL, 'AD', false, 'Male', '07013605000', NULL, 'PCV', '743', timezone('utc', now()), timezone('utc', now())),
  ('744', 'Ajiya Abubakar', NULL, 'AD', false, 'Male', NULL, NULL, 'B/G', '744', timezone('utc', now()), timezone('utc', now())),
  ('745', 'Hassan Salisu', NULL, 'AD', false, 'Male', '09080888724', NULL, 'RVS, HBsAg', '745', timezone('utc', now()), timezone('utc', now())),
  ('746', 'Fatsuma Wakil', 26, '26yrs', false, 'Female', NULL, NULL, 'Gen, HbsAg, RVS, PT', '746', timezone('utc', now()), timezone('utc', now())),
  ('747', 'Halima Moh''d Ali', 21, '21yo', false, 'Female', '08133351528', NULL, 'Vitamin D', '747', timezone('utc', now()), timezone('utc', now())),
  ('748', 'Zainab Tijjani', 32, '32yo', false, 'Female', '08032196397', NULL, 'EUC, PCV, UA', '748', timezone('utc', now()), timezone('utc', now())),
  ('749', 'Muhammed Umar Mustapha', 20, '20yrs', false, 'Male', NULL, NULL, 'H.pylori', '749', timezone('utc', now()), timezone('utc', now())),
  ('750', 'Fatima Bablar Bukar', 28, '28yrs', false, 'Female', '08132330440', NULL, 'HB Genotype', '750', timezone('utc', now()), timezone('utc', now())),
  ('751', 'Tumba John', 60, '60yrs', false, 'Male', NULL, NULL, 'Uric acid, PCV', '751', timezone('utc', now()), timezone('utc', now())),
  ('752', 'Umar Musa', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '752', timezone('utc', now()), timezone('utc', now())),
  ('753', 'Ibrahim Idi', 35, '35yo', false, 'Male', NULL, NULL, 'Uric acid, PT', '753', timezone('utc', now()), timezone('utc', now())),
  ('754', 'Usman Abubakar Lawan', NULL, 'AD', false, 'Male', '07067798557', NULL, 'Uric acid, EUC', '754', timezone('utc', now()), timezone('utc', now())),
  ('755', 'Kwa''ata Marksah', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '755', timezone('utc', now()), timezone('utc', now())),
  ('756', 'Fatima Salisu Umar', 39, '39yrs', false, 'Female', '080641826047', NULL, 'HBsAg, RVS, MP', '756', timezone('utc', now()), timezone('utc', now())),
  ('757', 'Amina Modu Kura', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '757', timezone('utc', now()), timezone('utc', now())),
  ('758', 'Halima Muhamad', 18, '18yo', false, 'Female', '09061358113', NULL, 'MP, Widal, H.pylori, PCV', '758', timezone('utc', now()), timezone('utc', now())),
  ('759', 'Aliyu Ishak', 28, '28yrs', false, 'Male', NULL, NULL, 'VA, Calcium', '759', timezone('utc', now()), timezone('utc', now())),
  ('760', 'Ima Mohammed', 37, '37yrs', false, 'Male', '09035522255', NULL, 'E/U/C, Urine M/C/S, Urinalysis', '760', timezone('utc', now()), timezone('utc', now())),
  ('761', 'Mori Sauda', NULL, 'AD', false, 'Female', NULL, NULL, 'RBS', '761', timezone('utc', now()), timezone('utc', now())),
  ('762', 'Hussaina Ali', 30, '30yrs', false, 'Female', '08060066543', NULL, 'MP/Widal, Uric acid, H.pylori', '762', timezone('utc', now()), timezone('utc', now())),
  ('763', 'Abba Mohammed', 62, '62-y-s', false, 'Male', '08064990740', NULL, 'PT, Genotype', '763', timezone('utc', now()), timezone('utc', now())),
  ('764', 'Zara Mohammed', 59, '59-yrs', false, 'Female', NULL, NULL, 'MP', '764', timezone('utc', now()), timezone('utc', now())),
  ('765', 'Kaltum Mala Galti', NULL, '5months', true, 'Female', '07018984085', NULL, 'EUC, PCV', '765', timezone('utc', now()), timezone('utc', now())),
  ('766', 'Zainab Mohammed', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '766', timezone('utc', now()), timezone('utc', now())),
  ('767', 'Ihu Yuguda', NULL, 'AD', false, 'Male', NULL, NULL, 'Gen, B/G', '767', timezone('utc', now()), timezone('utc', now())),
  ('768', 'Jason Jonathan', 27, '27yo', false, 'Male', '07033532065', NULL, 'MP', '768', timezone('utc', now()), timezone('utc', now())),
  ('769', 'Shalom Adam', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '769', timezone('utc', now()), timezone('utc', now())),
  ('770', 'Aishatu Ali Butu', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '770', timezone('utc', now()), timezone('utc', now())),
  ('771', 'Aisha Abdulkarim', 30, '30yrs', false, 'Female', NULL, NULL, 'PCV', '771', timezone('utc', now()), timezone('utc', now())),
  ('772', 'Simon Ndirimbita', 56, '56yrs', false, 'Male', NULL, NULL, 'PCV, MP, Widal', '772', timezone('utc', now()), timezone('utc', now())),
  ('773', 'Simeon Sibu tello Jajra', 58, '58yo', false, 'Unknown', '07030352060', NULL, 'Uric acid, FBS, EUC, cholesterol, RBS', '773', timezone('utc', now()), timezone('utc', now())),
  ('774', 'Abdullahi Suleiman', 34, '34yo', false, 'Male', NULL, NULL, 'B/G, Hb genotype', '774', timezone('utc', now()), timezone('utc', now())),
  ('775', 'Paulca Usman', 42, '42yo', false, 'Female', '08035808619', NULL, 'RBS, HBsAg', '775', timezone('utc', now()), timezone('utc', now())),
  ('776', 'Hauwa Musa', 25, '25yo', false, 'Female', '09063525491', NULL, 'Calcium', '776', timezone('utc', now()), timezone('utc', now())),
  ('777', 'Muhammad Wakil', 37, '37yo', false, 'Male', '08066193989', NULL, 'UA, urinalysis, urine mcs, H.pylori, FBS', '777', timezone('utc', now()), timezone('utc', now())),
  ('778', 'Masina Isah', 23, '23yo', false, 'Male', '08026405818', NULL, 'RVS', '778', timezone('utc', now()), timezone('utc', now())),
  ('779', 'Mohammed Isah', 46, '46yo', false, 'Male', '08060067397', NULL, 'PCV, RVS', '779', timezone('utc', now()), timezone('utc', now())),
  ('780', 'Hauwa Hussaini', 47, '47yo', false, 'Female', '08060459541', NULL, 'EUC, Ca2+, B/G, HbA1c, RBS, HBsAg, HCV', '780', timezone('utc', now()), timezone('utc', now())),
  ('781', 'Agnes Paul', 32, '32yo', false, 'Female', '07039337676', NULL, 'PCV', '781', timezone('utc', now()), timezone('utc', now())),
  ('782', 'Hassan Hamza Kolo', 23, '23yo', false, 'Female', NULL, NULL, 'Ca2+, RVS, HBsAg, HCV', '782', timezone('utc', now()), timezone('utc', now())),
  ('783', 'Zara Ibrahim', 30, '30yo', false, 'Female', '09066149735', NULL, 'Uric acid', '783', timezone('utc', now()), timezone('utc', now())),
  ('784', 'Isah Mohammad', 25, '25yrs', false, 'Male', NULL, NULL, 'EUC, H.pylori', '784', timezone('utc', now()), timezone('utc', now())),
  ('785', 'Joseph Adamu', 31, '31yrs', false, 'Male', '08068617305', NULL, 'MP, Widal, FBC', '785', timezone('utc', now()), timezone('utc', now())),
  ('786', 'Abubakar Usman', 23, '23-y-s', false, 'Male', NULL, NULL, 'H.pylori', '786', timezone('utc', now()), timezone('utc', now())),
  ('787', 'Abdullahi Hamman', 23, '23-y-s', false, 'Male', '09038369600', NULL, 'H.pylori, MP, Widal', '787', timezone('utc', now()), timezone('utc', now())),
  ('788', 'Abdulrasak Baffa Usman', 25, '25yo', false, 'Male', '08020916827', NULL, 'MP, Widal', '788', timezone('utc', now()), timezone('utc', now())),
  ('789', 'Richard Gowon', 32, '32yrs', false, 'Male', NULL, NULL, 'MP, Widal, H.pylori', '789', timezone('utc', now()), timezone('utc', now())),
  ('790', 'Obadid Saka', 32, '32yrs', false, 'Male', '07032920444', NULL, 'Urinalysis, Urine m/c/s', '790', timezone('utc', now()), timezone('utc', now())),
  ('791', 'Habiba Mari', 65, '65yrs', false, 'Female', NULL, NULL, 'E/U/C', '791', timezone('utc', now()), timezone('utc', now())),
  ('792', 'Rabbi Nathan', 29, '29-y-s', false, 'Female', NULL, NULL, 'PT', '792', timezone('utc', now()), timezone('utc', now())),
  ('793', 'Aishatu Ali Sale', 39, '39yo', false, 'Female', '08063544102', NULL, 'MP, Widal', '793', timezone('utc', now()), timezone('utc', now())),
  ('794', 'Aisha Ibrahim Hassan', 14, '14yo', false, 'Female', '08063439327', NULL, 'Ca2+', '794', timezone('utc', now()), timezone('utc', now())),
  ('795', 'Hussaina Ali', 80, '80-y-s', false, 'Female', NULL, NULL, 'RVS', '795', timezone('utc', now()), timezone('utc', now())),
  ('796', 'Hauwa Sale Idus', 20, '20-y-s', false, 'Female', NULL, NULL, 'PCV, H.pylori, Widal, Pregnancy', '796', timezone('utc', now()), timezone('utc', now())),
  ('797', 'Hammed Maruf', 53, '53yrs', false, 'Male', '08056269906', NULL, 'H.pylori, RBS', '797', timezone('utc', now()), timezone('utc', now())),
  ('798', 'Mohammed Maman Umar', 35, '35yo', false, 'Male', '07032389553', NULL, 'EUC, UA, Ca, UACR, Urine', '798', timezone('utc', now()), timezone('utc', now())),
  ('799', 'Ime Isa', 28, '28yo', false, 'Female', NULL, NULL, 'Urinalysis, H.pylori, FBS', '799', timezone('utc', now()), timezone('utc', now())),
  ('800', 'Ibrahim Bello', 30, '30yo', false, 'Male', '09031573384', NULL, 'Urinalysis &amp; MCS, FBS', '800', timezone('utc', now()), timezone('utc', now())),
  ('801', 'Sadiq Kolo', 30, '30-y-s', false, 'Male', NULL, NULL, 'FBS, HBsAg, RVS, VDRL, EUC, MP', '801', timezone('utc', now()), timezone('utc', now())),
  ('802', 'Maimuna Musa', 23, '23-yrs', false, 'Female', '07058389438', NULL, 'MP, Widal, PCV, H.pylori, PT', '802', timezone('utc', now()), timezone('utc', now())),
  ('803', 'Abdullahi Halilu', 29, '29-y-s', false, 'Male', NULL, NULL, 'Uric acid, Calcium', '803', timezone('utc', now()), timezone('utc', now())),
  ('804', 'Dauda Iliya', 44, '44-y-s', false, 'Male', '09167618155', NULL, 'Widal', '804', timezone('utc', now()), timezone('utc', now())),
  ('805', 'Abba Adam', 22, '22yo', false, 'Male', NULL, NULL, 'Urine MCS, H.pylori, MP, Widal', '805', timezone('utc', now()), timezone('utc', now())),
  ('806', 'Mohamed Ordda', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal', '806', timezone('utc', now()), timezone('utc', now())),
  ('807', 'Yahaya Bulama', 40, '40-yrs', false, 'Male', NULL, NULL, 'H.pylori, Widal', '807', timezone('utc', now()), timezone('utc', now())),
  ('808', 'Aukalu Usman Al.hassan', 43, '43yrs', false, 'Male', NULL, NULL, 'MP, Widal, PCV, Uric acid, E/U/C', '808', timezone('utc', now()), timezone('utc', now())),
  ('809', 'Hussaini Aliyu', NULL, 'AD', false, 'Male', '07035990457', NULL, 'Urine m/c/s, Urinalysis', '809', timezone('utc', now()), timezone('utc', now())),
  ('810', 'Maryam Ibrahim', NULL, 'AD', false, 'Female', '08028585530', NULL, 'Urine m/c/s', '810', timezone('utc', now()), timezone('utc', now())),
  ('811', 'Mustapha Adamu', 41, '41-y-s', false, 'Male', NULL, NULL, 'E/U/C', '811', timezone('utc', now()), timezone('utc', now())),
  ('812', 'Ibrahim Sale', 45, '45yo', false, 'Male', '08164064175', NULL, 'MP, Widal, H.pylori', '812', timezone('utc', now()), timezone('utc', now())),
  ('813', 'Caroline Melson', 19, '19yo', false, 'Female', NULL, NULL, 'PT', '813', timezone('utc', now()), timezone('utc', now())),
  ('814', 'Al-amin Abubakar', NULL, 'AD', false, 'Male', NULL, NULL, 'VRBS', '814', timezone('utc', now()), timezone('utc', now())),
  ('815', 'Aisha Alhassan', NULL, 'AD', false, 'Female', '08080932153', NULL, 'PT', '815', timezone('utc', now()), timezone('utc', now())),
  ('816', 'Saleh Iliya', 20, '20yo', false, 'Male', NULL, NULL, 'H.pylori', '816', timezone('utc', now()), timezone('utc', now())),
  ('817', 'Moses ste teriter', NULL, '37y-o', true, 'Male', NULL, NULL, 'H.pylori', '817', timezone('utc', now()), timezone('utc', now())),
  ('818', 'Salisu Abdullahi musa', 25, '25yo', false, 'Male', NULL, NULL, 'Genotype', '818', timezone('utc', now()), timezone('utc', now())),
  ('819', 'Aisha Mohammed Tauro', 24, '24yo', false, 'Female', NULL, NULL, 'Genotype', '819', timezone('utc', now()), timezone('utc', now())),
  ('820', 'Hauwa Garba', 52, '52-y-s', false, 'Female', NULL, NULL, 'Urea, uric acid, MP, H.pylori, Calcium', '820', timezone('utc', now()), timezone('utc', now())),
  ('821', 'Alkali Mohammed', 35, '35-y-s', false, 'Male', '09032222218', NULL, 'Semen analysis, testosterone, Blood group', '821', timezone('utc', now()), timezone('utc', now())),
  ('822', 'Umar Garba', 50, '50yo', false, 'Male', NULL, NULL, 'Uric acid, Calcium, PCV', '822', timezone('utc', now()), timezone('utc', now())),
  ('823', 'Babagana Abacho', 32, '32-y-s', false, 'Male', '09071641537', NULL, 'Blood group', '823', timezone('utc', now()), timezone('utc', now())),
  ('824', 'Salisu Lawan', 25, '25yo', false, 'Male', NULL, NULL, 'Widal, FBC', '824', timezone('utc', now()), timezone('utc', now())),
  ('825', 'Pindar Sauda', 35, '35yo', false, 'Female', NULL, NULL, 'MP, Widal, Urinalysis, urine m/c/s', '825', timezone('utc', now()), timezone('utc', now())),
  ('826', 'Mohammed Habu Balbaya', 31, '31-y-s', false, 'Male', NULL, NULL, 'genotype, MP, Widal, PCV, B/G, H.pylori', '826', timezone('utc', now()), timezone('utc', now())),
  ('827', 'Abubakar Adamu Saki', 31, '31-yrs', false, 'Male', NULL, NULL, 'MP, Widal, HBsAg, Genotype, B/G', '827', timezone('utc', now()), timezone('utc', now())),
  ('828', 'Patience Yakubu', 28, '28yrs', false, 'Female', '07079537882', NULL, 'MP, Widal', '828', timezone('utc', now()), timezone('utc', now())),
  ('829', 'Falmata Abu Abachi', 40, '40yo', false, 'Female', NULL, NULL, 'MP, Blood group, Widal', '829', timezone('utc', now()), timezone('utc', now())),
  ('830', 'Muhammad Grema', 23, '23yo', false, 'Male', NULL, NULL, 'MP, Blood group, RVS', '830', timezone('utc', now()), timezone('utc', now())),
  ('831', 'Fatin Abdullahi', 21, '21yo', false, 'Female', NULL, NULL, 'MP, Widal, H.pylori, PT', '831', timezone('utc', now()), timezone('utc', now())),
  ('832', 'Mohamed Isa', NULL, 'AD', false, 'Male', NULL, NULL, 'UA', '832', timezone('utc', now()), timezone('utc', now())),
  ('833', 'Ibrahim Bello', 30, '30-y-s', false, 'Male', NULL, NULL, 'FBS', '833', timezone('utc', now()), timezone('utc', now())),
  ('834', 'Ibrahim Bukar', 26, '26yrs', false, 'Male', '09060828758', NULL, 'RVS, HBsAg', '834', timezone('utc', now()), timezone('utc', now())),
  ('835', 'Aliamin Mohammed', 24, '24-y-s', false, 'Male', NULL, NULL, 'PCV, Widal', '835', timezone('utc', now()), timezone('utc', now())),
  ('836', 'Deborah Yakubu', 26, '26-y-s', false, 'Female', NULL, NULL, 'Urinalysis, Urine m/c/s', '836', timezone('utc', now()), timezone('utc', now())),
  ('837', 'Aisha Usman', 43, '43yo', false, 'Female', NULL, NULL, 'UA, Calcium', '837', timezone('utc', now()), timezone('utc', now())),
  ('838', 'Abdullah Ismael', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, Widal, MP', '838', timezone('utc', now()), timezone('utc', now())),
  ('839', 'Fatima Muhammed', NULL, 'AD', false, 'Female', '07030654836', NULL, 'H.pylori', '839', timezone('utc', now()), timezone('utc', now())),
  ('840', 'Lawan Alhaji Bulama', NULL, 'AD', false, 'Male', NULL, NULL, 'PT', '840', timezone('utc', now()), timezone('utc', now())),
  ('841', 'Aisha Usman', NULL, 'OP', true, 'Female', NULL, NULL, 'Calcium', '841', timezone('utc', now()), timezone('utc', now())),
  ('842', 'Abba Hassan', 23, '23yo', false, 'Male', NULL, NULL, 'VDRL', '842', timezone('utc', now()), timezone('utc', now())),
  ('843', 'Sardauna Nayagawa', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '843', timezone('utc', now()), timezone('utc', now())),
  ('844', 'Zara Ibrahim', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '844', timezone('utc', now()), timezone('utc', now())),
  ('845', 'Joseph Isa', NULL, 'AD', false, 'Male', '08029928188', NULL, 'MP, Widal', '845', timezone('utc', now()), timezone('utc', now())),
  ('846', 'Naomi mathews', NULL, 'AD', false, 'Female', NULL, NULL, 'Blood group, Genotype', '846', timezone('utc', now()), timezone('utc', now())),
  ('847', 'Nirus Nathan', 32, '32yrs', false, 'Male', NULL, NULL, 'RBS', '847', timezone('utc', now()), timezone('utc', now())),
  ('848', 'Kashim Aliyu', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, PCV', '848', timezone('utc', now()), timezone('utc', now())),
  ('849', 'Hyeletima Chirop Chiya', NULL, 'AD', false, 'Female', NULL, NULL, '—', '849', timezone('utc', now()), timezone('utc', now())),
  ('850', 'Hadiqa Sale', 21, '21yrs', false, 'Female', NULL, NULL, 'PT', '850', timezone('utc', now()), timezone('utc', now())),
  ('851', 'Buba Labasani', NULL, 'AP', true, 'Male', NULL, NULL, 'MP, Widal', '851', timezone('utc', now()), timezone('utc', now())),
  ('852', 'Mai Mani Muna', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, H.pylori', '852', timezone('utc', now()), timezone('utc', now())),
  ('853', 'Fatima Muhammed', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '853', timezone('utc', now()), timezone('utc', now())),
  ('854', 'Aisha Modu Kura', NULL, 'AD', false, 'Female', NULL, NULL, 'T3, T4, TSH, Pr, Lh, PCV', '854', timezone('utc', now()), timezone('utc', now())),
  ('855', 'Hassan Salisu', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS', '855', timezone('utc', now()), timezone('utc', now())),
  ('856', 'Charity Hamza', 23, '23yo', false, 'Female', '08083689006', NULL, 'RBS', '856', timezone('utc', now()), timezone('utc', now())),
  ('857', 'Alkali Modu Hauwa Alga Modu', 30, '30yo', false, 'Female', NULL, NULL, 'RVS, MP, Widal, PCV', '857', timezone('utc', now()), timezone('utc', now())),
  ('858', 'Regrice Kuka', 28, '28yo', false, 'Female', NULL, NULL, 'PT', '858', timezone('utc', now()), timezone('utc', now())),
  ('859', 'Ilelhi Idris', 21, '21yo', false, 'Male', NULL, NULL, 'Widal', '859', timezone('utc', now()), timezone('utc', now())),
  ('860', 'Ruth Egra', 27, '27yo', false, 'Female', NULL, NULL, 'EUC, H.pylori', '860', timezone('utc', now()), timezone('utc', now())),
  ('861', 'Ramatu Inusa', 50, '50yo', false, 'Female', NULL, NULL, 'PCV, Ca, UA', '861', timezone('utc', now()), timezone('utc', now())),
  ('862', 'Babangida Yahaya', 30, '30-y-s', false, 'Male', NULL, NULL, 'Genotype', '862', timezone('utc', now()), timezone('utc', now())),
  ('863', 'Aisha Yahaya', 20, '20-y-s', false, 'Female', '07067099707', NULL, 'Genotype', '863', timezone('utc', now()), timezone('utc', now())),
  ('864', 'Maryam Usman Abdullahi', 76, '76yo', false, 'Female', NULL, NULL, 'PCV', '864', timezone('utc', now()), timezone('utc', now())),
  ('865', 'Hussaini Adamu', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, PCV', '865', timezone('utc', now()), timezone('utc', now())),
  ('866', 'Friday John', 34, '34-y-s', false, 'Male', NULL, NULL, 'Uric acid', '866', timezone('utc', now()), timezone('utc', now())),
  ('867', 'Hafsat Shitu', NULL, 'AB', true, 'Female', NULL, NULL, 'RBS', '867', timezone('utc', now()), timezone('utc', now())),
  ('868', 'Mallia Sunds', 50, '50yo', false, 'Female', '07014171035', NULL, 'MP, UA', '868', timezone('utc', now()), timezone('utc', now())),
  ('869', 'Fatima Kabir', 26, '26yo', false, 'Female', '07030701344', NULL, 'MP, Widal, PCV', '869', timezone('utc', now()), timezone('utc', now())),
  ('870', 'Umar Sheriff', NULL, 'AD', false, 'Male', '07064547789', NULL, 'Widal', '870', timezone('utc', now()), timezone('utc', now())),
  ('871', 'Salomi Pogu Chiroma', 24, '24-y-s', false, 'Female', NULL, NULL, 'EUC', '871', timezone('utc', now()), timezone('utc', now())),
  ('872', 'Yusuf Hamza', 40, '40yo', false, 'Male', NULL, NULL, 'UA', '872', timezone('utc', now()), timezone('utc', now())),
  ('873', 'Hafsat Muhammed Wajari', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '873', timezone('utc', now()), timezone('utc', now())),
  ('874', 'Mustapha Baba Machina', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV', '874', timezone('utc', now()), timezone('utc', now())),
  ('875', 'Mohammed Iliyas', 73, '73-y-s', false, 'Male', NULL, NULL, 'E/U/C, PCV', '875', timezone('utc', now()), timezone('utc', now())),
  ('876', 'Naomi Mathew', 32, '32-y-s', false, 'Female', NULL, NULL, 'Calcium, UA, RVS, H.pylori', '876', timezone('utc', now()), timezone('utc', now())),
  ('877', 'Zainab Yakubu Zannali', 33, '33yo', false, 'Female', '08039402963', NULL, 'RBS', '877', timezone('utc', now()), timezone('utc', now())),
  ('878', 'Satuma Hikama', 58, '58yo', false, 'Male', NULL, NULL, 'Ca, Albumin, Reg, H.pylori, MP, Widal', '878', timezone('utc', now()), timezone('utc', now())),
  ('879', 'Abubakar Adamu', 28, '28-y-s', false, 'Male', '07033573852', NULL, 'UACR, EUC, FBC', '879', timezone('utc', now()), timezone('utc', now())),
  ('880', 'Aisha Adamu', NULL, '287yo', true, 'Female', NULL, NULL, 'Genotype, HBsAg, RVS', '880', timezone('utc', now()), timezone('utc', now())),
  ('881', 'Ibrahim Mustapha', 35, '35-y-s', false, 'Male', NULL, NULL, 'Genotype, HBsAg, RVS', '881', timezone('utc', now()), timezone('utc', now())),
  ('882', 'Ibrahim Bello', NULL, 'AD', false, 'Male', NULL, NULL, 'FBS', '882', timezone('utc', now()), timezone('utc', now())),
  ('883', 'Mali Muna', 38, '38-y-s', false, 'Male', NULL, NULL, 'UA, Calcium, FBS', '883', timezone('utc', now()), timezone('utc', now())),
  ('884', 'Ahmed Mohammed', 28, '28yrs', false, 'Male', NULL, NULL, 'PCV', '884', timezone('utc', now()), timezone('utc', now())),
  ('885', 'Fatime Abdula', 19, '19yo', false, 'Female', NULL, NULL, 'Urine MCS, HVS', '885', timezone('utc', now()), timezone('utc', now())),
  ('886', 'Musa Idrisu', 40, '40yrs', false, 'Male', '08060230218', NULL, 'Widal', '886', timezone('utc', now()), timezone('utc', now())),
  ('887', 'Musa Yahaya', NULL, 'AD', false, 'Male', '09011617483', NULL, 'Urinalysis MCS', '887', timezone('utc', now()), timezone('utc', now())),
  ('888', 'Hauwa Yusuf Hashim', 20, '20yo', false, 'Female', NULL, NULL, 'H.pylori', '888', timezone('utc', now()), timezone('utc', now())),
  ('889', 'Ali Saly Maina', NULL, 'AD', false, 'Male', NULL, NULL, 'FBS', '889', timezone('utc', now()), timezone('utc', now())),
  ('890', 'Abdullahi Bukar', NULL, '374yo', true, 'Male', '08088061834', NULL, 'UA, PCV, EUC, MP, Widal', '890', timezone('utc', now()), timezone('utc', now())),
  ('891', 'Gaji Wakil', NULL, '424-y-s', true, 'Female', NULL, NULL, 'Ca2+, UA, RBS, HBsAg, Urinalysis, EUC', '891', timezone('utc', now()), timezone('utc', now())),
  ('892', 'Abdu Gana Usman', NULL, 'AD', false, 'Male', NULL, NULL, 'Uric acid, Cal.', '892', timezone('utc', now()), timezone('utc', now())),
  ('893', 'Abdu Gana maina Adam', NULL, 'AD', false, 'Female', '07065494073', NULL, 'Uric Acid', '893', timezone('utc', now()), timezone('utc', now())),
  ('894', 'Musa Mohammad', 39, '39yo', false, 'Male', NULL, NULL, 'PCV, MP, Widal', '894', timezone('utc', now()), timezone('utc', now())),
  ('895', 'Kyan Mohammad', 54, '54yo', false, 'Male', NULL, NULL, 'PCV', '895', timezone('utc', now()), timezone('utc', now())),
  ('896', 'Amina Mohammed', 20, '20-y-s', false, 'Female', '07065650003', NULL, 'Hb genotype', '896', timezone('utc', now()), timezone('utc', now())),
  ('897', 'Yasir Mohammed', NULL, 'AD', false, 'Male', NULL, NULL, 'H.pylori', '897', timezone('utc', now()), timezone('utc', now())),
  ('898', 'Sezlu Ibrahim', 19, '19', false, 'Female', NULL, NULL, 'PT', '898', timezone('utc', now()), timezone('utc', now())),
  ('899', 'Hdm Mustapha', NULL, 'AD', false, 'Female', '08030665486', NULL, 'PT', '899', timezone('utc', now()), timezone('utc', now())),
  ('896-B', 'Zainab Munkaila', NULL, '247rs', true, 'Female', NULL, NULL, 'MP, ESR, Genotype, Urine m/c/s, Widal, P/Bs', '896', timezone('utc', now()), timezone('utc', now())),
  ('897-B', 'Hauwa Mustapha', 23, '23yrs', false, 'Female', NULL, NULL, 'PCV', '897', timezone('utc', now()), timezone('utc', now())),
  ('898-B', 'Audu Musa', 58, '58yrs', false, 'Male', '09117404662', NULL, 'PSA', '898', timezone('utc', now()), timezone('utc', now())),
  ('899-B', 'Haruna Umar', 22, '22-y-s', false, 'Male', '09117021700', NULL, 'RVS', '899', timezone('utc', now()), timezone('utc', now())),
  ('900', 'Madu Mustapha', 29, '29yo', false, 'Female', NULL, NULL, 'MP, Widal, Stool Antigen test', '900', timezone('utc', now()), timezone('utc', now())),
  ('901', 'Abdulsalam Jiddah', NULL, 'AD', false, 'Male', NULL, NULL, 'RVS, MP', '901', timezone('utc', now()), timezone('utc', now())),
  ('902', 'Haruna Saleh', 55, '55yrs', false, 'Male', '07033563852', NULL, 'FBS, Urine M/C/S', '902', timezone('utc', now()), timezone('utc', now())),
  ('903', 'Ibrahim Mustapha', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Urine, Amura &amp; MCS', '903', timezone('utc', now()), timezone('utc', now())),
  ('904', 'Joseph John Bwala', NULL, 'AD', false, 'Male', NULL, NULL, 'VDRL, Urinalysis/MCS, H.pylori, UACR', '904', timezone('utc', now()), timezone('utc', now())),
  ('905', 'Fanta Labaran', 40, '40yrs', false, 'Female', '09069952639', NULL, 'T3, T4, TSH, H.pylori, Urine M/C/S', '905', timezone('utc', now()), timezone('utc', now())),
  ('906', 'Ali Babagana Benky', 46, '46yrs', false, 'Male', '08083866266', NULL, 'EUC, FBS, UA, Ca2+, MP, Widal, PCV, Alb', '906', timezone('utc', now()), timezone('utc', now())),
  ('907', 'Mustapha Tijjani', NULL, 'AD', false, 'Female', NULL, NULL, 'UACR test, Semen Analysis', '907', timezone('utc', now()), timezone('utc', now())),
  ('908', 'Fatima Isa', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '908', timezone('utc', now()), timezone('utc', now())),
  ('909', 'Asabe Aliyu', NULL, 'AD', false, 'Female', NULL, NULL, 'Ca2+', '909', timezone('utc', now()), timezone('utc', now())),
  ('910', 'Gladys Musa', NULL, 'AD', false, 'Female', NULL, NULL, 'Uric acid', '910', timezone('utc', now()), timezone('utc', now())),
  ('911', 'Ibrahim Ali Ahmad', 27, '27yo', false, 'Female', NULL, NULL, 'MP, Widal', '911', timezone('utc', now()), timezone('utc', now())),
  ('912', 'Aisha Alhassan', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '912', timezone('utc', now()), timezone('utc', now())),
  ('913', 'Aishatu Auyu', NULL, 'AD', false, 'Female', NULL, NULL, 'HBsAg', '913', timezone('utc', now()), timezone('utc', now())),
  ('914', 'Halima Adamu Sabli', NULL, 'AD', false, 'Female', NULL, NULL, 'HBsAg', '914', timezone('utc', now()), timezone('utc', now())),
  ('915', 'Aishatu Aslamu Sabli', NULL, 'AD', false, 'Female', NULL, NULL, 'HBsAg', '915', timezone('utc', now()), timezone('utc', now())),
  ('916', 'Dr Kaltum', NULL, 'AD', false, 'Female', '08033353409', NULL, 'EUC, UA, PCV', '916', timezone('utc', now()), timezone('utc', now())),
  ('917', 'Mohd Abdda', NULL, 'AD', false, 'Male', '08036163354', NULL, 'UA', '917', timezone('utc', now()), timezone('utc', now())),
  ('918', 'Doy Augustine', NULL, 'AD', false, 'Male', '08057399684', NULL, 'RBS, FBC', '918', timezone('utc', now()), timezone('utc', now())),
  ('919', 'Jeremiah Joseph', NULL, 'AD', false, 'Male', NULL, NULL, 'FBC, RBS, VDRL', '919', timezone('utc', now()), timezone('utc', now())),
  ('920', 'Idris Ibrahim', NULL, 'AD', false, 'Male', NULL, NULL, 'PCV, MP, Widal', '920', timezone('utc', now()), timezone('utc', now())),
  ('921', 'Musa Mohammed', NULL, 'AD', false, 'Male', '08067068809', NULL, 'H.pylori, MP, Widal', '921', timezone('utc', now()), timezone('utc', now())),
  ('922', 'Shehu Buba', NULL, 'AD', false, 'Male', '08132836363', NULL, 'MP, Widal', '922', timezone('utc', now()), timezone('utc', now())),
  ('923', 'Yahaya Markyen', NULL, 'AD', false, 'Female', NULL, NULL, 'H.pylori', '923', timezone('utc', now()), timezone('utc', now())),
  ('924', 'Gambo Ibrahim', 43, '43yrs', false, 'Male', NULL, NULL, 'PCV', '924', timezone('utc', now()), timezone('utc', now())),
  ('925', 'Mustapha Musa', 36, '36yrs', false, 'Male', '08033998674', NULL, 'HbA1c, FBC', '925', timezone('utc', now()), timezone('utc', now())),
  ('926', 'Jeremiah Joseph', 56, '56yrs', false, 'Male', '08037379684', NULL, 'Semen analysis', '926', timezone('utc', now()), timezone('utc', now())),
  ('927', 'Dantami Garba', 44, '44yrs', false, 'Male', '08133959966', NULL, 'Urinalysis &amp; M/C/S', '927', timezone('utc', now()), timezone('utc', now())),
  ('928', 'Yohanna Yakubu', NULL, 'AD', false, 'Male', NULL, NULL, 'MP, Widal, RBS, UA', '928', timezone('utc', now()), timezone('utc', now())),
  ('929', 'Muhamad Muhammed', NULL, 'AD', false, 'Male', '09065112233', NULL, 'RVS, Urinalysis', '929', timezone('utc', now()), timezone('utc', now())),
  ('930', 'Keltu Simon', NULL, 'AD', false, 'Female', NULL, NULL, 'FBS', '930', timezone('utc', now()), timezone('utc', now())),
  ('931', 'Hauwa Musa', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '931', timezone('utc', now()), timezone('utc', now())),
  ('932', 'Mohamed Sani', NULL, 'AD', false, 'Male', '09073872793', NULL, 'PCV, Alb, Genotype', '932', timezone('utc', now()), timezone('utc', now())),
  ('933', 'Bakra Moh''d', NULL, 'AD', false, 'Male', '09011959095', NULL, 'PCV, H.pylori', '933', timezone('utc', now()), timezone('utc', now())),
  ('934', 'Rabiu Hassan', NULL, 'AD', false, 'Male', '09066655565', NULL, 'HBsAg', '934', timezone('utc', now()), timezone('utc', now())),
  ('935', 'Mustapha Moh''d', NULL, '40m', true, 'Male', '07033563852', NULL, 'EUC, PCV, UA, Ca', '935', timezone('utc', now()), timezone('utc', now())),
  ('936', 'Muhamed Yusuf', NULL, 'AD', false, 'Male', NULL, NULL, 'UA, H.pylori', '936', timezone('utc', now()), timezone('utc', now())),
  ('937', 'Hafsat Musa', NULL, 'AD', false, 'Female', '08046528325', NULL, 'RBS', '937', timezone('utc', now()), timezone('utc', now())),
  ('938', 'Rashelli Haliru Buba', 29, '29yrs', false, 'Female', '08026498420', NULL, 'B/G', '938', timezone('utc', now()), timezone('utc', now())),
  ('939', 'Naomi Matthes', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '939', timezone('utc', now()), timezone('utc', now())),
  ('940', 'Nirus Nathan', NULL, 'AD', false, 'Male', '08106956932', NULL, 'RVS, VDRL, HBsAg, HCV, H.pylori', '940', timezone('utc', now()), timezone('utc', now())),
  ('941', 'Kabiru Muhamat', NULL, 'AD', false, 'Male', '07039813375', NULL, 'MP, Widal, H.pylori, RVS', '941', timezone('utc', now()), timezone('utc', now())),
  ('942', 'Lydia Sauda', NULL, 'AD', false, 'Female', NULL, NULL, 'MP, Widal', '942', timezone('utc', now()), timezone('utc', now())),
  ('943', 'Isaac Timothy', NULL, 'AD', false, 'Female', '08063149868', NULL, 'MP, Widal, EUC', '943', timezone('utc', now()), timezone('utc', now())),
  ('944', 'Fatima Moh''d', 21, '21', false, 'Female', '09122293364', NULL, 'PT', '944', timezone('utc', now()), timezone('utc', now())),
  ('945', 'Abubakar Zumo Mshemkaya', 68, '68yo', false, 'Male', '08085253673', NULL, 'PSA', '945', timezone('utc', now()), timezone('utc', now())),
  ('946', 'Aisha Moh''d', NULL, 'AD', false, 'Female', '07015671630', NULL, 'MP, Widal', '946', timezone('utc', now()), timezone('utc', now())),
  ('947', 'Hajja Fawe Ahmed', NULL, 'AD', false, 'Female', '08128737962', NULL, 'PT', '947', timezone('utc', now()), timezone('utc', now())),
  ('948', 'FATIMA TIJJANI', NULL, 'AD', false, 'Female', '09072743253', NULL, 'Urinalysis, Urine MCS', '948', timezone('utc', now()), timezone('utc', now())),
  ('949', 'MUSTAPHA ABDULMUMIN', NULL, 'AD', false, 'Male', '09124655544', NULL, 'MP,WIDAL,PCV', '949', timezone('utc', now()), timezone('utc', now())),
  ('950', 'RAMATU INUWA', NULL, 'AD', false, 'Female', NULL, NULL, 'PCV', '950', timezone('utc', now()), timezone('utc', now())),
  ('951', 'DUNE HADISON KEFAS', NULL, 'AD', false, 'Female', '07069016543', NULL, 'PCV', '951', timezone('utc', now()), timezone('utc', now())),
  ('952', 'AISHA ALHASSAN', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '952', timezone('utc', now()), timezone('utc', now())),
  ('953', 'KHADIJA IBRAHIM', NULL, 'AD', false, 'Female', NULL, NULL, 'PT', '953', timezone('utc', now()), timezone('utc', now())),
  ('954', 'ISHAKU FORI', NULL, 'AD', false, 'Male', NULL, NULL, 'RBS', '954', timezone('utc', now()), timezone('utc', now())),
  ('955', 'YAGANA GREMA', 31, '31yrs', false, 'Female', '08127915907', NULL, 'FBS', '955', timezone('utc', now()), timezone('utc', now())),
  ('956', 'MOHAMMED GONI', 33, '33yrs', false, 'Male', NULL, NULL, 'U/A,CA,FBS', '956', timezone('utc', now()), timezone('utc', now())),
  ('957', 'IBRAHIM ABDULLAHI', NULL, 'AD', false, 'Male', NULL, NULL, 'FBS', '957', timezone('utc', now()), timezone('utc', now())),
  ('958', 'AMINA SALISU ABUBAKAR', NULL, 'AD', false, 'Female', NULL, NULL, 'FBS', '958', timezone('utc', now()), timezone('utc', now())),
  ('959', 'M0HAMMED SANI MOHAMMED', 4, '4yrs', false, 'Male', NULL, NULL, 'MP,WIDAL,', '959', timezone('utc', now()), timezone('utc', now())),
  ('960', 'LAWISA MOHAMMED NABIU', 36, '36yrs', false, 'Female', '08065000931', NULL, 'WIDAL', '960', timezone('utc', now()), timezone('utc', now())),
  ('961', 'SALIM MOHAMMED', 43, '43yrs', false, 'Male', NULL, NULL, 'WIDAL', '961', timezone('utc', now()), timezone('utc', now())),
  ('962', 'MUHAMMED ZIKIRULLAH', 3, '3yrs', false, 'Male', NULL, NULL, 'MP, Widal', '962', timezone('utc', now()), timezone('utc', now()));

-- -----------------------------------------------------------------------------
-- 2. Pre-Import Validation & Conflict Detection
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_staged_count INT;
  v_unapproved_count INT;
  v_unknown_number_count INT;
  v_conflicting_data_count INT;
  v_existing_total INT;
BEGIN
  -- 1. Verify staging table contains exactly 733 records
  SELECT count(*) INTO v_staged_count FROM _staging_manifest;
  IF v_staged_count <> 733 THEN
    RAISE EXCEPTION 'PRE-IMPORT ABORTED: Staging manifest contains % records, expected exactly 733!', v_staged_count;
  END IF;

  -- 2. Check if target table contains unapproved patient records (non-Excel patients)
  SELECT count(*) INTO v_unapproved_count
  FROM public.patients
  WHERE original_excel_number IS NULL;
  
  IF v_unapproved_count > 0 THEN
    RAISE EXCEPTION 'PRE-IMPORT ABORTED: Found % unapproved/non-Excel patient record(s) in public.patients! Clean slate or explicit archival required.', v_unapproved_count;
  END IF;

  -- 3. Check if any existing patient_number is not in the approved 733-row manifest
  SELECT count(*) INTO v_unknown_number_count
  FROM public.patients p
  LEFT JOIN _staging_manifest sm ON p.patient_number = sm.patient_number
  WHERE sm.patient_number IS NULL;

  IF v_unknown_number_count > 0 THEN
    RAISE EXCEPTION 'PRE-IMPORT ABORTED: Found % existing patient(s) whose patient_number does not exist in the 733-row manifest!', v_unknown_number_count;
  END IF;

  -- 4. Check if any existing patient record differs from the intended manifest data
  SELECT count(*) INTO v_conflicting_data_count
  FROM public.patients p
  JOIN _staging_manifest sm ON p.patient_number = sm.patient_number
  WHERE p.full_name                  IS DISTINCT FROM sm.full_name
     OR p.age_years                  IS DISTINCT FROM sm.age_years
     OR p.raw_age_input              IS DISTINCT FROM sm.raw_age_input
     OR p.manual_review_required     IS DISTINCT FROM sm.manual_review_required
     OR p.gender                     IS DISTINCT FROM sm.gender
     OR p.phone                      IS DISTINCT FROM sm.phone
     OR p.emergency_contact          IS DISTINCT FROM sm.emergency_contact
     OR p.historical_tests_requested IS DISTINCT FROM sm.historical_tests_requested
     OR p.original_excel_number      IS DISTINCT FROM sm.original_excel_number;

  IF v_conflicting_data_count > 0 THEN
    RAISE EXCEPTION 'PRE-IMPORT ABORTED: Found % existing patient record(s) with conflicting data compared to the approved manifest!', v_conflicting_data_count;
  END IF;

  SELECT count(*) INTO v_existing_total FROM public.patients;
  IF v_existing_total > 0 THEN
    RAISE NOTICE 'PRE-IMPORT VERIFIED: Target table contains % existing records, all strictly matching manifest. Proceeding with idempotent upsert...', v_existing_total;
  ELSE
    RAISE NOTICE 'PRE-IMPORT VERIFIED: Target table public.patients is completely clean (0 records). Proceeding with fresh import of 733 records...';
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Idempotent Upsert from Staging Table into public.patients
-- -----------------------------------------------------------------------------
INSERT INTO public.patients (
  patient_number,
  full_name,
  age_years,
  raw_age_input,
  manual_review_required,
  gender,
  phone,
  emergency_contact,
  historical_tests_requested,
  original_excel_number,
  created_at,
  updated_at
)
SELECT 
  patient_number,
  full_name,
  age_years,
  raw_age_input,
  manual_review_required,
  gender,
  phone,
  emergency_contact,
  historical_tests_requested,
  original_excel_number,
  coalesce(created_at, timezone('utc', now())),
  coalesce(updated_at, timezone('utc', now()))
FROM _staging_manifest
ON CONFLICT (patient_number) DO UPDATE SET
  full_name                  = EXCLUDED.full_name,
  age_years                  = EXCLUDED.age_years,
  raw_age_input              = EXCLUDED.raw_age_input,
  manual_review_required     = EXCLUDED.manual_review_required,
  gender                     = EXCLUDED.gender,
  phone                      = EXCLUDED.phone,
  emergency_contact          = EXCLUDED.emergency_contact,
  historical_tests_requested = EXCLUDED.historical_tests_requested,
  original_excel_number      = EXCLUDED.original_excel_number,
  updated_at                 = timezone('utc', now());

-- -----------------------------------------------------------------------------
-- 4. Post-Import Verification: Strict Pre-Commit Assertions
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_excel_count INT;
  v_total_count INT;
  v_unique_count INT;
  v_missing_range_count INT;
  v_tests_count INT;
  v_imported_visits INT;
  v_imported_orders INT;
BEGIN
  -- 1. Assert exactly 733 imported records from Excel
  SELECT count(*) INTO v_excel_count FROM public.patients WHERE original_excel_number IS NOT NULL;
  IF v_excel_count <> 733 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 1 FAILED: Expected exactly 733 imported excel patients, found %', v_excel_count;
  END IF;

  -- 2. Assert total patient count is EXACTLY 733 in the entire table
  SELECT count(*) INTO v_total_count FROM public.patients;
  IF v_total_count <> 733 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2 FAILED: Total patient count in database is %, expected EXACTLY 733', v_total_count;
  END IF;

  -- 2b. Assert exactly 733 unique patient numbers
  SELECT count(DISTINCT patient_number) INTO v_unique_count FROM public.patients;
  IF v_unique_count <> 733 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2b FAILED: Unique patient numbers count is %, expected 733', v_unique_count;
  END IF;

  -- 2c. Assert no legacy patient IDs remain active
  IF EXISTS (
    SELECT 1 FROM public.patients 
    WHERE id IN ('8f419b26-b6cc-489f-b393-5fd8dd365682'::uuid, '8dcdbadf-177e-46d6-b630-15b7a936d152'::uuid)
       OR patient_number IN ('LAB-2026-1001', 'LAB-2026-1002')
  ) THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2c FAILED: Legacy training patient records still exist in public.patients';
  END IF;

  -- 2d. Assert emergency_contact does NOT contain "Historical tests:"
  IF EXISTS (SELECT 1 FROM public.patients WHERE emergency_contact ILIKE '%Historical tests:%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2d FAILED: Found "Historical tests:" in emergency_contact! Tests must be isolated in historical_tests_requested.';
  END IF;

  -- 2e. Assert historical_tests_requested is populated
  SELECT count(*) INTO v_tests_count FROM public.patients WHERE historical_tests_requested IS NOT NULL;
  IF v_tests_count = 0 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2e FAILED: historical_tests_requested was not populated!';
  END IF;

  -- 2f. Assert ZERO visits or ordered tests were created for imported patients
  SELECT count(*) INTO v_imported_visits 
  FROM public.patient_visits pv 
  JOIN public.patients p ON pv.patient_id = p.id 
  WHERE p.original_excel_number IS NOT NULL;

  IF v_imported_visits <> 0 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 2f FAILED: Found % clinical visits linked to imported excel patients! Historical tests must not be converted to orders.', v_imported_visits;
  END IF;

  -- 3. Assert duplicate pairs (896, 896-B, 897, 897-B, 898, 898-B, 899, 899-B)
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '896' AND full_name ILIKE '%Amina%Mohammed%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.1 FAILED: Patient 896 (Amina Mohammed) missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '896-B' AND full_name ILIKE '%Zainab%Munkaila%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.2 FAILED: Patient 896-B (Zainab Munkaila) missing';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '897' AND full_name ILIKE '%Yasir%Mohammed%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.3 FAILED: Patient 897 (Yasir Mohammed) missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '897-B' AND full_name ILIKE '%Hauwa%Mustapha%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.4 FAILED: Patient 897-B (Hauwa Mustapha) missing';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '898' AND full_name ILIKE '%Sezlu%Ibrahim%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.5 FAILED: Patient 898 (Sezlu Ibrahim) missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '898-B' AND full_name ILIKE '%Audu%Musa%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.6 FAILED: Patient 898-B (Audu Musa) missing';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '899' AND full_name ILIKE '%Hdm%Mustapha%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.7 FAILED: Patient 899 (Hdm Mustapha) missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '899-B' AND full_name ILIKE '%Haruna%Umar%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 3.8 FAILED: Patient 899-B (Haruna Umar) missing';
  END IF;

  -- 4. Assert missing range 629 to 662 is completely absent using safe CASE validation
  SELECT count(*) INTO v_missing_range_count
  FROM public.patients
  WHERE (
    CASE 
      WHEN patient_number ~ '^[0-9]+$' THEN (patient_number::integer BETWEEN 629 AND 662)
      ELSE FALSE
    END
  );

  IF v_missing_range_count <> 0 THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 4 FAILED: Detected % patient numbers in skipped range 629-662', v_missing_range_count;
  END IF;

  -- 5. Assert Patient 957 integrity (IBRAHIM ABDULLAHI)
  IF NOT EXISTS (SELECT 1 FROM public.patients WHERE patient_number = '957' AND full_name ILIKE '%IBRAHIM%ABDULLAHI%') THEN
    RAISE EXCEPTION 'IMPORT ASSERTION 5 FAILED: Patient 957 is not IBRAHIM ABDULLAHI';
  END IF;

  RAISE NOTICE 'ALL IMPORT ASSERTIONS PASSED: Exactly 733 excel patients verified with exact duplicate and sequence integrity.';
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Verify Pre-Migration lab_settings Backup Exists (Captured Pre-Deletion)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_count INT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = '_migration_backup_lab_settings'
  ) THEN
    RAISE EXCEPTION 'IMPORT ABORTED: Pre-migration settings backup table _migration_backup_lab_settings does not exist! Capture must occur prior to deletion.';
  END IF;

  SELECT count(*) INTO v_count FROM public._migration_backup_lab_settings;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'IMPORT ABORTED: _migration_backup_lab_settings contains % rows, expected exactly 1', v_count;
  END IF;

  RAISE NOTICE 'VERIFIED: Pre-migration lab_settings backup verified (1 row). Proceeding to update allocator to 963...';
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. Configure Sequence Allocator for Subsequent Walk-In Patients Starting at 963
-- Safeguard: If next_patient_seq has already advanced past 963 or walk-in patients exist,
-- never rewind the sequence; preserve the highest allocated sequence to prevent duplicates.
-- Regardless of previous format (e.g. {SEQ}, LAB-{YYYY}-{PAD_SEQ}), existing next_patient_seq
-- is always included in the GREATEST() calculation so sequences are never reset downwards.
-- -----------------------------------------------------------------------------
UPDATE public.lab_settings
SET patient_number_format = '{SEQ}',
    patient_number_prefix = NULL,
    next_patient_seq      = GREATEST(
      coalesce(next_patient_seq, 963),
      963,
      coalesce((SELECT MAX(patient_number::bigint) + 1 FROM public.patients WHERE patient_number ~ '^\d+$'), 963)
    ),
    updated_at            = timezone('utc', now())
WHERE id = 'default';

-- Verify sequence configuration
DO $$
DECLARE
  v_seq integer;
  v_fmt text;
BEGIN
  SELECT next_patient_seq, patient_number_format INTO v_seq, v_fmt
  FROM public.lab_settings 
  WHERE id = 'default';

  IF v_fmt IS DISTINCT FROM '{SEQ}' OR v_seq < 963 THEN
    RAISE EXCEPTION 'SEQUENCE CONFIGURATION FAILED: lab_settings id=default must have format={SEQ} and next_patient_seq >= 963. Found format=%, seq=%', v_fmt, v_seq;
  END IF;
  RAISE NOTICE 'SEQUENCE VERIFIED: lab_settings configured to {SEQ} with next_patient_seq = % (>= 963).', v_seq;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Audit Log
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
  'BULK_PATIENT_REGISTER_IMPORT',
  'patients',
  'bulk_import_733',
  (SELECT id FROM public.staff_profiles WHERE role = 'superuser' LIMIT 1),
  'System Administrator',
  jsonb_build_object(
    'total_imported_records', 733,
    'next_patient_seq_configured', (SELECT next_patient_seq FROM public.lab_settings WHERE id = 'default'),
    'patient_number_format', '{SEQ}',
    'timestamp', timezone('utc', now())
  ),
  timezone('utc', now())
);

COMMIT;
