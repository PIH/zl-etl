### This report is a row per encounter report.
### It returns dispositions recorded per encounter

set @partition = '${partitionNum}';

-- Delete temporary admission encounter table if exists
DROP TEMPORARY TABLE IF EXISTS temp_covid_dispositon;

-- create temporary tale temp_covid_dispositon
CREATE TEMPORARY TABLE temp_covid_dispositon
(
	encounter_id 			        INT PRIMARY KEY,
	encounter_type_id			INT,
	patient_id 				INT,
	encounter_date	 			DATE,
	encounter_type				VARCHAR(255),
	location				TEXT,
	site				VARCHAR(255),
	visit_id				INT,
	visit_location			VARCHAR(100),
    date_entered          DATETIME,
    user_entered          VARCHAR(50),
	disposition				VARCHAR(255),
	discharge_condition			VARCHAR(255),
		index_asc INT,
	index_desc INT
);

SET @et_covid_admission = encounter_type('COVID-19 Admission');
SET @et_covid_progress = encounter_type('COVID-19 Progress');
SET @et_covid_discharge = encounter_type('COVID-19 Discharge');

-- insert into temp_covid_dispositon
INSERT INTO temp_covid_dispositon
(
	encounter_id,
	encounter_type_id,
	patient_id,
	encounter_date,
	location,
	visit_id,
    date_entered,
    user_entered
)
SELECT
	e.encounter_id,
	e.encounter_type,
	e.patient_id,
	DATE(e.encounter_datetime),
	l.name,
	e.visit_id,
    e.date_created,
    IFNULL(u.username, u.system_id)
FROM
	encounter e
LEFT OUTER JOIN location l ON l.location_id = e.location_id
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE
	e.voided = 0
	AND e.encounter_type IN (@et_covid_admission, @et_covid_progress, @et_covid_discharge);

-- encounter type
UPDATE temp_covid_dispositon tc LEFT JOIN encounter_type et ON tc.encounter_type_id = et.encounter_type_id
SET encounter_type = et.name;

-- Delete test patients
DELETE FROM temp_covid_dispositon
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
INNER JOIN temp_covid_dispositon t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;
CREATE INDEX temp_obs_ec ON temp_obs(encounter_id, concept_id);

SET @c_ciel_159640 = concept_from_mapping('CIEL', '159640');
SET @c_pih_hum_disposition_categories = concept_from_mapping('PIH', 'Hum Disposition categories');

-- Disposition
UPDATE temp_covid_dispositon SET disposition = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_hum_disposition_categories, 'en');

-- Discharge conditions
UPDATE temp_covid_dispositon SET discharge_condition = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_159640, 'en');
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
UPDATE temp_covid_dispositon t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET t.site = l.site;

CREATE INDEX temp_covid_dispositon_vi ON temp_covid_dispositon(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_covid_dispositon t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET t.visit_location = l.location_name,
    t.site = l.location_name;

/*
-- index ascending
DROP TEMPORARY TABLE IF EXISTS temp_index_asc;
CREATE TEMPORARY TABLE temp_index_asc
(
			SELECT  
            patient_id,
			encounter_id,
			index_asc
FROM (SELECT  
             @r:= IF(@u = patient_id, @r + 1,1) index_asc,
             encounter_id,
             patient_id,
			 @u:= patient_id
            FROM temp_covid_dispositon,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY patient_id, encounter_id ASC
        ) index_ascending );
  
-- index descending
DROP TEMPORARY TABLE IF EXISTS temp_index_desc;
CREATE TEMPORARY TABLE temp_index_desc
(
			SELECT  
            patient_id,
			encounter_id,
			index_desc 
FROM (SELECT  
             @r:= IF(@u = patient_id, @r + 1,1) index_desc,
             encounter_id,
             patient_id,
			 @u:= patient_id
            FROM temp_covid_dispositon,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY patient_id, encounter_id DESC
        ) index_descending );
*/

-- EMR ids once per patient
DROP TEMPORARY TABLE IF EXISTS temp_covid_dispositon_emrids;
CREATE TEMPORARY TABLE temp_covid_dispositon_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_covid_dispositon_emrids (patient_id) SELECT DISTINCT patient_id FROM temp_covid_dispositon;
UPDATE temp_covid_dispositon_emrids SET emr_id = zlemr(patient_id);

SELECT
	ids.emr_id emr_id,
	concat(@partition,'-',tcd.encounter_id),
	encounter_type,
	location,
	site,
	concat(@partition,'-',tcd.visit_id) as visit_id,
	tcd.visit_location,
	encounter_date,
    date_entered,
    user_entered,
	disposition,
	discharge_condition,
	index_asc,
	index_desc
FROM temp_covid_dispositon tcd
inner join temp_covid_dispositon_emrids ids on ids.patient_id = tcd.patient_id
-- index ascending
-- LEFT JOIN temp_index_asc on tcd.encounter_id = temp_index_asc.encounter_id
-- index descending
-- LEFT JOIN temp_index_desc on tcd.encounter_id = temp_index_desc.encounter_id
ORDER BY tcd.patient_id, tcd.encounter_id, tcd.encounter_date ASC;
