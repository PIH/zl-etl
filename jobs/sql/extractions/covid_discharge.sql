#### This report returns a row per encounter for the
#### discharge encounter_type

## sql updates
SET sql_safe_updates = 0;
SET SESSION group_concat_max_len = 100000;
set @partition = '${partitionNum}';

-- Delete temporary covid encounter table if exists
DROP TEMPORARY TABLE IF EXISTS temp_covid_discharge;

-- create temporary tale temp_covid_encounters
CREATE TEMPORARY TABLE temp_covid_discharge
(
	encounter_id 			          	INT PRIMARY KEY,
	encounter_type_id			  	INT,
	patient_id 				  	INT,
	encounter_date	 			      	DATE,
	encounter_type				      	VARCHAR(255),
    date_entered          DATETIME,
    user_entered          VARCHAR(50),
	visit_id              INT,
	visit_location        VARCHAR(255),
	site              VARCHAR(255),
	location				        TEXT,
	oxygen_therapy				      	VARCHAR(11),
	non_inv_ventilation 	      			VARCHAR(11),
	vasopressors 				        VARCHAR(11),
	antibiotics					VARCHAR(11),
	other_intervention 		      		TEXT,
	icu						VARCHAR(11),
	amoxicillin 				        VARCHAR(11),
	doxycycline					VARCHAR(11),
	other_antibiotics			      	VARCHAR(11),
	other_antibiotics_specified 			TEXT,
	corticosteroids				      	VARCHAR(11),
	antifungal_agent 			      	VARCHAR(11),
	paracetamol					VARCHAR(11),
	other_medications			     	TEXT
);
SET @et_covid_discharge = ENCOUNTER_TYPE('COVID-19 Discharge');

-- insert into temp_covid_encounters
INSERT INTO temp_covid_discharge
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
	AND e.encounter_type = @et_covid_discharge;

UPDATE temp_covid_discharge tc LEFT JOIN encounter_type et ON tc.encounter_type_id = et.encounter_type_id
SET encounter_type = et.name;

--- Delet test patients
DELETE FROM temp_covid_discharge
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
UPDATE temp_covid_discharge tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
SET tc.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter's location (fallback for rows with no visit).
UPDATE temp_covid_discharge tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET tc.site = l.site;

CREATE INDEX temp_covid_discharge_vi ON temp_covid_discharge(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_covid_discharge tc
INNER JOIN visit v ON v.visit_id = tc.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET tc.visit_location = l.location_name,
    tc.site = l.location_name;

-- obs of these encounters, read once and indexed (P6)
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS
SELECT o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.value_datetime, o.value_text, o.comments, o.date_created
FROM obs o
INNER JOIN temp_covid_discharge t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;
CREATE INDEX temp_obs_ec ON temp_obs(encounter_id, concept_id);

-- as OBS_SINGLE_VALUE_CODED returns: the name of PIH YES when the answer exists
SET @yes_name = concept_name(concept_from_mapping('PIH','YES'), global_property_value('default_locale', 'en'));
SET @c_ciel_1065 = concept_from_mapping('CIEL', '1065');
SET @c_ciel_165264 = concept_from_mapping('CIEL', '165264');
SET @c_ciel_165644 = concept_from_mapping('CIEL', '165644');
SET @c_ciel_165864 = concept_from_mapping('CIEL', '165864');
SET @c_ciel_165926 = concept_from_mapping('CIEL', '165926');
SET @c_ciel_165945 = concept_from_mapping('CIEL', '165945');
SET @c_ciel_165948 = concept_from_mapping('CIEL', '165948');
SET @c_ciel_165991 = concept_from_mapping('CIEL', '165991');
SET @c_pih_12974 = concept_from_mapping('PIH', '12974');
SET @c_pih_918 = concept_from_mapping('PIH', '918');
SET @c_pih_amoxicillin = concept_from_mapping('PIH', 'AMOXICILLIN');
SET @c_pih_doxycycline = concept_from_mapping('PIH', 'DOXYCYCLINE');
SET @c_pih_medication_comments__text_ = concept_from_mapping('PIH', 'Medication comments (text)');
SET @c_pih_medication_orders = concept_from_mapping('PIH', 'MEDICATION ORDERS');
SET @c_pih_paracetamol = concept_from_mapping('PIH', 'Paracetamol');

## Therapy
-- oxygen therapy
UPDATE temp_covid_discharge SET oxygen_therapy = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165864, 'en');

-- non-invasive ventilation (BiPAP, CPAP)
UPDATE temp_covid_discharge SET non_inv_ventilation = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165945, 'en');

-- vasopressors
UPDATE temp_covid_discharge SET vasopressors = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165926, 'en');

-- antibiotics
UPDATE temp_covid_discharge SET antibiotics = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165991, 'en');

-- other interventions
UPDATE temp_covid_discharge SET other_intervention = obs_value_text_from_temp_using_concept_id(encounter_id, @c_ciel_165264);

-- ICU
UPDATE temp_covid_discharge t SET icu = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_ciel_165644 AND o.value_coded = @c_ciel_1065);

-- amoxicillin
UPDATE temp_covid_discharge t SET amoxicillin = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_pih_amoxicillin);

-- doxycycline
UPDATE temp_covid_discharge t SET doxycycline = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_pih_doxycycline);

-- other antibiotic
UPDATE temp_covid_discharge t SET other_antibiotics = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_pih_12974);

-- other antibiotic specify
UPDATE temp_covid_discharge SET other_antibiotics_specified = obs_comments_from_temp_using_concept_id(encounter_id, @c_pih_medication_orders, @c_pih_12974);

-- corticosteroids
UPDATE temp_covid_discharge t SET corticosteroids = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_ciel_165948);

-- antifungal agent
UPDATE temp_covid_discharge t SET antifungal_agent = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_pih_918);

-- paracetamol
UPDATE temp_covid_discharge t SET paracetamol = @yes_name
WHERE EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_medication_orders AND o.value_coded = @c_pih_paracetamol);

-- other meds
UPDATE temp_covid_discharge SET other_medications = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_medication_comments__text_);

-- EMR ids once per patient
DROP TEMPORARY TABLE IF EXISTS temp_covid_discharge_emrids;
CREATE TEMPORARY TABLE temp_covid_discharge_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_covid_discharge_emrids (patient_id) SELECT DISTINCT patient_id FROM temp_covid_discharge;
DROP TEMPORARY TABLE IF EXISTS temp_covid_discharge_identifiers;
CREATE TEMPORARY TABLE temp_covid_discharge_identifiers (patient_identifier_id INT PRIMARY KEY, patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME,
    INDEX (patient_id, preferred, date_created, patient_identifier_id));
INSERT INTO temp_covid_discharge_identifiers (patient_identifier_id, patient_id, identifier, preferred, date_created)
SELECT i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
INNER JOIN temp_covid_discharge_emrids t ON t.patient_id = i.patient_id
WHERE i.voided = 0;
-- as zlemr(): preferred first, then the latest created
UPDATE temp_covid_discharge_emrids t SET emr_id =
    (SELECT i.identifier FROM temp_covid_discharge_identifiers i WHERE i.patient_id = t.patient_id
     ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

### Final query
SELECT
      concat(@partition,'-',t.encounter_id),
      ids.emr_id,
      encounter_date,
      encounter_type,
      date_entered,
      user_entered,
      IF(visit_id IS NULL, NULL, concat(@partition,'-',visit_id)) visit_id,
      visit_location,
      site,
      location,
      oxygen_therapy,
      non_inv_ventilation,
      vasopressors,
      antibiotics,
      other_intervention,
      IF(icu like "%Yes%", 1, NULL)                 	icu,
      IF(amoxicillin like "%Yes%", 1, NULL)	 	amoxicillin,
      IF(doxycycline like "%Yes%", 1, NULL)		doxycycline,
      IF(other_antibiotics like "%Yes%", 1, NULL)	other_antibiotics,
      other_antibiotics_specified,
      IF(corticosteroids like "%Yes%", 1, NULL)		corticosteroids,
      IF(antifungal_agent like "%Yes%", 1, NULL)    	antifungal_agent,
      IF(paracetamol like "%Yes%", 1, NULL)		paracetamol,
      other_medications
from temp_covid_discharge t
inner join temp_covid_discharge_emrids ids on ids.patient_id = t.patient_id
order by t.patient_id;
