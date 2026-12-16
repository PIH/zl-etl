-- ---------------------------------------------------------------
-- prep_visit
-- One row per PrEP Intake or PrEP Followup encounter
-- Forms: zl-emr htmlforms/hiv/prep-intake.xml and prep-followup.xml
-- Columns that only exist on one of the two forms are NULL for the other encounter type.
-- index_asc / index_desc / index_program_asc / index_program_desc are populated
-- downstream in sql/derivations/update_index_numbers.sql
-- ---------------------------------------------------------------
SET sql_safe_updates = 0;
SET @partition = '${partitionNum}';
SET @locale = 'en';

SET @prep_intake   = (SELECT encounter_type_id FROM encounter_type WHERE uuid = '2fb72359-f6fe-4b37-bb11-9b4cb5fd6ca7');
SET @prep_followup = (SELECT encounter_type_id FROM encounter_type WHERE uuid = '4fe5fc03-b42b-4bb2-8ed8-e3c7de8942fb');
SET @prep_program  = (SELECT program_id FROM program WHERE uuid = 'c5e3e6ca-d10f-4b80-9152-11a91f7d38eb');
SET @emr_identifier_type  = 'a541af1e-105c-40bf-b345-ba1fd6a59b85';
SET @prep_identifier_type = 'ea204038-be61-432d-a3fe-df31f784365e';

SET @vmmc     = concept_from_mapping('CIEL','166677');
SET @vmmc_yes = concept_from_mapping('CIEL','145096');
SET @vmmc_no  = concept_from_mapping('CIEL','163841');

DROP TEMPORARY TABLE IF EXISTS temp_prep_visit;
CREATE TEMPORARY TABLE temp_prep_visit
(
encounter_id                      INT(11),
visit_id                          INT(11),
patient_id                        INT(11),
emr_id                            VARCHAR(50),
prep_code                         VARCHAR(50),
prep_program_id                   INT(11),
encounter_type_id                 INT(11),
encounter_type                    VARCHAR(255),
encounter_datetime                DATETIME,
datetime_created                  DATETIME,
creator                           INT(11),
user_entered                      VARCHAR(255),
provider                          VARCHAR(255),
encounter_location_id             INT(11),
encounter_location                VARCHAR(255),
visit_location                    VARCHAR(255),
site                              VARCHAR(255),
-- intake: overview / population category
pop_msm                           BOOLEAN,
pop_sex_worker                    BOOLEAN,
pop_transgender                   BOOLEAN,
pop_injection_drug_user           BOOLEAN,
pop_serodiscordant_couple         BOOLEAN,
pop_other                         BOOLEAN,
education_level                   VARCHAR(255),
-- labs (both forms)
hiv_test_obs_group_id             INT(11),
hiv_test_result                   VARCHAR(255),
hiv_test_date                     DATE,
rpr_obs_group_id                  INT(11),
rpr_result                        VARCHAR(255),
rpr_date                          DATE,
creatinine_clearance              DOUBLE,
-- intake: steps before PrEP / screening / consent / initiation
prep_counseling                   BOOLEAN,
interested_in_prep                BOOLEAN,
hep_b_surface_antigen             VARCHAR(255),
pregnancy_test_result             VARCHAR(255),
last_sex_date                     DATE,
acute_hiv_signs                   BOOLEAN,
start_prep                        BOOLEAN,
prep_consent                      BOOLEAN,
prep_start_date                   DATE,
-- intake: transfer / referral in
followed_elsewhere_for_prep       BOOLEAN,
estimated_program_start_date      DATE,
referral_clinic                   TEXT,
referral_date                     DATE,
-- followup: monitoring
pregnant                          BOOLEAN,
breastfeeding_status              VARCHAR(255),
wean_date                         DATE,
side_effect_abdominal_pain        BOOLEAN,
side_effect_rash                  BOOLEAN,
side_effect_nausea                BOOLEAN,
side_effect_vomiting              BOOLEAN,
side_effect_diarrhea              BOOLEAN,
side_effect_fatigue               BOOLEAN,
side_effect_swollen_lymph_nodes   BOOLEAN,
side_effect_fever                 BOOLEAN,
side_effect_other                 BOOLEAN,
side_effect_other_text            TEXT,
sti_urethral_discharge            BOOLEAN,
sti_genital_ulcers                BOOLEAN,
sti_abnormal_vaginal_bleeding     BOOLEAN,
sti_foul_vaginal_discharge        BOOLEAN,
sti_abdominal_pain                BOOLEAN,
sti_scrotal_swelling              BOOLEAN,
sti_inguinal_bubo                 BOOLEAN,
sti_other                         BOOLEAN,
sti_other_text                    TEXT,
-- drug orders (both forms)
prep_drugs_prescribed             TEXT,
prep_drugs_discontinued           TEXT,
-- prevention and education (both forms)
hiv_risk_counseling               BOOLEAN,
condoms_provided                  BOOLEAN,
lubricant_provided                BOOLEAN,
vmmc                              BOOLEAN,
other_prevention                  TEXT,
-- followup: status
prep_adherence                    VARCHAR(255),
disposition                       VARCHAR(255),
remarks                           TEXT,
-- both forms
next_visit_date                   DATE,
index_asc                         INT,
index_desc                        INT,
index_program_asc                 INT,
index_program_desc                INT
);

INSERT INTO temp_prep_visit (encounter_id, visit_id, patient_id, encounter_type_id, encounter_datetime, datetime_created, creator, encounter_location_id)
SELECT encounter_id, visit_id, patient_id, encounter_type, encounter_datetime, date_created, creator, location_id
FROM encounter
WHERE voided = 0
AND encounter_type IN (@prep_intake, @prep_followup);

CREATE INDEX temp_prep_visit_pid ON temp_prep_visit (patient_id);
CREATE INDEX temp_prep_visit_eid ON temp_prep_visit (encounter_id);

-- remove test patients
DELETE FROM temp_prep_visit
WHERE patient_id IN
	(SELECT a.person_id
	FROM person_attribute a
	INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
		AND a.value = 'true'
		AND t.name = 'Test Patient');

-- ---------------------------------------------------------------
-- encounter-level columns
-- ---------------------------------------------------------------
UPDATE temp_prep_visit t
INNER JOIN encounter_type et ON et.encounter_type_id = t.encounter_type_id
SET t.encounter_type = et.name;

-- identifiers (functions run once per patient)
DROP TEMPORARY TABLE IF EXISTS temp_prep_identifiers;
CREATE TEMPORARY TABLE temp_prep_identifiers
(
patient_id   INT(11) PRIMARY KEY,
emr_id       VARCHAR(50),
prep_code    VARCHAR(50)
);
INSERT INTO temp_prep_identifiers (patient_id)
SELECT DISTINCT patient_id FROM temp_prep_visit;

-- picked as patient_identifier() does
DROP TEMPORARY TABLE IF EXISTS temp_prep_identifier_rows;
CREATE TEMPORARY TABLE temp_prep_identifier_rows (patient_id INT, type_name VARCHAR(50), type_uuid CHAR(38), identifier VARCHAR(50), preferred TINYINT,
  date_created DATETIME, patient_identifier_id INT, INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, pit.name AS type_name, pit.uuid AS type_uuid, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_prep_identifiers t ON t.patient_id = i.patient_id
WHERE i.voided = 0
AND (pit.name IN (@emr_identifier_type, @prep_identifier_type) OR pit.uuid IN (@emr_identifier_type, @prep_identifier_type));

UPDATE temp_prep_identifiers t
SET emr_id = (SELECT i.identifier FROM temp_prep_identifier_rows i WHERE i.patient_id = t.patient_id
              AND (i.type_name = @emr_identifier_type OR i.type_uuid = @emr_identifier_type)
              ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);
UPDATE temp_prep_identifiers t
SET prep_code = (SELECT i.identifier FROM temp_prep_identifier_rows i WHERE i.patient_id = t.patient_id
                 AND (i.type_name = @prep_identifier_type OR i.type_uuid = @prep_identifier_type)
                 ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

UPDATE temp_prep_visit t
INNER JOIN temp_prep_identifiers i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id,
	t.prep_code = i.prep_code;

-- users: name picked as person_name_of_user() does
DROP TEMPORARY TABLE IF EXISTS temp_prep_users;
CREATE TEMPORARY TABLE temp_prep_users
(
user_id    INT(11) PRIMARY KEY,
user_name  VARCHAR(255)
);
INSERT INTO temp_prep_users (user_id)
SELECT DISTINCT creator FROM temp_prep_visit;

DROP TEMPORARY TABLE IF EXISTS temp_prep_user_names;
CREATE TEMPORARY TABLE temp_prep_user_names (user_id INT, person_name_id INT, name TEXT, preferred TINYINT, date_created DATETIME,
  INDEX (user_id, preferred, date_created, person_name_id))
SELECT u.user_id, pn.person_name_id, CONCAT(pn.given_name, ' ', pn.family_name) AS name, pn.preferred, pn.date_created
FROM person_name pn
INNER JOIN users u ON u.person_id = pn.person_id
INNER JOIN temp_prep_users tu ON tu.user_id = u.user_id
WHERE pn.voided = 0;

UPDATE temp_prep_users t
SET user_name = (SELECT n.name FROM temp_prep_user_names n WHERE n.user_id = t.user_id
                 ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1);

UPDATE temp_prep_visit t
INNER JOIN temp_prep_users u ON u.user_id = t.creator
SET t.user_entered = u.user_name;

-- provider: the first (lowest encounter_provider_id) non-voided encounter provider who has a non-voided name,
-- named by their lowest non-voided person_name_id, as provider() does, from one pass (P6)
DROP TEMPORARY TABLE IF EXISTS temp_prep_provider;
CREATE TEMPORARY TABLE temp_prep_provider
(
encounter_id           INT(11) PRIMARY KEY,
encounter_provider_id  INT(11),
person_id              INT(11),
provider_name          VARCHAR(255)
);
INSERT INTO temp_prep_provider (encounter_id, encounter_provider_id)
SELECT ep.encounter_id, MIN(ep.encounter_provider_id)
FROM encounter_provider ep
INNER JOIN temp_prep_visit t ON t.encounter_id = ep.encounter_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE ep.voided = 0
AND EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;

UPDATE temp_prep_provider p
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = p.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
SET p.person_id = pv.person_id;

DROP TEMPORARY TABLE IF EXISTS temp_prep_provider_name;
CREATE TEMPORARY TABLE temp_prep_provider_name
(
person_id       INT(11) PRIMARY KEY,
person_name_id  INT(11),
provider_name   VARCHAR(255)
);
INSERT INTO temp_prep_provider_name (person_id, person_name_id)
SELECT pn.person_id, MIN(pn.person_name_id)
FROM person_name pn
INNER JOIN (SELECT DISTINCT person_id FROM temp_prep_provider) d ON d.person_id = pn.person_id
WHERE pn.voided = 0
GROUP BY pn.person_id;

UPDATE temp_prep_provider_name n
INNER JOIN person_name pn ON pn.person_name_id = n.person_name_id
SET n.provider_name = CONCAT(pn.given_name, ' ', pn.family_name);

UPDATE temp_prep_visit t
INNER JOIN temp_prep_provider p ON p.encounter_id = t.encounter_id
INNER JOIN temp_prep_provider_name n ON n.person_id = p.person_id
SET t.provider = n.provider_name;

-- the PrEP enrollment open on the encounter date (latest enrolled), from one pass over patient_program (P6)
DROP TEMPORARY TABLE IF EXISTS temp_prep_program;
CREATE TEMPORARY TABLE temp_prep_program (encounter_id INT, patient_program_id INT, date_enrolled DATETIME,
	INDEX (encounter_id, date_enrolled, patient_program_id));
INSERT INTO temp_prep_program (encounter_id, patient_program_id, date_enrolled)
SELECT t.encounter_id, pp.patient_program_id, pp.date_enrolled
FROM temp_prep_visit t
INNER JOIN patient_program pp ON pp.patient_id = t.patient_id AND pp.program_id = @prep_program
WHERE DATE(pp.date_enrolled) <= DATE(t.encounter_datetime)
AND (DATE(pp.date_completed) >= DATE(t.encounter_datetime) OR pp.date_completed IS NULL);

UPDATE temp_prep_visit t
SET prep_program_id = (SELECT p.patient_program_id FROM temp_prep_program p WHERE p.encounter_id = t.encounter_id
	ORDER BY p.date_enrolled DESC, p.patient_program_id DESC LIMIT 1);

-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
CREATE INDEX temp_prep_visit_li ON temp_prep_visit (encounter_location_id);
UPDATE temp_prep_visit t
INNER JOIN locations ls ON ls.location_id = t.encounter_location_id
SET t.encounter_location = ls.location_name,
	t.site = ls.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
CREATE INDEX temp_prep_visit_vi ON temp_prep_visit (visit_id);
UPDATE temp_prep_visit t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations ls ON ls.location_id = v.location_id
SET t.visit_location = ls.location_name,
	t.site = ls.location_name;

-- ---------------------------------------------------------------
-- obs
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs
SELECT o.obs_id, o.voided, o.obs_group_id, o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric,
	o.value_text, o.value_datetime, o.comments, o.date_created, o.obs_datetime
FROM obs o
INNER JOIN temp_prep_visit t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;

CREATE INDEX temp_obs_ci1 ON temp_obs (encounter_id, concept_id);
CREATE INDEX temp_obs_ci2 ON temp_obs (obs_group_id, concept_id);
CREATE INDEX temp_obs_oi ON temp_obs (obs_id);

-- concepts looked up once (P7)
SET @c_ciel_105 = concept_from_mapping('CIEL','105');
SET @c_ciel_122983 = concept_from_mapping('CIEL','122983');
SET @c_ciel_123529 = concept_from_mapping('CIEL','123529');
SET @c_ciel_125203 = concept_from_mapping('CIEL','125203');
SET @c_ciel_137155 = concept_from_mapping('CIEL','137155');
SET @c_ciel_140238 = concept_from_mapping('CIEL','140238');
SET @c_ciel_140501 = concept_from_mapping('CIEL','140501');
SET @c_ciel_142412 = concept_from_mapping('CIEL','142412');
SET @c_ciel_150802 = concept_from_mapping('CIEL','150802');
SET @c_ciel_151 = concept_from_mapping('CIEL','151');
SET @c_ciel_159430 = concept_from_mapping('CIEL','159430');
SET @c_ciel_159777 = concept_from_mapping('CIEL','159777');
SET @c_ciel_160578 = concept_from_mapping('CIEL','160578');
SET @c_ciel_160581 = concept_from_mapping('CIEL','160581');
SET @c_ciel_161134 = concept_from_mapping('CIEL','161134');
SET @c_ciel_163181 = concept_from_mapping('CIEL','163181');
SET @c_ciel_163722 = concept_from_mapping('CIEL','163722');
SET @c_ciel_164847 = concept_from_mapping('CIEL','164847');
SET @c_ciel_165162 = concept_from_mapping('CIEL','165162');
SET @c_ciel_165335 = concept_from_mapping('CIEL','165335');
SET @c_ciel_166415 = concept_from_mapping('CIEL','166415');
SET @c_ciel_166513 = concept_from_mapping('CIEL','166513');
SET @c_ciel_166566 = concept_from_mapping('CIEL','166566');
SET @c_ciel_166657 = concept_from_mapping('CIEL','166657');
SET @c_ciel_170089 = concept_from_mapping('CIEL','170089');
SET @c_ciel_1712 = concept_from_mapping('CIEL','1712');
SET @c_ciel_45 = concept_from_mapping('CIEL','45');
SET @c_ciel_512 = concept_from_mapping('CIEL','512');
SET @c_ciel_5272 = concept_from_mapping('CIEL','5272');
SET @c_ciel_5622 = concept_from_mapping('CIEL','5622');
SET @c_ciel_5978 = concept_from_mapping('CIEL','5978');
SET @c_ciel_6096 = concept_from_mapping('CIEL','6096');
SET @c_ciel_864 = concept_from_mapping('CIEL','864');
SET @c_ciel_985 = concept_from_mapping('CIEL','985');
SET @c_pih_11483 = concept_from_mapping('PIH','11483');
SET @c_pih_11522 = concept_from_mapping('PIH','11522');
SET @c_pih_11523 = concept_from_mapping('PIH','11523');
SET @c_pih_1293 = concept_from_mapping('PIH','1293');
SET @c_pih_1374 = concept_from_mapping('PIH','1374');
SET @c_pih_161 = concept_from_mapping('PIH','161');
SET @c_pih_1620 = concept_from_mapping('PIH','1620');
SET @c_pih_1729 = concept_from_mapping('PIH','1729');
SET @c_pih_20885 = concept_from_mapping('PIH','20885');
SET @c_pih_20886 = concept_from_mapping('PIH','20886');
SET @c_pih_20887 = concept_from_mapping('PIH','20887');
SET @c_pih_20888 = concept_from_mapping('PIH','20888');
SET @c_pih_20897 = concept_from_mapping('PIH','20897');
SET @c_pih_20898 = concept_from_mapping('PIH','20898');
SET @c_pih_21422 = concept_from_mapping('PIH','21422');
SET @c_pih_21424 = concept_from_mapping('PIH','21424');
SET @c_pih_21428 = concept_from_mapping('PIH','21428');
SET @c_pih_8620 = concept_from_mapping('PIH','8620');
SET @c_pih_adverse_effect = concept_from_mapping('PIH','ADVERSE EFFECT');
SET @c_pih_date_of_laboratory_test = concept_from_mapping('PIH','DATE OF LABORATORY TEST');
SET @c_pih_no = concept_from_mapping('PIH','NO');
SET @c_pih_return_visit_date = concept_from_mapping('PIH','RETURN VISIT DATE');
SET @c_pih_rpr = concept_from_mapping('PIH','RPR');
SET @c_pih_yes = concept_from_mapping('PIH','YES');

-- Checkbox questions (population category, side effects, STI symptoms):
-- an unchecked box saves no obs, so it cannot be told apart from an unanswered question.
-- Checked = 1, otherwise NULL (never 0). Yes/No radio questions below keep 1 / 0 / NULL.

-- population category (intake checkboxes, CIEL:160581)
UPDATE temp_prep_visit t
SET pop_msm = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_160578);

UPDATE temp_prep_visit t
SET pop_sex_worker = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_166513);

UPDATE temp_prep_visit t
SET pop_transgender = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_166415);

UPDATE temp_prep_visit t
SET pop_injection_drug_user = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_105);

UPDATE temp_prep_visit t
SET pop_serodiscordant_couple = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_6096);

UPDATE temp_prep_visit t
SET pop_other = 1
WHERE encounter_type_id = @prep_intake
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_160581 AND o.value_coded = @c_ciel_5622);

UPDATE temp_prep_visit
SET education_level = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_1712, @locale);

-- HIV test (obs group PIH:11522)
UPDATE temp_prep_visit
SET hiv_test_obs_group_id = obs_id_from_temp_using_concept_id(encounter_id, @c_pih_11522, 0);

UPDATE temp_prep_visit t
SET hiv_test_result = (SELECT GROUP_CONCAT(DISTINCT concept_name(o.value_coded, @locale) ORDER BY concept_name(o.value_coded, @locale) SEPARATOR ' | ')
	FROM temp_obs o WHERE o.obs_group_id = t.hiv_test_obs_group_id AND o.concept_id = @c_ciel_163722)
WHERE hiv_test_obs_group_id IS NOT NULL;

UPDATE temp_prep_visit t
SET hiv_test_date = DATE((SELECT o.value_datetime FROM temp_obs o
	WHERE o.obs_group_id = t.hiv_test_obs_group_id AND o.concept_id = @c_pih_date_of_laboratory_test ORDER BY o.obs_id DESC LIMIT 1))
WHERE hiv_test_obs_group_id IS NOT NULL;

-- RPR / syphilis test (obs group PIH:11523)
UPDATE temp_prep_visit
SET rpr_obs_group_id = obs_id_from_temp_using_concept_id(encounter_id, @c_pih_11523, 0);

UPDATE temp_prep_visit t
SET rpr_result = (SELECT GROUP_CONCAT(DISTINCT concept_name(o.value_coded, @locale) ORDER BY concept_name(o.value_coded, @locale) SEPARATOR ' | ')
	FROM temp_obs o WHERE o.obs_group_id = t.rpr_obs_group_id AND o.concept_id = @c_pih_rpr)
WHERE rpr_obs_group_id IS NOT NULL;

UPDATE temp_prep_visit t
SET rpr_date = DATE((SELECT o.value_datetime FROM temp_obs o
	WHERE o.obs_group_id = t.rpr_obs_group_id AND o.concept_id = @c_pih_date_of_laboratory_test ORDER BY o.obs_id DESC LIMIT 1))
WHERE rpr_obs_group_id IS NOT NULL;

UPDATE temp_prep_visit
SET creatinine_clearance = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_161134);

-- intake: steps before PrEP, screening, consent, initiation
UPDATE temp_prep_visit t
SET prep_counseling       = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_165335 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit t
SET interested_in_prep    = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_166657 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit
SET hep_b_surface_antigen = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_159430, @locale);

UPDATE temp_prep_visit
SET pregnancy_test_result = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_45, @locale);

UPDATE temp_prep_visit
SET last_sex_date         = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_20885));

UPDATE temp_prep_visit t
SET acute_hiv_signs       = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20888 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit t
SET start_prep            = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20886 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit t
SET prep_consent          = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20887 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit
SET prep_start_date       = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_20897));

-- intake: transfer / referral in
UPDATE temp_prep_visit t
SET followed_elsewhere_for_prep  = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_170089 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit
SET estimated_program_start_date = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_21422));

UPDATE temp_prep_visit
SET referral_clinic              = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_11483);

UPDATE temp_prep_visit
SET referral_date                = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_ciel_163181));

-- followup: pregnancy / breastfeeding
UPDATE temp_prep_visit t
SET pregnant             = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_5272 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit
SET breastfeeding_status = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_985, @locale);

UPDATE temp_prep_visit
SET wean_date            = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_ciel_166566));

-- followup: medication side effects (checkboxes, PIH:ADVERSE EFFECT)
UPDATE temp_prep_visit t
SET side_effect_abdominal_pain = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_151);

UPDATE temp_prep_visit t
SET side_effect_rash = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_512);

UPDATE temp_prep_visit t
SET side_effect_nausea = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_5978);

UPDATE temp_prep_visit t
SET side_effect_vomiting = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_122983);

UPDATE temp_prep_visit t
SET side_effect_diarrhea = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_142412);

UPDATE temp_prep_visit t
SET side_effect_fatigue = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_140501);

UPDATE temp_prep_visit t
SET side_effect_swollen_lymph_nodes = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_pih_161);

UPDATE temp_prep_visit t
SET side_effect_fever = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_140238);

UPDATE temp_prep_visit t
SET side_effect_other = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_adverse_effect AND o.value_coded = @c_ciel_5622);

UPDATE temp_prep_visit
SET side_effect_other_text          = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1729)
WHERE encounter_type_id = @prep_followup;

-- followup: STI symptoms (checkboxes, PIH:1293)
UPDATE temp_prep_visit t
SET sti_urethral_discharge = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_123529);

UPDATE temp_prep_visit t
SET sti_genital_ulcers = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_864);

UPDATE temp_prep_visit t
SET sti_abnormal_vaginal_bleeding = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_150802);

UPDATE temp_prep_visit t
SET sti_foul_vaginal_discharge = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_165162);

UPDATE temp_prep_visit t
SET sti_abdominal_pain = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_151);

UPDATE temp_prep_visit t
SET sti_scrotal_swelling = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_125203);

UPDATE temp_prep_visit t
SET sti_inguinal_bubo = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_137155);

UPDATE temp_prep_visit t
SET sti_other = 1
WHERE encounter_type_id = @prep_followup
AND EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_1293 AND o.value_coded = @c_ciel_5622);

UPDATE temp_prep_visit
SET sti_other_text                = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1374)
WHERE encounter_type_id = @prep_followup;

-- prevention and education (both forms)
UPDATE temp_prep_visit t
SET hiv_risk_counseling = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20898 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit t
SET condoms_provided    = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_159777 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit t
SET lubricant_provided  = (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END FROM temp_obs o
	WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_21424 ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_prep_visit
SET other_prevention    = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_21428);

-- VMMC answers are not Yes/No concepts (CIEL:145096 = yes, CIEL:163841 = no on the form)
-- latest entered VMMC obs (highest obs_id) per encounter, picked first (a temporary table can't be read twice in one query)
DROP TEMPORARY TABLE IF EXISTS temp_vmmc_latest;
CREATE TEMPORARY TABLE temp_vmmc_latest (encounter_id INT, obs_id INT, INDEX (encounter_id))
SELECT encounter_id, MAX(obs_id) AS obs_id FROM temp_obs WHERE concept_id = @vmmc GROUP BY encounter_id;

UPDATE temp_prep_visit t
INNER JOIN temp_vmmc_latest l ON l.encounter_id = t.encounter_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.vmmc =
	CASE o.value_coded
		WHEN @vmmc_yes THEN 1
		WHEN @vmmc_no THEN 0
	END;

-- followup: status
UPDATE temp_prep_visit
SET prep_adherence = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_164847, @locale);

UPDATE temp_prep_visit
SET disposition    = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_8620, @locale);

UPDATE temp_prep_visit
SET remarks        = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1620);

-- both forms
UPDATE temp_prep_visit
SET next_visit_date = DATE(obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_return_visit_date));

-- ---------------------------------------------------------------
-- drug orders placed on the form (full order detail is in all_medication_prescribed)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_prep_orders;
CREATE TEMPORARY TABLE temp_prep_orders
(
encounter_id             INT(11) PRIMARY KEY,
drugs_prescribed         TEXT,
drugs_discontinued       TEXT
);
INSERT INTO temp_prep_orders (encounter_id, drugs_prescribed, drugs_discontinued)
SELECT o.encounter_id,
	GROUP_CONCAT(DISTINCT CASE WHEN o.order_action <> 'DISCONTINUE' THEN dr.name END ORDER BY CASE WHEN o.order_action <> 'DISCONTINUE' THEN dr.name END SEPARATOR ' | '),
	GROUP_CONCAT(DISTINCT CASE WHEN o.order_action = 'DISCONTINUE' THEN dr.name END ORDER BY CASE WHEN o.order_action = 'DISCONTINUE' THEN dr.name END SEPARATOR ' | ')
FROM orders o
INNER JOIN drug_order d ON d.order_id = o.order_id
LEFT OUTER JOIN drug dr ON dr.drug_id = d.drug_inventory_id
INNER JOIN temp_prep_visit t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0
GROUP BY o.encounter_id;

UPDATE temp_prep_visit t
INNER JOIN temp_prep_orders o ON o.encounter_id = t.encounter_id
SET t.prep_drugs_prescribed = o.drugs_prescribed,
	t.prep_drugs_discontinued = o.drugs_discontinued;

-- ---------------------------------------------------------------
-- final output
-- ---------------------------------------------------------------
SELECT
	emr_id,
	prep_code,
	CONCAT(@partition, '-', patient_id) "patient_id",
	CONCAT(@partition, '-', encounter_id) "encounter_id",
	CONCAT(@partition, '-', visit_id) "visit_id",
	CONCAT(@partition, '-', prep_program_id) "prep_program_id",
	encounter_type,
	encounter_datetime,
	datetime_created,
	user_entered,
	provider,
	encounter_location,
	visit_location,
	site,
	pop_msm,
	pop_sex_worker,
	pop_transgender,
	pop_injection_drug_user,
	pop_serodiscordant_couple,
	pop_other,
	education_level,
	hiv_test_result,
	hiv_test_date,
	rpr_result,
	rpr_date,
	creatinine_clearance,
	prep_counseling,
	interested_in_prep,
	hep_b_surface_antigen,
	pregnancy_test_result,
	last_sex_date,
	acute_hiv_signs,
	start_prep,
	prep_consent,
	prep_start_date,
	followed_elsewhere_for_prep,
	estimated_program_start_date,
	referral_clinic,
	referral_date,
	pregnant,
	breastfeeding_status,
	wean_date,
	side_effect_abdominal_pain,
	side_effect_rash,
	side_effect_nausea,
	side_effect_vomiting,
	side_effect_diarrhea,
	side_effect_fatigue,
	side_effect_swollen_lymph_nodes,
	side_effect_fever,
	side_effect_other,
	side_effect_other_text,
	sti_urethral_discharge,
	sti_genital_ulcers,
	sti_abnormal_vaginal_bleeding,
	sti_foul_vaginal_discharge,
	sti_abdominal_pain,
	sti_scrotal_swelling,
	sti_inguinal_bubo,
	sti_other,
	sti_other_text,
	prep_drugs_prescribed,
	prep_drugs_discontinued,
	hiv_risk_counseling,
	condoms_provided,
	lubricant_provided,
	vmmc,
	other_prevention,
	prep_adherence,
	disposition,
	remarks,
	next_visit_date,
	index_asc,
	index_desc,
	index_program_asc,
	index_program_desc
FROM temp_prep_visit;
