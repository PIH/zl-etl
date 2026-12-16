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

-- insert into temp_covid_encounters
set @et_covid_admission = ENCOUNTER_TYPE('COVID-19 Admission');
set @et_covid_progress = ENCOUNTER_TYPE('COVID-19 Progress');
set @et_covid_discharge = ENCOUNTER_TYPE('COVID-19 Discharge');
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
	encounter_id,
	encounter_type,
	patient_id,
	DATE(encounter_datetime),
	ENCOUNTER_LOCATION_NAME(encounter_id),
    date_created,
    username(creator)
FROM
	encounter
WHERE
	voided = 0
	AND encounter_type IN (@et_covid_admission, @et_covid_progress, @et_covid_discharge);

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

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_covid_encounters tc
INNER JOIN visit v ON v.visit_id = tc.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET tc.visit_location = l.location_name,
    tc.site = l.location_name;

-- COVID 19
UPDATE temp_covid_encounters SET covid19_diagnosis = OBS_VALUE_CODED_LIST(encounter_id, 'CIEL', '165793', 'en');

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
AND concept_id = CONCEPT_FROM_MAPPING('PIH', 'CLINICAL IMPRESSION DIAGNOSIS CONFIRMED')
AND obs_group_id IN (SELECT obs_id
FROM
  obs
WHERE
  voided = 0
AND concept_id = @c_pih_visit_diagnoses) AND encounter_id IN (SELECT encounter_id FROM temp_covid_encounters)
ORDER BY person_id;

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
AND concept_id = CONCEPT_FROM_MAPPING('PIH', 'Diagnosis order')
AND obs_group_id IN (SELECT
  obs_id
FROM
  obs
WHERE
  voided = 0
AND concept_id = @c_pih_visit_diagnoses) AND encounter_id IN (SELECT encounter_id FROM temp_covid_encounters)
ORDER BY person_id;

##### FINAL QUERY EXECUTION
SELECT
  zlemr(ce.patient_id),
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
LEFT JOIN
  temp_covid_diagnosis d ON ce.encounter_id = d.encounter_id
LEFT JOIN
temp_covid_diagnosis_confirmation dc ON d.obs_group_id = dc.obs_group_id AND d.encounter_id = dc.encounter_id
LEFT JOIN
temp_covid_diagnosis_order dor ON d.obs_group_id = dor.obs_group_id AND d.encounter_id = dor.encounter_id
ORDER BY ce.patient_id;
