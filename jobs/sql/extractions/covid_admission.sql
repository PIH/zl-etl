### This report is a row per encounter report.
### Admission covid encounters

## sql updates
SET sql_safe_updates = 0;
SET SESSION group_concat_max_len = 100000;
set @partition = '${partitionNum}';

-- Delete temporary admission encounter table if exists
DROP TEMPORARY TABLE IF EXISTS temp_covid_admission_encounter;

-- create temporary admission encounter table
CREATE TEMPORARY TABLE temp_covid_admission_encounter
(
	encounter_id				INT PRIMARY KEY,
	patient_id				INT,
	encounter_datetime			DATETIME,
    	date_entered                 DATETIME,
    	user_entered                 VARCHAR(50),
	visit_id			INT,
	visit_location			VARCHAR(255),
	site			VARCHAR(255),
	health_care_worker			VARCHAR(11),
	health_care_worker_type		VARCHAR(255),
	home_medications			TEXT,
  	allergies				TEXT,
  	symptom_start_date			DATE,
  	comorbidities				VARCHAR(11),
 	diabetes_type1				VARCHAR(11),
  	diabetes_type2				VARCHAR(11),
	hypertension				VARCHAR(11),
	epilepsy				VARCHAR(11),
	sickle_cell_anemia			VARCHAR(11),
	rheumatic_heart_disease			VARCHAR(11),
	hiv_disease				VARCHAR(11),
	chronic_kidney_disease			VARCHAR(11),
	asthma					VARCHAR(11),
	copd					VARCHAR(11),
	tuberculosis				VARCHAR(11),
	cardiomyopathy				VARCHAR(11),
	stroke					VARCHAR(11),
	malnutrition				VARCHAR(11),
	psychosis				VARCHAR(11),
	substance_abuse				VARCHAR(11),
	other_comorbidity			VARCHAR(11),
	other_comorbidity_specified		TEXT,
	other_mental_health			TEXT,
	tobacco					VARCHAR(255),
	transfer_from_other_facility		VARCHAR(11),
	transfer_facility_name			TEXT,
	contact_case_14d			VARCHAR(11)
);

SET @et_covid_admission = encounter_type('COVID-19 Admission');

-- insert into temp_covid_admission_encounter
INSERT INTO temp_covid_admission_encounter
(
	encounter_id,
	patient_id,
	encounter_datetime,
    date_entered,
    user_entered
)
SELECT
	e.encounter_id,
	e.patient_id,
	e.encounter_datetime,
    e.date_created,
    IFNULL(u.username, u.system_id)
FROM
	encounter e
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE
	e.voided = 0
	AND e.encounter_type = @et_covid_admission;

-- Delete test patients
DELETE FROM temp_covid_admission_encounter
WHERE
    patient_id IN (SELECT
        a.person_id
    FROM
        person_attribute a
            INNER JOIN
        person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
         WHERE
        a.value = 'true'
        AND t.name = 'Test Patient');

-- obs of these encounters, read once and indexed (P6)
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS
SELECT o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.value_datetime, o.value_text, o.comments, o.date_created
FROM obs o
INNER JOIN temp_covid_admission_encounter t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;
CREATE INDEX temp_obs_ec ON temp_obs(encounter_id, concept_id);

-- as OBS_SINGLE_VALUE_CODED returns: the name of PIH YES when the answer exists
SET @yes_name = concept_name(concept_from_mapping('PIH','YES'), global_property_value('default_locale', 'en'));
SET @c_ciel_111103 = concept_from_mapping('CIEL', '111103');
SET @c_ciel_112141 = concept_from_mapping('CIEL', '112141');
SET @c_ciel_112603 = concept_from_mapping('CIEL', '112603');
SET @c_ciel_113227 = concept_from_mapping('CIEL', '113227');
SET @c_ciel_113517 = concept_from_mapping('CIEL', '113517');
SET @c_ciel_115122 = concept_from_mapping('CIEL', '115122');
SET @c_ciel_117399 = concept_from_mapping('CIEL', '117399');
SET @c_ciel_117703 = concept_from_mapping('CIEL', '117703');
SET @c_ciel_121375 = concept_from_mapping('CIEL', '121375');
SET @c_ciel_1295 = concept_from_mapping('CIEL', '1295');
SET @c_ciel_138405 = concept_from_mapping('CIEL', '138405');
SET @c_ciel_142473 = concept_from_mapping('CIEL', '142473');
SET @c_ciel_142474 = concept_from_mapping('CIEL', '142474');
SET @c_ciel_145438 = concept_from_mapping('CIEL', '145438');
SET @c_ciel_155 = concept_from_mapping('CIEL', '155');
SET @c_ciel_160563 = concept_from_mapping('CIEL', '160563');
SET @c_ciel_161550 = concept_from_mapping('CIEL', '161550');
SET @c_ciel_162141 = concept_from_mapping('CIEL', '162141');
SET @c_ciel_162165 = concept_from_mapping('CIEL', '162165');
SET @c_ciel_162633 = concept_from_mapping('CIEL', '162633');
SET @c_ciel_162747 = concept_from_mapping('CIEL', '162747');
SET @c_ciel_163044 = concept_from_mapping('CIEL', '163044');
SET @c_ciel_163731 = concept_from_mapping('CIEL', '163731');
SET @c_ciel_166014 = concept_from_mapping('CIEL', '166014');
SET @c_ciel_1730 = concept_from_mapping('CIEL', '1730');
SET @c_ciel_5016 = concept_from_mapping('CIEL', '5016');
SET @c_ciel_5619 = concept_from_mapping('CIEL', '5619');
SET @c_ciel_5622 = concept_from_mapping('CIEL', '5622');
SET @c_pih_12976 = concept_from_mapping('PIH', '12976');
SET @c_pih_other = concept_from_mapping('PIH', 'OTHER');

-- Health Care Worker
UPDATE temp_covid_admission_encounter SET health_care_worker = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_5619, 'en');

-- Health care worker type
UPDATE temp_covid_admission_encounter SET health_care_worker_type = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_166014, 'en');

-- Home medication
UPDATE temp_covid_admission_encounter SET home_medications = obs_value_text_from_temp_using_concept_id(encounter_id, @c_ciel_162165);

-- Allergies
UPDATE temp_covid_admission_encounter SET allergies = obs_value_text_from_temp_using_concept_id(encounter_id, @c_ciel_162141);

-- Symptom start date
UPDATE temp_covid_admission_encounter SET symptom_start_date = obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_ciel_1730);

-- Comorbidities
-- Comorbidities(yes/no)
UPDATE temp_covid_admission_encounter SET comorbidities = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_12976, 'en');

-- Type 1 DM
UPDATE temp_covid_admission_encounter t SET diabetes_type1 = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_142474);

-- Type 2 DM
UPDATE temp_covid_admission_encounter t SET diabetes_type2 = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_142473);

-- Hypertension
UPDATE temp_covid_admission_encounter t SET hypertension = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_117399);

-- Epilepsy
UPDATE temp_covid_admission_encounter t SET epilepsy = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_155);

-- Sickle-cell anemia
UPDATE temp_covid_admission_encounter t SET sickle_cell_anemia = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_117703);

-- Rheumatic heart disease
UPDATE temp_covid_admission_encounter t SET rheumatic_heart_disease = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_113227);

-- Hiv disease
UPDATE temp_covid_admission_encounter t SET hiv_disease = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_138405);

-- Chronic kidney disease
UPDATE temp_covid_admission_encounter t SET chronic_kidney_disease = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_145438);

-- asthma
UPDATE temp_covid_admission_encounter t SET asthma = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_121375);

-- copd
UPDATE temp_covid_admission_encounter t SET copd = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_1295);

-- Tuberculosis
UPDATE temp_covid_admission_encounter t SET tuberculosis = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_112141);

-- Cardiomyopathy
UPDATE temp_covid_admission_encounter t SET cardiomyopathy = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_5016);

-- Stroke
UPDATE temp_covid_admission_encounter t SET stroke = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_111103);

-- Malnutrition
UPDATE temp_covid_admission_encounter t SET malnutrition = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_115122);

-- Psychosis
UPDATE temp_covid_admission_encounter t SET psychosis = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_113517);

-- Substance abuse
UPDATE temp_covid_admission_encounter t SET substance_abuse = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_112603);

-- Other comorbidity
UPDATE temp_covid_admission_encounter t SET other_comorbidity = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_162747 AND o.value_coded = @c_ciel_5622);

-- Other comorbidity specify
UPDATE temp_covid_admission_encounter SET other_comorbidity_specified = obs_comments_from_temp_using_concept_id(encounter_id, @c_ciel_162747, @c_pih_other);

-- Other mental health
UPDATE temp_covid_admission_encounter SET other_mental_health = obs_value_text_from_temp_using_concept_id(encounter_id, @c_ciel_163044);

-- tobacco
UPDATE temp_covid_admission_encounter SET tobacco = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_163731, 'en');

-- transfer_from_other_facility
UPDATE temp_covid_admission_encounter SET transfer_from_other_facility = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_160563, 'en');

-- transfer_facility_name
UPDATE temp_covid_admission_encounter SET transfer_facility_name = obs_value_text_from_temp_using_concept_id(encounter_id, @c_ciel_161550);

-- contact_case_14d
UPDATE temp_covid_admission_encounter SET contact_case_14d = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_162633, 'en');

-- Sets visit_id from the encounter.
UPDATE temp_covid_admission_encounter t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
SET t.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter's location (fallback for rows with no visit).
UPDATE temp_covid_admission_encounter t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET t.site = l.site;

CREATE INDEX temp_covid_admission_encounter_vi ON temp_covid_admission_encounter(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_covid_admission_encounter t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET t.visit_location = l.location_name,
    t.site = l.location_name;

-- EMR ids once per patient
DROP TEMPORARY TABLE IF EXISTS temp_covid_admission_emrids;
CREATE TEMPORARY TABLE temp_covid_admission_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_covid_admission_emrids (patient_id) SELECT DISTINCT patient_id FROM temp_covid_admission_encounter;
DROP TEMPORARY TABLE IF EXISTS temp_covid_admission_identifiers;
CREATE TEMPORARY TABLE temp_covid_admission_identifiers (patient_identifier_id INT PRIMARY KEY, patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME,
    INDEX (patient_id, preferred, date_created, patient_identifier_id));
INSERT INTO temp_covid_admission_identifiers (patient_identifier_id, patient_id, identifier, preferred, date_created)
SELECT i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
INNER JOIN temp_covid_admission_emrids t ON t.patient_id = i.patient_id
WHERE i.voided = 0;
-- as zlemr(): preferred first, then the latest created
UPDATE temp_covid_admission_emrids t SET emr_id =
    (SELECT i.identifier FROM temp_covid_admission_identifiers i WHERE i.patient_id = t.patient_id
     ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

## EXECUTE FINAL SELECTION
SELECT
	concat(@partition,'-',t.encounter_id),
	ids.emr_id,
	encounter_datetime,
    date_entered,
    user_entered,
	IF(visit_id IS NULL, NULL, concat(@partition,'-',visit_id))	visit_id,
	visit_location,
	site,
	IF(health_care_worker like "%Yes%", 1, NULL)			health_care_worker,
  health_care_worker_type,
	home_medications,
	allergies,
	symptom_start_date,
	comorbidities,
	IF(diabetes_type1 like "%Yes%", 1, NULL)			diabetes_type1,
	IF(diabetes_type2 like "%Yes%", 1, NULL)			diabetes_type2,
	IF(hypertension like "%Yes%", 1, NULL)				hypertension,
	IF(epilepsy like "%Yes%", 1, NULL)				epilepsy,
	IF(sickle_cell_anemia like "%Yes%", 1, NULL)			sickle_cell_anemia,
	IF(rheumatic_heart_disease like "%Yes%", 1, NULL)		rheumatic_heart_disease,
	IF(hiv_disease like "%Yes%", 1, NULL)				hiv_disease,
	IF(chronic_kidney_disease like "%Yes%", 1, NULL)		chronic_kidney_disease,
	IF(asthma like "%Yes%", 1, NULL)				asthma,
	IF(copd like "%Yes%", 1, NULL)					copd,
	IF(tuberculosis like "%Yes%", 1, NULL)				tuberculosis,
	IF(cardiomyopathy like "%Yes%", 1, NULL)			cardiomyopathy,
	IF(stroke like "%Yes%", 1, NULL)				stroke,
	IF(malnutrition like "%Yes%", 1, NULL)				malnutrition,
	IF(psychosis like "%Yes%", 1, NULL)				psychosis,
	IF(substance_abuse like "%Yes%", 1, NULL)			substance_abuse,
	IF(other_comorbidity like "%Yes%", 1, NULL)			other_comorbidity,
	other_comorbidity_specified,
	other_mental_health,
	tobacco,
	transfer_from_other_facility,
	transfer_facility_name,
	contact_case_14d
FROM temp_covid_admission_encounter t
INNER JOIN temp_covid_admission_emrids ids ON ids.patient_id = t.patient_id
ORDER BY t.patient_id;
