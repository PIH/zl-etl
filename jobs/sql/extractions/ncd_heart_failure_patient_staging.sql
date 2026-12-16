SET @isolated_right_heart_failure = CONCEPT_FROM_MAPPING('PIH', 4000);
SET @congestive_heart_failure_exacerbation = CONCEPT_FROM_MAPPING('PIH', 9444);
SET @left_heart_failure = CONCEPT_FROM_MAPPING('PIH', 12645);
SET @heart_failure = CONCEPT_FROM_MAPPING('PIH', 3468);
SET @rheumatic_heart_disease = CONCEPT_FROM_MAPPING('PIH', 221);
SET @c_pih_3064 = CONCEPT_FROM_MAPPING('PIH', 3064); -- diagnosis
SET @c_pih_10529 = CONCEPT_FROM_MAPPING('PIH', 10529); -- NCD type on the NCD forms
SET @ncd_initial_consult = (SELECT encounter_type_id FROM encounter_type e WHERE e.name="NCD Initial Consult" AND retired = 0);
SET @ncd_followup_consult = (SELECT encounter_type_id FROM encounter_type e WHERE e.name="NCD Followup Consult" AND retired = 0);
SET @ncd_program = (SELECT program_id FROM program p WHERE p.name = "NCD");
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

DROP TEMPORARY TABLE IF EXISTS temp_ncd_heart_failure_stage;
CREATE TEMPORARY TABLE temp_ncd_heart_failure_stage (
patient_id INT,
encounter_id INT,
obs_datetime datetime,
value_coded INT
);

INSERT INTO temp_ncd_heart_failure_stage (
patient_id,
encounter_id,
obs_datetime,
value_coded
)
SELECT 
person_id,
encounter_id,
obs_datetime,
value_coded 
FROM obs o 
WHERE concept_id IN (@c_pih_3064, @c_pih_10529) AND 
value_coded IN (
@isolated_right_heart_failure, 
@congestive_heart_failure_exacerbation, 
@left_heart_failure, 
@heart_failure,
@rheumatic_heart_disease
)
AND o.voided = 0;

CREATE INDEX temp_ncd_heart_failure_stage_patientid ON temp_ncd_heart_failure_stage(patient_id);
CREATE INDEX temp_ncd_heart_failure_stage_encounterid ON temp_ncd_heart_failure_stage(encounter_id);
CREATE INDEX temp_ncd_heart_failure_stage_valuecoded ON temp_ncd_heart_failure_stage(value_coded);

DROP TEMPORARY TABLE IF EXISTS temp_ncd_heart_failure;
CREATE TEMPORARY TABLE temp_ncd_heart_failure (
patient_id INT,
emr_id VARCHAR(50),
health_center VARCHAR(255),
site VARCHAR(255),
encounter_id INT,
encounter_type_id INT,
encounter_type_name VARCHAR(100),
latest_encounter_type_name VARCHAR(100),
obs_id INT,
obs_datetime DATETIME,
date_created DATETIME,
value_coded INT,
hf_diagnosis_date DATETIME,
ncd_enrolled BOOLEAN,
hf_ncd BOOLEAN,
hf_broad BOOLEAN,
hf_left BOOLEAN,
hf_isolated_right BOOLEAN,
hf_congestive BOOLEAN,
hf_rheumatic BOOLEAN,
last_visit_date DATE,
deceased BOOLEAN
);

INSERT INTO temp_ncd_heart_failure (
patient_id
)
SELECT 
DISTINCT(patient_id)
FROM temp_ncd_heart_failure_stage; 

-- candidate identifiers, picked per patient in patient_identifier()'s order
DROP TEMPORARY TABLE IF EXISTS temp_ncd_hf_pids;
CREATE TEMPORARY TABLE temp_ncd_hf_pids
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
WHERE i.voided = 0
AND i.identifier_type IN (SELECT patient_identifier_type_id FROM patient_identifier_type WHERE name = 'ZL EMR ID' OR uuid = 'ZL EMR ID')
AND i.patient_id IN (SELECT patient_id FROM temp_ncd_heart_failure_stage);
CREATE INDEX temp_ncd_hf_pids_pi ON temp_ncd_hf_pids(patient_id);
UPDATE temp_ncd_heart_failure t SET t.emr_id = (SELECT i.identifier FROM temp_ncd_hf_pids i WHERE i.patient_id = t.patient_id
    ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);


-- index
CREATE INDEX temp_ncd_heart_failure_patientid ON temp_ncd_heart_failure(patient_id);
CREATE INDEX temp_ncd_heart_failure_encounterid ON temp_ncd_heart_failure(encounter_id);
CREATE INDEX temp_ncd_heart_failure_encountertypeid ON temp_ncd_heart_failure(encounter_type_id);

# Patient diagnosed with "broad category" heart failure	
drop temporary table if exists temp_hf_broad;
create temporary table temp_hf_broad as 
select patient_id from temp_ncd_heart_failure_stage where value_coded = @heart_failure group by patient_id;
  
UPDATE temp_ncd_heart_failure t join temp_hf_broad tt on t.patient_id = tt.patient_id 
SET hf_broad = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_broad = 0 WHERE t.hf_broad IS NULL;

# Patient diagnosed with left heart failure
drop temporary table if exists temp_hf_left;
create temporary table temp_hf_left as 
select patient_id from temp_ncd_heart_failure_stage where value_coded = @left_heart_failure group by patient_id;
  
UPDATE temp_ncd_heart_failure t join temp_hf_left tt on t.patient_id = tt.patient_id 
SET hf_left = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_left = 0 WHERE t.hf_left IS NULL;

# Patient diagnosed with isolated right heart failure
drop temporary table if exists temp_hf_isolated_right;
create temporary table temp_hf_isolated_right as 
select patient_id from temp_ncd_heart_failure_stage where value_coded = @isolated_right_heart_failure group by patient_id;
  
UPDATE temp_ncd_heart_failure t join temp_hf_isolated_right tt on t.patient_id = tt.patient_id 
SET hf_isolated_right = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_isolated_right = 0 WHERE t.hf_isolated_right IS NULL;
	
# Patient diagnosed with congestive heart failure exacerbation
drop temporary table if exists temp_hf_congestive;
create temporary table temp_hf_congestive as 
select patient_id from temp_ncd_heart_failure_stage where value_coded = @congestive_heart_failure_exacerbation group by patient_id;
  
UPDATE temp_ncd_heart_failure t join temp_hf_congestive tt on t.patient_id = tt.patient_id 
SET hf_congestive = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_congestive = 0 WHERE t.hf_congestive IS NULL;

# Patient diagnosed with rheumatic heart failure
drop temporary table if exists temp_hf_rheumatic;
create temporary table temp_hf_rheumatic as 
select patient_id from temp_ncd_heart_failure_stage where value_coded = @rheumatic_heart_disease group by patient_id;
  
UPDATE temp_ncd_heart_failure t join temp_hf_rheumatic tt on t.patient_id = tt.patient_id 
SET hf_rheumatic = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_rheumatic = 0 WHERE t.hf_rheumatic IS NULL;

# hf_diagnosis_date
UPDATE temp_ncd_heart_failure t  
SET hf_diagnosis_date = (select min(obs_datetime) from temp_ncd_heart_failure_stage tt where t.patient_id = tt.patient_id group by tt.patient_id);

# Patient diagnosed with heart failure in NCD form
DROP TEMPORARY TABLE IF EXISTS temp_ncd_heart_failure_ncd_enc;
CREATE TEMPORARY TABLE temp_ncd_heart_failure_ncd_enc AS
SELECT patient_id FROM temp_ncd_heart_failure_stage WHERE encounter_id in (select encounter_id from encounter where encounter_type IN (@ncd_initial_consult, @ncd_followup_consult) and voided = 0)
group by patient_id;
UPDATE temp_ncd_heart_failure t JOIN temp_ncd_heart_failure_ncd_enc tt
ON t.patient_id = tt.patient_id
SET t.hf_ncd = 1;

UPDATE temp_ncd_heart_failure t
SET t.hf_ncd = 0 WHERE t.hf_ncd IS NULL;


# Date of last visit
DROP TEMPORARY TABLE IF EXISTS temp_ncd_heart_failure_last_visit_date;
CREATE TEMPORARY TABLE temp_ncd_heart_failure_last_visit_date
(
patient_id INT, 
last_enc_date DATETIME
);
INSERT INTO temp_ncd_heart_failure_last_visit_date
(patient_id, 
last_enc_date)

SELECT patient_id, MAX(encounter_datetime) last_enc_date FROM encounter WHERE voided = 0 AND patient_id IN (SELECT patient_id FROM temp_ncd_heart_failure) GROUP BY patient_id;
UPDATE temp_ncd_heart_failure t JOIN temp_ncd_heart_failure_last_visit_date tt ON t.patient_id = tt.patient_id
SET last_visit_date = DATE(tt.last_enc_date);

# Is the patient deceased?	
UPDATE temp_ncd_heart_failure t INNER JOIN person p ON t.patient_id = p.person_id AND p.voided = 0
SET t.deceased = dead;

# Patient enrolled in NCD program?
DROP TEMPORARY TABLE IF EXISTS temp_ncd_heart_failure_ncd_program;
CREATE TEMPORARY TABLE temp_ncd_heart_failure_ncd_program AS
SELECT patient_id FROM patient_program WHERE date_completed IS NULL AND patient_id IN (SELECT patient_id FROM temp_ncd_heart_failure) AND program_id = @ncd_program AND voided = 0;
UPDATE temp_ncd_heart_failure t JOIN temp_ncd_heart_failure_ncd_program tt
ON t.patient_id = tt.patient_id
SET t.ncd_enrolled = 1;

UPDATE temp_ncd_heart_failure t
SET t.ncd_enrolled = 0 WHERE t.ncd_enrolled IS NULL;

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- The health center values are copied first, so the location join only compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_ncd_hf_health_center;
create temporary table temp_ncd_hf_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id from person_attribute
    where voided = 0
    and person_attribute_type_id = @healthCenterAttr
    group by person_id) lpa -- the latest attribute (P10)
inner join person_attribute pa on pa.person_attribute_id = lpa.person_attribute_id;

update temp_ncd_heart_failure t
inner join temp_ncd_hf_health_center h on h.person_id = t.patient_id
inner join location l on l.location_id = h.value
set t.health_center = l.name,
    t.site = l.name;

# final query
SELECT
emr_id,
if(p.voided = 0, p.gender, null) as 'sex',
p.birthdate as 'birthdate',
DATE(hf_diagnosis_date) as 'hf_diagnosis_date',
ncd_enrolled,
hf_ncd,
hf_broad,
hf_left,
hf_isolated_right,
hf_congestive,
hf_rheumatic,
last_visit_date,
deceased,
health_center,
site
FROM temp_ncd_heart_failure t
LEFT OUTER JOIN person p ON p.person_id = t.patient_id
order by t.patient_id;
