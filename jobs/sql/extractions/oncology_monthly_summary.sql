-- Start ---------------------
SELECT encounter_type_id  INTO @trt_enc_type FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SELECT encounter_type_id  INTO @intake_enc_type FROM encounter_type et WHERE uuid='a936ae01-6d10-455d-befc-b2d1828dad04';
SELECT program_id  INTO @prog_id FROM program p WHERE uuid='5bdbf9f6-690c-11e8-adc0-fa7ae01bbebc';
SET @date:=CURRENT_DATE() ;
SET @partition = '${partitionNum}';


DROP TEMPORARY TABLE IF EXISTS oncology_monthly_summary;
CREATE TEMPORARY TABLE oncology_monthly_summary (
patient_id int,
patient_program_id int,
emr_id varchar(50),
enrollment_date date,
enrollment_location varchar(100),
program_completion_date date,
program_outcome varchar(50),
latest_stage varchar(100),
-- status (based on 1/3 month threshold logic)
latest_intake_date date,
latest_treatment_plan_date date,
latest_chemotherapy_date date,
latest_consult_note varchar(100),
latest_oncology_program_status varchar(100),
latest_oncology_treatment_status varchar(100)
);

INSERT INTO oncology_monthly_summary(patient_id,patient_program_id,emr_id,enrollment_date,enrollment_location,program_completion_date,program_outcome)
SELECT 
pp.patient_id,
pp.patient_program_id,
null emr_id,
pp.date_enrolled enrollment_date,
null enrollment_location,
pp.date_completed program_completion_date,
concept_name(outcome_concept_id,'en') program_outcome
FROM patient_program pp 
WHERE  -- pp.patient_id = 267645 AND 
pp.program_id = @prog_id
AND pp.voided = 0
;

CREATE INDEX oncology_monthly_summary_pi ON oncology_monthly_summary(patient_id);

-- emr_id and enrollment location (as initialProgramLocation: location of the first enrollment), once per patient
DROP TEMPORARY TABLE IF EXISTS temp_onc_patients;
CREATE TEMPORARY TABLE temp_onc_patients (patient_id int PRIMARY KEY, emr_id varchar(50), enrollment_location varchar(255));
INSERT INTO temp_onc_patients(patient_id) SELECT DISTINCT patient_id FROM oncology_monthly_summary;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
DROP TEMPORARY TABLE IF EXISTS temp_onc_patients_candidates;
CREATE TEMPORARY TABLE temp_onc_patients_candidates (INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM temp_onc_patients t
INNER JOIN patient_identifier i ON i.patient_id = t.patient_id AND i.voided = 0
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND pit.name = 'ZL EMR ID';
UPDATE temp_onc_patients t SET emr_id = (SELECT c.identifier FROM temp_onc_patients_candidates c WHERE c.patient_id = t.patient_id
                           ORDER BY c.preferred DESC, c.date_created DESC, c.patient_identifier_id DESC LIMIT 1);

DROP TEMPORARY TABLE IF EXISTS temp_onc_enrollments;
CREATE TEMPORARY TABLE temp_onc_enrollments
SELECT pp.patient_id, pp.date_enrolled, IFNULL(pp.date_completed,'9999-12-31') date_completed_sort, pp.patient_program_id, l.name location_name
FROM patient_program pp
LEFT OUTER JOIN location l ON l.location_id = pp.location_id
WHERE pp.program_id = @prog_id
AND pp.voided = 0;
CREATE INDEX temp_onc_enrollments_pi ON temp_onc_enrollments(patient_id, date_enrolled, date_completed_sort, patient_program_id);

UPDATE temp_onc_patients t SET enrollment_location = (
    SELECT e.location_name FROM temp_onc_enrollments e WHERE e.patient_id = t.patient_id
    ORDER BY e.date_enrolled ASC, e.date_completed_sort ASC, e.patient_program_id ASC LIMIT 1);

UPDATE oncology_monthly_summary t INNER JOIN temp_onc_patients p ON p.patient_id = t.patient_id
SET t.emr_id = p.emr_id, t.enrollment_location = p.enrollment_location;

-- latest_intake_date
UPDATE oncology_monthly_summary src INNER JOIN (
SELECT patient_id, max(encounter_datetime) encounter_datetime
FROM encounter e 
WHERE encounter_type = @intake_enc_type
AND voided = 0
GROUP BY patient_id ) tgt
ON src.patient_id=tgt.patient_id
SET src.latest_intake_date=CAST(tgt.encounter_datetime AS date);

-- latest_treatment_plan_date
UPDATE oncology_monthly_summary src INNER JOIN (
SELECT patient_id, max(encounter_datetime) encounter_datetime
FROM encounter e 
WHERE encounter_type = @trt_enc_type
AND voided = 0
GROUP BY patient_id ) tgt
ON src.patient_id=tgt.patient_id
SET src.latest_treatment_plan_date=CAST(tgt.encounter_datetime AS date);

DROP TEMPORARY TABLE IF EXISTS ltst_prog_stats;
CREATE TEMPORARY TABLE ltst_prog_stats
SELECT 
pp.patient_id,max(pp.patient_program_id) patient_program_id
FROM patient_program pp 
WHERE pp.program_id = @prog_id
AND pp.voided = 0
GROUP BY patient_id;
CREATE INDEX ltst_prog_stats_idx ON ltst_prog_stats(patient_program_id);

DROP TEMPORARY TABLE IF EXISTS ltst_trt_enc;
CREATE TEMPORARY TABLE ltst_trt_enc
SELECT 
patient_id,max(encounter_id) encounter_id
FROM encounter e 
WHERE encounter_type = @trt_enc_type
AND voided = 0
GROUP BY patient_id;
CREATE INDEX ltst_trt_enc_idx ON ltst_trt_enc(encounter_id);

DROP TEMPORARY TABLE IF EXISTS ltst_int_enc;
CREATE TEMPORARY TABLE ltst_int_enc
SELECT 
patient_id,max(encounter_id) encounter_id
FROM encounter e 
WHERE encounter_type = @intake_enc_type
AND voided = 0
GROUP BY patient_id;
CREATE INDEX ltst_int_enc_idx ON ltst_int_enc(encounter_id);

-- Program Status
-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @status_11582 = concept_from_mapping('PIH','11582');
SET @status_11583 = concept_from_mapping('PIH','11583');
SET @status_1345 = concept_from_mapping('PIH','1345');
SET @status_2224 = concept_from_mapping('PIH','2224');
-- Treatment Status
SET @treatment_10364 = concept_from_mapping('PIH','10364');
SET @treatment_10359 = concept_from_mapping('PIH','10359');

-- states of each patient's latest enrollment, read once
DROP TEMPORARY TABLE IF EXISTS temp_onc_states;
CREATE TEMPORARY TABLE temp_onc_states
SELECT pp.patient_id, cast(ps.start_date AS date) start_date, ps.patient_state_id, pws.concept_id
FROM ltst_prog_stats l
INNER JOIN patient_program pp ON pp.patient_program_id = l.patient_program_id
INNER JOIN patient_state ps ON pp.patient_program_id =ps.patient_program_id 
INNER JOIN program_workflow_state pws ON pws.program_workflow_state_id =ps.state 
WHERE pp.program_id = @prog_id
AND pp.voided = 0
AND ps.voided = 0
AND pws.concept_id IN (@status_11582, @status_11583, @status_1345, @status_2224, @treatment_10364, @treatment_10359);
CREATE INDEX temp_onc_states_pi ON temp_onc_states(patient_id, start_date, patient_state_id);

UPDATE oncology_monthly_summary tgt
SET latest_oncology_program_status = (
SELECT concept_name(s.concept_id ,'en')
FROM temp_onc_states s
WHERE s.patient_id = tgt.patient_id
AND s.concept_id IN (@status_11582, @status_11583, @status_1345, @status_2224)
ORDER BY s.start_date DESC, s.patient_state_id DESC
LIMIT 1 );

UPDATE oncology_monthly_summary tgt
SET latest_oncology_treatment_status = (
SELECT concept_name(s.concept_id ,'en')
FROM temp_onc_states s
WHERE s.patient_id = tgt.patient_id
AND s.concept_id IN (@treatment_10364, @treatment_10359)
ORDER BY s.start_date DESC, s.patient_state_id DESC
LIMIT 1 );

-- Latest Stage: latest entered stage obs of the latest treatment plan encounter
set @c_pih_10373 = concept_from_mapping('PIH','10373');
UPDATE oncology_monthly_summary tgt
INNER JOIN (SELECT o.person_id, max(o.obs_id) obs_id
            FROM ltst_trt_enc l INNER JOIN obs o ON o.encounter_id = l.encounter_id
            WHERE o.concept_id = @c_pih_10373 AND o.voided = 0
            GROUP BY o.person_id) x ON x.person_id = tgt.patient_id
INNER JOIN obs o ON o.obs_id = x.obs_id
SET tgt.latest_stage = concept_name(o.value_coded, @locale);

-- Latest Consult Note: latest entered note of the latest intake encounter
set @c_pih_10578 = concept_from_mapping('PIH','10578');
UPDATE oncology_monthly_summary tgt
INNER JOIN (SELECT o.person_id, max(o.obs_id) obs_id
            FROM ltst_int_enc l INNER JOIN obs o ON o.encounter_id = l.encounter_id
            WHERE o.concept_id = @c_pih_10578 AND o.voided = 0
            GROUP BY o.person_id) x ON x.person_id = tgt.patient_id
INNER JOIN obs o ON o.obs_id = x.obs_id
SET tgt.latest_consult_note = o.value_text;

SELECT 
DATE_SUB(@date, INTERVAL DAYOFMONTH(@date)-1 DAY) report_month,
emr_id ,
enrollment_date ,
enrollment_location ,
program_completion_date ,
program_outcome ,
latest_stage,
latest_intake_date ,
latest_treatment_plan_date ,
latest_chemotherapy_date ,
latest_consult_note ,
latest_oncology_program_status ,
latest_oncology_treatment_status
FROM oncology_monthly_summary;