SELECT encounter_type_id  INTO @enc_type FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SELECT program_id  INTO @prog_id FROM program p WHERE uuid='5bdbf9f6-690c-11e8-adc0-fa7ae01bbebc';
SET @partition = '${partitionNum}';


DROP TEMPORARY TABLE IF EXISTS oncology_treatment_plan;
CREATE TEMPORARY TABLE oncology_treatment_plan (
patient_id int,
emr_id varchar(50),
encounter_id int,
visit_id int,
location_id int,
visit_location varchar(255),
encounter_datetime datetime,
encounter_location varchar(100),
site varchar(255),
date_entered date,
user_entered varchar(30),
encounter_provider varchar(30),
date_enrolled date,
treatment_intent varchar(30),
cancer_stage varchar(30),
plan_details text);

INSERT INTO oncology_treatment_plan(patient_id, emr_id,encounter_id,visit_id,encounter_datetime,location_id,date_entered,user_entered,encounter_provider)
SELECT
patient_id,
zlemr(patient_id),
encounter_id,
visit_id ,
encounter_datetime ,
location_id,
date_created,
encounter_creator(encounter_id),
provider(encounter_id)
FROM encounter e
WHERE encounter_type = @enc_type
AND voided = 0;

create index oncology_treatment_plan_li on oncology_treatment_plan(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update oncology_treatment_plan t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;


SET @cancer_stage = concept_from_mapping('PIH','10373');
SET @plan_details = concept_from_mapping('PIH','2881');

-- each question's latest entered obs in the encounter (highest obs_id), so each UPDATE below matches one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_onc_plan_obs;
CREATE TEMPORARY TABLE temp_onc_plan_obs (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
SELECT o.encounter_id, o.concept_id, max(o.obs_id) AS obs_id
FROM obs o
INNER JOIN oncology_treatment_plan oi ON o.encounter_id =oi.encounter_id
WHERE o.concept_id in (@cancer_stage, @plan_details)
AND o.voided =0
GROUP BY o.encounter_id, o.concept_id;

-- Cancer Stage
UPDATE oncology_treatment_plan oi INNER JOIN temp_onc_plan_obs l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @cancer_stage
INNER JOIN obs o ON o.obs_id = l.obs_id
SET cancer_stage= value_coded_name(o.obs_id,'en');


-- plan_details
UPDATE oncology_treatment_plan oi INNER JOIN temp_onc_plan_obs l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @plan_details
INNER JOIN obs o ON o.obs_id = l.obs_id
SET plan_details= o.value_text;

DROP TEMPORARY TABLE IF EXISTS p_date_enrolled;
CREATE TEMPORARY TABLE p_date_enrolled
SELECT max(date_enrolled) date_enrolled, patient_id
FROM patient_program pp 
WHERE program_id = @prog_id
AND date_completed IS NULL 
AND voided = 0
GROUP BY patient_id;

UPDATE oncology_treatment_plan oi INNER JOIN p_date_enrolled pd 
ON pd.patient_id =oi.patient_id
SET oi.date_enrolled= pd.date_enrolled;

UPDATE oncology_treatment_plan SET treatment_intent=currentProgramState(patientProgramId(patient_id, @prog_id, date_enrolled),5 ,'en');

create index oncology_treatment_plan_vi on oncology_treatment_plan(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update oncology_treatment_plan t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
encounter_datetime,
encounter_location,
site,
date_entered,
user_entered,
encounter_provider,
treatment_intent,
cancer_stage ,
plan_details
FROM oncology_treatment_plan;
