#### This report returns a row per diagnosis

## sql updates
SET sql_safe_updates = 0;
SET SESSION group_concat_max_len = 100000;
SET @partition = '${partitionNum}';

-- Delete temporary covid encounter table if exists
DROP TEMPORARY TABLE IF EXISTS temp_covid_encounters;

-- create temporary tale temp_covid_encounters
CREATE TEMPORARY TABLE temp_covid_encounters
(
	encounter_id 			    INT,
	encounter_type_id     INT,
	patient_id            INT,
	encounter_date        DATE,
	encounter_type        VARCHAR(255),
	location              TEXT,
    	date_entered          DATETIME,
    	user_entered          VARCHAR(50),
	visit_id              INT,
	visit_location        VARCHAR(255),
	site              VARCHAR(255),
	covid19_diagnosis     VARCHAR(255)
);

SET @et_covid_admission = ENCOUNTER_TYPE('COVID-19 Admission');
SET @et_covid_progress = ENCOUNTER_TYPE('COVID-19 Progress');
SET @et_covid_discharge = ENCOUNTER_TYPE('COVID-19 Discharge');

-- insert into temp_covid_encounters
INSERT INTO temp_covid_encounters
(
	encounter_id,
	encounter_type_id,
	patient_id,
	encounter_date,
	location,
    date_entered,
    user_entered
)
SELECT
	e.encounter_id,
	e.encounter_type,
	e.patient_id,
	DATE(e.encounter_datetime),
	l.name,
    e.date_created,
    IFNULL(u.username, u.system_id)
FROM
	encounter e
LEFT OUTER JOIN location l ON l.location_id = e.location_id
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE
	e.voided = 0
	AND e.encounter_type IN (@et_covid_admission, @et_covid_progress, @et_covid_discharge);

CREATE INDEX temp_covid_encounters_ei ON temp_covid_encounters(encounter_id);

UPDATE temp_covid_encounters tc LEFT JOIN encounter_type et ON tc.encounter_type_id = et.encounter_type_id
SET encounter_type = et.name;

-- Delete test patients
DELETE FROM temp_covid_encounters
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

-- Sets visit_id from the encounter.
UPDATE temp_covid_encounters tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
SET tc.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter's location (fallback for rows with no visit).
UPDATE temp_covid_encounters tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET tc.site = l.site;

CREATE INDEX temp_covid_encounters_vi ON temp_covid_encounters(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_covid_encounters tc
INNER JOIN visit v ON v.visit_id = tc.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET tc.visit_location = l.location_name,
    tc.site = l.location_name;

SET @c_ciel_165793 = CONCEPT_FROM_MAPPING('CIEL', '165793');

-- obs of these encounters, read once and indexed (P6)
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS
SELECT o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.date_created
FROM obs o
INNER JOIN (SELECT DISTINCT encounter_id FROM temp_covid_encounters) t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0
AND o.concept_id = @c_ciel_165793;
CREATE INDEX temp_obs_ec ON temp_obs(encounter_id, concept_id);

-- COVID 19
UPDATE temp_covid_encounters SET covid19_diagnosis = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165793, 'en');

## Diagnosis
DROP TEMPORARY TABLE IF EXISTS temp_covid_diagnosis;
CREATE TEMPORARY TABLE temp_covid_diagnosis
(
  person_id     INT,
  encounter_id  INT,
  obs_id        INT,
  obs_group_id  INT,
  concept_id    INT,
  concept_names TEXT,
  value_coded   INT,
  diagnosis     TEXT
);

-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @diagnosis = CONCEPT_FROM_MAPPING('PIH', 'DIAGNOSIS');
SET @diagnosis_non_coded = CONCEPT_FROM_MAPPING('PIH', 'Diagnosis or problem, non-coded');
SET @c_pih_visit_diagnoses = CONCEPT_FROM_MAPPING('PIH', 'Visit Diagnoses');
SET @c_pih_clinical_impression_diagnosis_confirmed = CONCEPT_FROM_MAPPING('PIH', 'CLINICAL IMPRESSION DIAGNOSIS CONFIRMED');
SET @c_pih_diagnosis_order = CONCEPT_FROM_MAPPING('PIH', 'Diagnosis order');
INSERT INTO temp_covid_diagnosis
(
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  concept_names,
  value_coded,
  diagnosis
)
SELECT
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  CONCEPT_NAME(concept_id, 'en'),
  value_coded,
  IFNULL(CONCEPT_NAME(value_coded, 'en'), value_text)
FROM
  obs
WHERE
    voided = 0
AND concept_id IN (@diagnosis, @diagnosis_non_coded)
AND obs_group_id IN (SELECT
    obs_id
FROM
    obs
WHERE
    voided = 0
AND concept_id = @c_pih_visit_diagnoses) AND encounter_id IN (SELECT encounter_id FROM temp_covid_encounters)
ORDER BY person_id;
CREATE INDEX temp_covid_diagnosis_ei ON temp_covid_diagnosis(encounter_id, obs_group_id);

### Diagnosis confirmation
DROP TEMPORARY TABLE IF EXISTS temp_covid_diagnosis_confirmation;
CREATE TEMPORARY TABLE temp_covid_diagnosis_confirmation
(
  person_id     INT,
  encounter_id  INT,
  obs_id        INT,
  obs_group_id  INT,
  concept_id    INT,
  concept_names TEXT,
  value_coded   INT,
  diagnosis_confirmation TEXT
);

INSERT INTO temp_covid_diagnosis_confirmation
(
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  concept_names,
  value_coded,
  diagnosis_confirmation
)
SELECT
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  CONCEPT_NAME(concept_id, 'en'),
  value_coded,
  CONCEPT_NAME(value_coded, 'en')
FROM
  obs
WHERE
    voided = 0
AND concept_id = @c_pih_clinical_impression_diagnosis_confirmed
AND obs_group_id IN (SELECT obs_id
FROM
  obs
WHERE
  voided = 0
AND concept_id = @c_pih_visit_diagnoses) AND encounter_id IN (SELECT encounter_id FROM temp_covid_encounters)
ORDER BY person_id;
CREATE INDEX temp_covid_diagnosis_confirmation_og ON temp_covid_diagnosis_confirmation(obs_group_id, encounter_id);

# Diagnosis_order
DROP TEMPORARY TABLE IF EXISTS temp_covid_diagnosis_order;
CREATE TEMPORARY TABLE temp_covid_diagnosis_order
(
  person_id       INT,
  encounter_id    INT,
  obs_id          INT,
  obs_group_id    INT,
  concept_id      INT,
  concept_names   TEXT,
  value_coded     INT,
  diagnosis_order TEXT
);

INSERT INTO temp_covid_diagnosis_order
(
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  concept_names,
  value_coded,
  diagnosis_order
)
SELECT
  person_id,
  encounter_id,
  obs_id,
  obs_group_id,
  concept_id,
  CONCEPT_NAME(concept_id, 'en'),
  value_coded,
  CONCEPT_NAME(value_coded, 'en')
FROM
  obs
WHERE
  voided = 0
AND concept_id = @c_pih_diagnosis_order
AND obs_group_id IN (SELECT
  obs_id
FROM
  obs
WHERE
  voided = 0
AND concept_id = @c_pih_visit_diagnoses) AND encounter_id IN (SELECT encounter_id FROM temp_covid_encounters)
ORDER BY person_id;
CREATE INDEX temp_covid_diagnosis_order_og ON temp_covid_diagnosis_order(obs_group_id, encounter_id);

-- EMR ids once per patient
DROP TEMPORARY TABLE IF EXISTS temp_covid_diagnoses_emrids;
CREATE TEMPORARY TABLE temp_covid_diagnoses_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_covid_diagnoses_emrids (patient_id) SELECT DISTINCT patient_id FROM temp_covid_encounters;
DROP TEMPORARY TABLE IF EXISTS temp_covid_diagnoses_identifiers;
CREATE TEMPORARY TABLE temp_covid_diagnoses_identifiers (patient_identifier_id INT PRIMARY KEY, patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME,
    INDEX (patient_id, preferred, date_created, patient_identifier_id));
INSERT INTO temp_covid_diagnoses_identifiers (patient_identifier_id, patient_id, identifier, preferred, date_created)
SELECT i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
INNER JOIN temp_covid_diagnoses_emrids t ON t.patient_id = i.patient_id
WHERE i.voided = 0;
-- as zlemr(): preferred first, then the latest created
UPDATE temp_covid_diagnoses_emrids t SET emr_id =
    (SELECT i.identifier FROM temp_covid_diagnoses_identifiers i WHERE i.patient_id = t.patient_id
     ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

##### FINAL QUERY EXECUTION
SELECT
  ids.emr_id,
  concat(@partition,'-',ce.encounter_id),
  ce.encounter_type,
  ce.location,
  ce.encounter_date,
  ce.date_entered,
  ce.user_entered,
  IF(ce.visit_id IS NULL, NULL, concat(@partition,'-',ce.visit_id)) visit_id,
  ce.visit_location,
  ce.site,
  dor.diagnosis_order,
  d.diagnosis,
  dc.diagnosis_confirmation,
  ce.covid19_diagnosis
FROM
temp_covid_encounters ce
INNER JOIN temp_covid_diagnoses_emrids ids ON ids.patient_id = ce.patient_id
LEFT JOIN
  temp_covid_diagnosis d ON ce.encounter_id = d.encounter_id
LEFT JOIN
temp_covid_diagnosis_confirmation dc ON d.obs_group_id = dc.obs_group_id AND d.encounter_id = dc.encounter_id
LEFT JOIN
temp_covid_diagnosis_order dor ON d.obs_group_id = dor.obs_group_id AND d.encounter_id = dor.encounter_id
ORDER BY ce.patient_id;
