-- -------- Start of the script #######
SELECT encounter_type_id  INTO @enc_type FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SELECT program_id  INTO @prog_id FROM program p WHERE uuid='5bdbf9f6-690c-11e8-adc0-fa7ae01bbebc';
SET @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS oncology_program;
CREATE TEMPORARY TABLE oncology_program (
patient_id int,
patient_program_id int,
emr_id varchar(50),
status_start_date date,
status_end_date date,
status_type varchar(50),
status varchar(50)
);

INSERT INTO oncology_program(patient_id,patient_program_id,emr_id,status_start_date,status_end_date,status_type,status)
SELECT 
pp.patient_id,
pp.patient_program_id,
null emr_id,
CAST(date_enrolled AS date) status_start_date,
CAST(date_completed AS date) status_end_date,
'enrollment_status' status_type,
'enrolled' status
FROM patient_program pp 
WHERE  pp.program_id = @prog_id
AND pp.voided = 0
;

INSERT INTO oncology_program(patient_id,patient_program_id,emr_id,status_start_date,status_end_date,status_type,status)
SELECT 
pp.patient_id,
pp.patient_program_id,
null emr_id,
CAST(date_completed AS date) status_start_date,
CAST(date_completed AS date) status_end_date,
'outcome' status_type,
concept_name(outcome_concept_id,'en') status
FROM patient_program pp 
WHERE  pp.program_id = @prog_id
AND pp.voided = 0
;


-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @status_11582 = concept_from_mapping('PIH','11582');
SET @status_11583 = concept_from_mapping('PIH','11583');
SET @status_1345 = concept_from_mapping('PIH','1345');
SET @status_2224 = concept_from_mapping('PIH','2224');
INSERT INTO oncology_program(patient_id,patient_program_id,emr_id,status_start_date,status_end_date,status_type,status)
SELECT 
pp.patient_id,
pp.patient_program_id,
null emr_id,
cast(ps.start_date AS date) program_status_start_date,
cast(ps.end_date AS date) program_status_end_date,
'program_status' status_type,
concept_name(pws.concept_id ,'en') program_status
FROM patient_program pp 
LEFT OUTER JOIN patient_state ps ON pp.patient_program_id =ps.patient_program_id 
LEFT OUTER JOIN program_workflow_state pws ON pws.program_workflow_state_id =ps.state 
WHERE pp.program_id = @prog_id
AND pp.voided = 0
AND ps.voided = 0
AND pws.concept_id IN (@status_11582, @status_11583, @status_1345, @status_2224);


SET @treatment_10364 = concept_from_mapping('PIH','10364');
SET @treatment_10359 = concept_from_mapping('PIH','10359');
INSERT INTO oncology_program(patient_id,patient_program_id,emr_id,status_start_date,status_end_date,status_type,status)
SELECT 
pp.patient_id,
pp.patient_program_id,
null emr_id,
cast(ps.start_date AS date) treatment_status_start_date,
cast(ps.end_date AS date) treatment_status_end_date,
'treatment_status' status_type,
concept_name(pws.concept_id ,'en') treatment_status
FROM patient_program pp 
LEFT OUTER JOIN patient_state ps ON pp.patient_program_id =ps.patient_program_id 
LEFT OUTER JOIN program_workflow_state pws ON pws.program_workflow_state_id =ps.state 
WHERE pp.program_id = @prog_id
AND pp.voided = 0
AND ps.voided = 0
AND pws.concept_id IN (@treatment_10364, @treatment_10359);

-- emr_id, once per patient
DROP TEMPORARY TABLE IF EXISTS temp_emrids;
CREATE TEMPORARY TABLE temp_emrids (patient_id int PRIMARY KEY, emr_id varchar(50));
INSERT INTO temp_emrids(patient_id) SELECT DISTINCT patient_id FROM oncology_program;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
DROP TEMPORARY TABLE IF EXISTS temp_emrids_candidates;
CREATE TEMPORARY TABLE temp_emrids_candidates (INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM temp_emrids t
INNER JOIN patient_identifier i ON i.patient_id = t.patient_id AND i.voided = 0
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND pit.name = 'ZL EMR ID';
UPDATE temp_emrids t SET emr_id = (SELECT c.identifier FROM temp_emrids_candidates c WHERE c.patient_id = t.patient_id
                           ORDER BY c.preferred DESC, c.date_created DESC, c.patient_identifier_id DESC LIMIT 1);
CREATE INDEX oncology_program_pi ON oncology_program(patient_id);
UPDATE oncology_program t INNER JOIN temp_emrids i ON i.patient_id = t.patient_id SET t.emr_id = i.emr_id;

SELECT 
DISTINCT 
emr_id,
status_start_date,
status_end_date,
status_type,
status
FROM oncology_program 
ORDER BY emr_id, status_start_date asc;
