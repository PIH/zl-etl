SET sql_safe_updates = 0;
SET @partition = '${partitionNum}';

SET @obgyn_encounter = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'd83e98fd-dc7b-420f-aa3f-36f648b4483d');
SET @visit_diagnosis_concept_id = CONCEPT_FROM_MAPPING('PIH', 'Visit Diagnoses');
SET @diagnosis_order = CONCEPT_FROM_MAPPING('PIH', 'Diagnosis order');
SET @primary_diagnosis = CONCEPT_FROM_MAPPING('PIH', 'primary');
SET @secondary_diagnosis = CONCEPT_FROM_MAPPING('PIH', 'secondary');
SET @diagnosis = CONCEPT_FROM_MAPPING('PIH', 'DIAGNOSIS');
set @mch_program = (select program_id from program where uuid = '41a2715e-8a14-11e8-9a94-a6cf71072f73');

DROP TEMPORARY TABLE IF EXISTS temp_obgyn_visit;
CREATE TEMPORARY TABLE temp_obgyn_visit
(
 patient_id                       INT,          
 encounter_id                     INT,          
 emr_id                           VARCHAR(50),  
 mch_program_id                   INT(11),
 visit_date                       DATE,         
 encounter_location               VARCHAR(100),
 visit_id                         INT(11),
 visit_location                   VARCHAR(255),
 site                         VARCHAR(255),
 age_at_visit                     DOUBLE,       
 date_entered                     DATETIME,     
 user_entered                     VARCHAR(50),  
 consultation_type                VARCHAR       (30),  
 consultation_type_fp             VARCHAR(30),  
 pregnant                         BIT,          
 breastfeeding                    VARCHAR(5),   
 pregnant_lmp                     DATE,         
 pregnant_edd                     DATE,         
 next_visit_date                  DATE,         
 triage_level                     VARCHAR(11),  
 referral_type                    VARCHAR(255), 
 referral_type_other              VARCHAR(255),
 referred_from_facility           VARCHAR(100),
 implant_inserted                 BIT,          
 IUD_inserted                     BIT,          
 tubal_ligation_completed         BIT,          
 abortion_completed               BIT,          
 reason_for_visit                 VARCHAR(255), 
 visit_type                       VARCHAR(255), 
 referring_service                VARCHAR(255), 
 other_service                    VARCHAR(255), 
 triage_color                     VARCHAR(255), 
 bcg_1                            DATE,         
 polio_0                          DATE,         
 polio_1                          DATE,         
 polio_2                          DATE,         
 polio_3                          DATE,         
 polio_booster_1                  DATE,         
 polio_booster_2                  DATE,         
 pentavalent_1                    DATE,         
 pentavalent_2                    DATE,         
 pentavalent_3                    DATE,         
 rotavirus_1                      DATE,         
 rotavirus_2                      DATE,         
 mmr_1                            DATE,         
 tetanus_0                        DATE,         
 tetanus_1                        DATE,         
 tetanus_2                        DATE,         
 tetanus_3                        DATE,         
 tetanus_booster_1                DATE,         
 tetanus_booster_2                DATE,         
 gyno_exam                        BIT,          
 wh_exam                          BIT,          
 via                              VARCHAR(255), 
 pap_test_performed               BIT,          
 previous_history                 TEXT,         
 cervical_cancer_screening_date   DATE,         
 cervical_cancer_screening_result BIT,          
 risk_factors                     TEXT,         
 risk_factors_other               TEXT,         
 examining_doctor                 VARCHAR(100), 
 hiv_test_admin                   BIT,          
 hiv_test_date                    DATE,         
 hiv_test_result                  VARCHAR(255), 
 received_post_test_counseling    VARCHAR(255), 
 post_test_counseling_date        DATE,         
 medication_order                 TEXT,         
 primary_diagnosis                TEXT,         
 secondary_diagnosis              TEXT,         
 diagnosis_non_coded              TEXT,         
 procedures                       TEXT,         
 procedures_other                 TEXT,         
 family_planning_group            INT(11),      
 family_planning_use              VARCHAR(5),         
 family_planning_patient_type     VARCHAR(255),       
 family_planning_method           VARCHAR(255),       
 fp_counseling_received           VARCHAR(255), 
 fp_start_date                    DATETIME,     
 fp_end_date                      DATETIME,           
 implant_date                     DATETIME,     
 condoms_provided                 VARCHAR(5),
 number_of_condoms                INT,
 location_of_delivery             VARCHAR(255), 
 delivery_datetime                DATETIME,     
 chlamydia                        BIT,          
 gonorrhea                        BIT,          
 genital_herpes                   BIT,          
 hep_b                            BIT,          
 hpv                              BIT,          
 trichomoniasis                   BIT,          
 bacterial_vaginosis              BIT,          
 syphilis_treatment_status        varchar(255), 
 sti_treatment                    BIT,          
 other_sti                        text,         
 index_patient_asc                INT,          
 index_patient_desc               INT,          
 index_type_asc                   INT,          
 index_type_desc                  INT           
);


INSERT INTO temp_obgyn_visit(patient_id, encounter_id, visit_date, encounter_location, date_entered)
SELECT DISTINCT e.patient_id, e.encounter_id, DATE(e.encounter_datetime), l.name, e.date_created 
FROM encounter e
LEFT OUTER JOIN location l ON l.location_id = e.location_id
INNER JOIN obs o ON o.encounter_id = e.encounter_id AND o.voided = 0 -- ensure that only rows with obs are included
WHERE e.voided = 0 AND encounter_type = @obgyn_encounter;

CREATE INDEX temp_obgyn_visit_patient_id ON temp_obgyn_visit (patient_id);
CREATE INDEX temp_obgyn_visit_encounter_id ON temp_obgyn_visit (encounter_id);

-- examining_doctor: as provider() picks it, the first non-voided encounter provider (by encounter_provider_id) that has a
-- non-voided name, named by that person's first non-voided name (lowest person_name_id); grouped once
drop temporary table if exists temp_obgyn_visit_providers;
create temporary table temp_obgyn_visit_providers (encounter_id int primary key, encounter_provider_id int, person_id int, person_name_id int);
insert into temp_obgyn_visit_providers (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select distinct encounter_id as encounter_id from temp_obgyn_visit) t on t.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_obgyn_visit_providers p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
set p.person_id = pv.person_id;

drop temporary table if exists temp_obgyn_visit_providers_name;
create temporary table temp_obgyn_visit_providers_name (person_id int primary key, person_name_id int);
insert into temp_obgyn_visit_providers_name (person_id, person_name_id)
select pn.person_id, min(pn.person_name_id)
from person_name pn
inner join (select distinct person_id from temp_obgyn_visit_providers) p on p.person_id = pn.person_id
where pn.voided = 0
group by pn.person_id;

update temp_obgyn_visit x
inner join temp_obgyn_visit_providers p on p.encounter_id = x.encounter_id
inner join temp_obgyn_visit_providers_name n on n.person_id = p.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set x.examining_doctor = concat(pn.given_name, ' ', pn.family_name);

DELETE FROM temp_obgyn_visit 
WHERE
    patient_id IN (SELECT 
        a.person_id
    FROM
        person_attribute a
            JOIN
        person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
            AND a.value = 'true'
            AND t.name = 'Test Patient');

DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs 
SELECT o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments 
FROM obs o
INNER JOIN temp_obgyn_visit t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;

CREATE INDEX temp_obs_concept_id ON temp_obs(concept_id);
CREATE INDEX temp_obs_ei ON temp_obs(encounter_id);
CREATE INDEX temp_obs_oi ON temp_obs(obs_id);

-- latest entered obs (highest obs_id) per encounter and question, and per encounter, question and answer,
-- so the UPDATEs below match one obs (a temporary table can't be read twice in one query)
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest;
CREATE TEMPORARY TABLE temp_obs_latest (encounter_id INT, concept_id INT, obs_id INT, INDEX (encounter_id, concept_id))
SELECT encounter_id, concept_id, MAX(obs_id) AS obs_id FROM temp_obs GROUP BY encounter_id, concept_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs_latest_answer;
CREATE TEMPORARY TABLE temp_obs_latest_answer (encounter_id INT, concept_id INT, value_coded INT, obs_id INT, INDEX (encounter_id, concept_id, value_coded))
SELECT encounter_id, concept_id, value_coded, MAX(obs_id) AS obs_id FROM temp_obs WHERE value_coded IS NOT NULL GROUP BY encounter_id, concept_id, value_coded;

-- the MCH enrollment active on the encounter date, as patient_program_id_from_encounter() picks it:
-- candidate enrollments once, then the latest enrolled per encounter
DROP TEMPORARY TABLE IF EXISTS temp_obgyn_visit_programs;
CREATE TEMPORARY TABLE temp_obgyn_visit_programs
SELECT DISTINCT t.encounter_id, pp.patient_program_id, pp.date_enrolled
FROM temp_obgyn_visit t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN patient_program pp ON pp.patient_id = t.patient_id
    AND pp.program_id = @mch_program
    AND date(pp.date_enrolled) <= date(e.encounter_datetime)
    AND (date(pp.date_completed) >= date(e.encounter_datetime) or pp.date_completed is null);
CREATE INDEX temp_obgyn_visit_programs_ei ON temp_obgyn_visit_programs(encounter_id, date_enrolled, patient_program_id);

UPDATE temp_obgyn_visit t
SET mch_program_id =
    (SELECT p.patient_program_id FROM temp_obgyn_visit_programs p
     WHERE p.encounter_id = t.encounter_id
     ORDER BY p.date_enrolled DESC, p.patient_program_id DESC LIMIT 1);

-- previous history: the findings (CIEL 1628) of non-voided CIEL 1633 groups, one grouped pass
-- (each group holds 1628 = the finding and 1729 = Yes)
set @c_ciel_1633 = concept_from_mapping('CIEL','1633');
set @c_ciel_1628 = concept_from_mapping('CIEL','1628');
UPDATE temp_obgyn_visit t
INNER JOIN
    (SELECT o.encounter_id, GROUP_CONCAT(CONCEPT_NAME(o.value_coded, 'en') ORDER BY o.obs_id SEPARATOR ' | ') AS ret
     FROM temp_obs o
     INNER JOIN obs g ON g.obs_id = o.obs_group_id AND g.concept_id = @c_ciel_1633 AND g.voided = 0
     WHERE o.concept_id = @c_ciel_1628
     GROUP BY o.encounter_id) h ON h.encounter_id = t.encounter_id
SET t.previous_history = h.ret;

set @c_pih_type_of_hum_visit = concept_from_mapping('PIH','Type of HUM visit');
UPDATE temp_obgyn_visit t JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_type_of_hum_visit JOIN temp_obs o ON o.obs_id = l.obs_id
SET consultation_type = CONCEPT_NAME(value_coded, 'en');

set @c_pih_reason_for_visit = concept_from_mapping('PIH','REASON FOR VISIT');
UPDATE temp_obgyn_visit t JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_reason_for_visit JOIN temp_obs o ON o.obs_id = l.obs_id
SET consultation_type_fp = CONCEPT_NAME(value_coded, 'en');

-- user_entered: the encounter creator's name, as encounter_creator() / person_name_of_user() pick it
-- (preferred, then latest entered), once per user
DROP TEMPORARY TABLE IF EXISTS temp_obgyn_visit_creators;
CREATE TEMPORARY TABLE temp_obgyn_visit_creators (user_id INT PRIMARY KEY, user_name TEXT);
INSERT INTO temp_obgyn_visit_creators (user_id)
SELECT DISTINCT e.creator FROM temp_obgyn_visit t INNER JOIN encounter e ON e.encounter_id = t.encounter_id;

-- names of these users
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_obgyn_visit_users;
create temporary table temp_obgyn_visit_users
select u.user_id as pick_key, b.person_name_id as pick_id, b.preferred, b.date_created
from person_name b
inner join users u on u.person_id = b.person_id
inner join (select distinct user_id as pick_key from temp_obgyn_visit_creators) t on t.pick_key = u.user_id
where b.voided = 0;
create index temp_obgyn_visit_users_k on temp_obgyn_visit_users(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_obgyn_visit_users_pick;
create temporary table temp_obgyn_visit_users_pick (pick_key int primary key, pick_id int);
insert into temp_obgyn_visit_users_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_obgyn_visit_users c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct user_id as pick_key from temp_obgyn_visit_creators where user_id is not null) t;

update temp_obgyn_visit_creators x
inner join temp_obgyn_visit_users_pick p on p.pick_key = x.user_id
inner join person_name b on b.person_name_id = p.pick_id
set x.user_name = concat(b.given_name, ' ', b.family_name);

UPDATE temp_obgyn_visit t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN temp_obgyn_visit_creators u ON u.user_id = e.creator
SET t.user_entered = u.user_name;

# pregnancy
DROP TEMPORARY TABLE IF EXISTS temp_obgyn_pregnacy;
CREATE TEMPORARY TABLE IF NOT EXISTS temp_obgyn_pregnacy
(
encounter_id INT,
patient_id INT,
antenatal_visit VARCHAR(20),
estimated_delivery_date DATE
);

CREATE INDEX temp_obgyn_pregnacy_patient_id ON temp_obgyn_pregnacy (patient_id);
CREATE INDEX temp_obgyn_pregnacy_encounter_id ON temp_obgyn_pregnacy (encounter_id);

INSERT INTO temp_obgyn_pregnacy(encounter_id, patient_id)
SELECT encounter_id, patient_id FROM temp_obgyn_visit;

set @c_pih_8879 = concept_from_mapping('PIH','8879');
set @c_pih_anc_visit = concept_from_mapping('PIH','ANC VISIT');
UPDATE temp_obgyn_pregnacy te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_8879
        AND value_coded = @c_pih_anc_visit
        AND o.voided = 0 
SET 
    antenatal_visit = 'Yes';-- yes
    

set @c_pih_estimated_date_of_confinement = concept_from_mapping('PIH','ESTIMATED DATE OF CONFINEMENT');
UPDATE temp_obgyn_pregnacy te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_estimated_date_of_confinement
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    estimated_delivery_date = DATE(value_datetime);

UPDATE temp_obgyn_visit tv
        JOIN
    temp_obgyn_pregnacy t ON t.encounter_id = tv.encounter_id 
SET 
    pregnant = IF(antenatal_visit IS NULL, NULL, 1);

set @c_pih_method_of_family_planning = concept_from_mapping('PIH','METHOD OF FAMILY PLANNING');
set @c_ciel_136163 = concept_from_mapping('CIEL','136163');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_method_of_family_planning
        AND value_coded = @c_ciel_136163
        AND o.voided = 0 
SET 
    breastfeeding = 'Yes';-- yes

set @c_pih_date_of_last_menstrual_period = concept_from_mapping('PIH','DATE OF LAST MENSTRUAL PERIOD');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_date_of_last_menstrual_period
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    pregnant_lmp = DATE(o.value_datetime);

set @c_pih_estimated_date_of_confinement = concept_from_mapping('PIH','ESTIMATED DATE OF CONFINEMENT');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_estimated_date_of_confinement
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    pregnant_edd = DATE(o.value_datetime);

set @c_pih_return_visit_date = concept_from_mapping('PIH','RETURN VISIT DATE');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_return_visit_date
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    next_visit_date = DATE(o.value_datetime);

set @c_pih_triage_color_classification = concept_from_mapping('PIH','Triage color classification');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_triage_color_classification
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    triage_level = CONCEPT_NAME(o.value_coded, 'en');

  /* 
UPDATE temp_obgyn_visit te 
SET 
    referral_type = OBS_VALUE_CODED_LIST(te.encounter_id,
            'PIH',
            'Type of referring service',
            'en');
*/           
set @c_pih_type_of_referring_service = concept_from_mapping('PIH','Type of referring service');
UPDATE temp_obgyn_visit t 
INNER JOIN 
	(SELECT o.encounter_id, GROUP_CONCAT(DISTINCT  CONCEPT_NAME(o.value_coded,'en') ORDER BY CONCEPT_NAME(o.value_coded,'en') SEPARATOR ' | ') AS ret
	FROM temp_obs o
	WHERE o.concept_id = @c_pih_type_of_referring_service
	GROUP BY o.encounter_id) i ON i.encounter_id = t.encounter_id
SET t.referral_type = i.ret;
           
set @c_pih_type_of_referring_service = concept_from_mapping('PIH','Type of referring service');
set @c_pih_other = concept_from_mapping('PIH','OTHER');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest_answer l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_type_of_referring_service
        AND l.value_coded = @c_pih_other
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    referral_type_other = o.comments;

SET @referred_from_facility_id = concept_from_mapping('CIEL','160535');
UPDATE temp_obgyn_visit t
    INNER JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id
    AND l.concept_id = @referred_from_facility_id
    INNER JOIN temp_obs o ON o.obs_id = l.obs_id
    SET t.referred_from_facility = LOCATION_NAME(o.value_text);

set @c_pih_method_of_family_planning = concept_from_mapping('PIH','METHOD OF FAMILY PLANNING');
set @c_ciel_1873 = concept_from_mapping('CIEL','1873');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_method_of_family_planning
        AND value_coded = @c_ciel_1873
        AND o.voided = 0 
SET 
    implant_inserted = 1;-- yes

set @c_pih_method_of_family_planning = concept_from_mapping('PIH','METHOD OF FAMILY PLANNING');
set @c_pih_intrauterine_device = concept_from_mapping('PIH','INTRAUTERINE DEVICE');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_method_of_family_planning
        AND value_coded = @c_pih_intrauterine_device
        AND o.voided = 0 
SET 
    IUD_inserted = 1;-- yes

set @c_pih_method_of_family_planning = concept_from_mapping('PIH','METHOD OF FAMILY PLANNING');
set @c_pih_tubal_ligation = concept_from_mapping('PIH','TUBAL LIGATION');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_method_of_family_planning
        AND value_coded = @c_pih_tubal_ligation
        AND o.voided = 0 
SET 
    tubal_ligation_completed = 1; -- yes

#abortion_completed

### vaccinations
# polio
## START BUILDING VACCINATION TABLE
DROP TEMPORARY TABLE IF EXISTS temp_vaccinations;
CREATE TEMPORARY TABLE temp_vaccinations
(
    obs_group_id INT PRIMARY KEY,
    person_id INT,
    encounter_id INT,
    concept_id INT,
    vaccine      CHAR(38),
    dose_number  INT,
    vaccine_date DATE
);

CREATE INDEX temp_vaccinations_person_id ON temp_vaccinations (person_id);
CREATE INDEX temp_vaccinations_encounter_id ON temp_vaccinations (encounter_id);
CREATE INDEX temp_vaccinations_obs_group_id ON temp_vaccinations (obs_group_id);
CREATE INDEX temp_vaccinations_concept_id ON temp_vaccinations (concept_id);
CREATE INDEX temp_vaccinations_dose_number ON temp_vaccinations (dose_number);

INSERT INTO temp_vaccinations (obs_group_id, person_id, encounter_id, concept_id, vaccine)
SELECT o.obs_group_id, o.person_id, o.encounter_id, o.concept_id, a.uuid
FROM temp_obs o,
     concept c,
     concept a
WHERE o.concept_id = c.concept_id
  AND o.value_coded = a.concept_id
  AND c.uuid = '2dc6c690-a5fe-4cc4-97cc-32c70200a2eb' # Vaccinations
  AND o.voided = 0;

INSERT INTO temp_vaccinations (obs_group_id, dose_number)
SELECT o.obs_group_id, o.value_numeric
FROM temp_obs o,
     concept c
WHERE o.concept_id = c.concept_id
  AND c.uuid = 'ef6b45b4-525e-4d74-bf81-a65a41f3feb9' # Vaccination Sequence Number
  AND o.voided = 0
ON DUPLICATE KEY UPDATE dose_number = o.value_numeric;

INSERT INTO temp_vaccinations (obs_group_id, vaccine_date)
SELECT o.obs_group_id, DATE(o.value_datetime)
FROM temp_obs o,
     concept c
WHERE o.concept_id = c.concept_id
  AND c.uuid = '1410AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' # Vaccine Date
  AND o.voided = 0
ON DUPLICATE KEY UPDATE vaccine_date = o.value_datetime;

-- latest entered vaccination group (highest obs_group_id) per encounter, vaccine and dose, so the UPDATEs
-- below match one row (a temporary table can't be read twice in one query)
DROP TEMPORARY TABLE IF EXISTS temp_vaccinations_latest;
CREATE TEMPORARY TABLE temp_vaccinations_latest (encounter_id INT, vaccine CHAR(38), dose_number INT, obs_group_id INT, INDEX (encounter_id, vaccine, dose_number))
SELECT encounter_id, vaccine, dose_number, MAX(obs_group_id) AS obs_group_id FROM temp_vaccinations
WHERE encounter_id IS NOT NULL
GROUP BY encounter_id, vaccine, dose_number;

UPDATE temp_obgyn_visit te
        JOIN
    (SELECT encounter_id, MAX(obs_group_id) AS obs_group_id FROM temp_vaccinations_latest
     WHERE vaccine = '3cd4e004-26fe-102b-80cb-0017a47871b2' GROUP BY encounter_id) l ON te.encounter_id = l.encounter_id
        JOIN
    temp_vaccinations o ON o.obs_group_id = l.obs_group_id
SET 
    te.bcg_1 = o.vaccine_date;


UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 0
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_0 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 1
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 2
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_2 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 3
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_3 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 11
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_booster_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 12
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.polio_booster_2 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 1
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.pentavalent_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 2
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.pentavalent_2 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 3
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.pentavalent_3 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '83531AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 1
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.rotavirus_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '83531AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 2
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.rotavirus_2 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '162586AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        AND l.dose_number = 1
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.mmr_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 0
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_0 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 1
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 2
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_2 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 3
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_3 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 11
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_booster_1 = v.vaccine_date;

UPDATE temp_obgyn_visit e
        JOIN
    temp_vaccinations_latest l ON e.encounter_id = l.encounter_id
        AND l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2'
        AND l.dose_number = 12
        JOIN
    temp_vaccinations v ON v.obs_group_id = l.obs_group_id
SET 
    e.tetanus_booster_2 = v.vaccine_date;

set @c_pih_13229 = concept_from_mapping('PIH','13229');
UPDATE temp_obgyn_visit e
        JOIN
    temp_obs o ON e.encounter_id = o.encounter_id
        AND o.concept_id = @c_pih_13229
        AND o.voided = 0 
SET 
    gyno_exam = 1;

-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @wh_exam_1439 = CONCEPT_FROM_MAPPING('CIEL', '1439');
SET @wh_exam_160090 = CONCEPT_FROM_MAPPING('CIEL', '160090');
SET @wh_exam_163749 = CONCEPT_FROM_MAPPING('CIEL', '163749');
SET @wh_exam_1440 = CONCEPT_FROM_MAPPING('CIEL', '1440');
SET @wh_exam_163750 = CONCEPT_FROM_MAPPING('CIEL', '163750');
SET @wh_exam_160968 = CONCEPT_FROM_MAPPING('CIEL', '160968');
UPDATE temp_obgyn_visit e
        JOIN
    temp_obs o ON e.encounter_id = o.encounter_id
        AND o.concept_id IN (@wh_exam_1439, @wh_exam_160090, @wh_exam_163749, @wh_exam_1440, @wh_exam_163750, @wh_exam_160968)
        AND o.concept_id IS NOT NULL
        AND o.voided = 0 
SET 
    wh_exam = 1;

set @c_pih_11319 = concept_from_mapping('PIH','11319');
set @c_pih_1267 = concept_from_mapping('PIH','1267');
UPDATE temp_obgyn_visit te
        JOIN temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_pih_11319
        AND value_coded = @c_pih_1267
        AND o.voided = 0 
SET 
    pap_test_performed = 1;
   
set @c_pih_9759 = concept_from_mapping('PIH','9759');
UPDATE temp_obgyn_visit te
        JOIN temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_9759
        JOIN temp_obs o ON o.obs_id = l.obs_id
SET via = CONCEPT_NAME(o.value_coded, @locale);
   
set @c_ciel_165429 = concept_from_mapping('CIEL','165429');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_ciel_165429
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    cervical_cancer_screening_date = DATE(o.value_datetime);

set @c_ciel_163560 = concept_from_mapping('CIEL','163560');
set @c_ciel_151185 = concept_from_mapping('CIEL','151185');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs o ON te.encounter_id = o.encounter_id
        AND concept_id = @c_ciel_163560
        AND value_coded = @c_ciel_151185
        AND o.voided = 0 
SET 
    cervical_cancer_screening_result = 1;

set @c_ciel_160079 = concept_from_mapping('CIEL','160079');
UPDATE temp_obgyn_visit t
INNER JOIN
    (SELECT o.encounter_id, GROUP_CONCAT(CONCEPT_NAME(o.value_coded, 'en') ORDER BY o.obs_id SEPARATOR ' | ') AS ret
     FROM temp_obs o
     WHERE o.voided = 0 AND o.concept_id = @c_ciel_160079
     GROUP BY o.encounter_id) r ON r.encounter_id = t.encounter_id
SET t.risk_factors = r.ret;

set @c_pih_other = concept_from_mapping('PIH','OTHER');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest_answer l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_ciel_160079
        AND l.value_coded = @c_pih_other
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    risk_factors_other = o.comments;

set @c_ciel_164181 = concept_from_mapping('CIEL','164181');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_ciel_164181
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    visit_type = CONCEPT_NAME(value_coded, 'en');

-- age at the encounter, as age_at_enc() computes it
UPDATE temp_obgyn_visit te
INNER JOIN encounter e ON e.encounter_id = te.encounter_id
INNER JOIN person p ON p.person_id = e.patient_id AND p.person_id = te.patient_id
SET te.age_at_visit = TIMESTAMPDIFF(YEAR, p.birthdate, e.encounter_datetime);
/*
### indexes
-- index ascending
DROP TEMPORARY TABLE IF EXISTS temp_mch_visit_index_asc;
CREATE TEMPORARY TABLE temp_mch_visit_index_asc
(
		SELECT
			patient_id,
			encounter_id,
			visit_date,
			index_asc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_asc,
            encounter_id,
            patient_id,
            visit_date,
            @u:= patient_id
      FROM temp_obgyn_visit,
            (SELECT @r:= 1) AS r,
            (SELECT @u:= 0) AS u
      ORDER BY patient_id, visit_date ASC, encounter_id ASC
        ) index_ascending );

-- index descending
DROP TEMPORARY TABLE IF EXISTS temp_mch_visit_index_desc;
CREATE TEMPORARY TABLE temp_mch_visit_index_desc
(
	    SELECT
	        patient_id,
	        encounter_id,
	        visit_date,
	        index_desc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_desc,
            encounter_id,
            patient_id,
            visit_date,
            @u:= patient_id
        FROM temp_obgyn_visit,
                (SELECT @r:= 1) AS r,
                (SELECT @u:= 0) AS u
        ORDER BY patient_id, visit_date DESC, encounter_id DESC
        ) index_descending );

CREATE INDEX mch_visit_index_asc ON temp_mch_visit_index_asc(patient_id, index_asc, encounter_id);
CREATE INDEX mch_visit_index_desc ON temp_mch_visit_index_desc(patient_id, index_desc, encounter_id);

UPDATE temp_obgyn_visit o
        JOIN
    temp_mch_visit_index_asc top ON o.encounter_id = top.encounter_id 
SET 
    o.index_asc = top.index_asc;

UPDATE temp_obgyn_visit o
        JOIN
    temp_mch_visit_index_desc top ON o.encounter_id = top.encounter_id 
SET 
    o.index_desc = top.index_desc;
*/

set @c_pih_hiv_test_done = concept_from_mapping('PIH','HIV test done');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_hiv_test_done
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    hiv_test_admin = value_coded;

-- UPDATE temp_obgyn_visit SET hiv_test_date = obs_value_datetime(encounter_id, 'CIEL', '164400');
set @c_ciel_164400 = concept_from_mapping('CIEL','164400');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_ciel_164400
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.hiv_test_date = o.value_datetime
;


-- UPDATE temp_obgyn_visit SET hiv_test_result = obs_value_coded_list(encounter_id, 'CIEL', '159427', 'en');
set @c_ciel_159427 = concept_from_mapping('CIEL','159427');
UPDATE temp_obgyn_visit t 
INNER JOIN 
	(SELECT o.encounter_id, GROUP_CONCAT(DISTINCT  CONCEPT_NAME(o.value_coded,'en') ORDER BY CONCEPT_NAME(o.value_coded,'en') SEPARATOR ' | ') AS ret
	FROM temp_obs o
	WHERE o.concept_id = @c_ciel_159427
	GROUP BY o.encounter_id) i ON i.encounter_id = t.encounter_id
SET t.hiv_test_result = i.ret;

-- UPDATE temp_obgyn_visit SET received_post_test_counseling = obs_value_coded_list(encounter_id, 'CIEL', '159382', 'en');
set @c_ciel_159382 = concept_from_mapping('CIEL','159382');
UPDATE temp_obgyn_visit t 
INNER JOIN 
	(SELECT o.encounter_id, GROUP_CONCAT(DISTINCT  CONCEPT_NAME(o.value_coded,'en') ORDER BY CONCEPT_NAME(o.value_coded,'en') SEPARATOR ' | ') AS ret
	FROM temp_obs o
	WHERE o.concept_id = @c_ciel_159382
	GROUP BY o.encounter_id) i ON i.encounter_id = t.encounter_id
SET t.received_post_test_counseling = i.ret;

-- UPDATE temp_obgyn_visit SET post_test_counseling_date = obs_value_datetime(encounter_id, 'PIH', '11525');
set @c_ciel_11525 = concept_from_mapping('CIEL','11525');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_ciel_11525
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.post_test_counseling_date = o.value_datetime
;

-- orders of these encounters, one grouped pass
DROP TEMPORARY TABLE IF EXISTS temp_obgyn_visit_orders;
CREATE TEMPORARY TABLE temp_obgyn_visit_orders (encounter_id INT, patient_id INT, ret TEXT, INDEX (encounter_id, patient_id));
INSERT INTO temp_obgyn_visit_orders (encounter_id, patient_id, ret)
SELECT o.encounter_id, o.patient_id, GROUP_CONCAT(CONCEPT_NAME(o.concept_id, 'en') ORDER BY o.order_id SEPARATOR ' | ')
FROM orders o
INNER JOIN (SELECT DISTINCT encounter_id FROM temp_obgyn_visit) t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0
GROUP BY o.encounter_id, o.patient_id;

UPDATE temp_obgyn_visit te
INNER JOIN temp_obgyn_visit_orders m ON m.encounter_id = te.encounter_id AND m.patient_id = te.patient_id
SET te.medication_order = m.ret;

-- all mch diagnosis
DROP TEMPORARY TABLE IF EXISTS temp_diagnosis_obs_id;
CREATE TEMPORARY TABLE temp_diagnosis_obs_id
(
encounter_id INT,
obs_id INT
);

CREATE INDEX temp_diagnosis_obs_id_encounter_id ON temp_diagnosis_obs_id (encounter_id);
CREATE INDEX temp_diagnosis_obs_id_obs_id ON temp_diagnosis_obs_id (obs_id);

INSERT INTO temp_diagnosis_obs_id(encounter_id, obs_id)
SELECT
                        encounter_id, obs_id
                    FROM
                        temp_obs
                    WHERE
                        concept_id = @visit_diagnosis_concept_id
AND voided = 0
                    AND encounter_id IN (SELECT encounter_id FROM temp_obgyn_visit);

-- return only mch primary diagnosis
DROP TEMPORARY TABLE IF EXISTS temp_primary_diagnosis_obs_group_id;
CREATE TEMPORARY TABLE temp_primary_diagnosis_obs_group_id
(
encounter_id INT,
obs_id INT,
obs_group_id INT
);

CREATE INDEX temp_primary_diagnosis_obs_group_id_encounter_id ON temp_primary_diagnosis_obs_group_id (encounter_id);
CREATE INDEX temp_primary_diagnosis_obs_group_id_obs_id ON temp_primary_diagnosis_obs_group_id (obs_id);
CREATE INDEX temp_primary_diagnosis_obs_group_id_obs_group_id ON temp_primary_diagnosis_obs_group_id (obs_group_id);

INSERT INTO temp_primary_diagnosis_obs_group_id(encounter_id, obs_id, obs_group_id)
SELECT
encounter_id, obs_id, obs_group_id
                    FROM
                        temp_obs
                    WHERE
                        concept_id = @diagnosis_order
                            AND voided = 0
                            AND value_coded = @primary_diagnosis
                            AND encounter_id IN (SELECT encounter_id FROM temp_diagnosis_obs_id);

DROP TEMPORARY TABLE IF EXISTS temp_primary_diagnosis_stage;
CREATE TEMPORARY TABLE temp_primary_diagnosis_stage
(
encounter_id INT,
obs_id INT,
value_coded INT,
diagnosis VARCHAR(255)
);

CREATE INDEX temp_primary_diagnosis_stage_encounter_id ON temp_primary_diagnosis_stage (encounter_id);
CREATE INDEX temp_primary_diagnosis_stage_value_coded ON temp_primary_diagnosis_stage (value_coded);

INSERT INTO temp_primary_diagnosis_stage (encounter_id, obs_id, value_coded)
SELECT
encounter_id, obs_id, value_coded
                    FROM
                        temp_obs
                    WHERE
                        concept_id = @diagnosis
                            AND voided = 0
                            AND obs_group_id IN (SELECT obs_group_id FROM temp_primary_diagnosis_obs_group_id);

DROP TEMPORARY TABLE IF EXISTS temp_primary_diagnosis_stage_names;
CREATE TEMPORARY TABLE temp_primary_diagnosis_stage_names
AS SELECT encounter_id, obs_id, CONCEPT_NAME(value_coded, 'en') primary_diagnosis FROM temp_primary_diagnosis_stage;

DROP TEMPORARY TABLE IF EXISTS temp_primary_diagnosis;
CREATE TEMPORARY TABLE temp_primary_diagnosis
AS
SELECT
encounter_id, GROUP_CONCAT(t.primary_diagnosis ORDER BY t.obs_id SEPARATOR ' | ') primary_diagnosis
                    FROM
                        temp_primary_diagnosis_stage_names t
                    GROUP BY t.encounter_id;
CREATE INDEX temp_primary_diagnosis_ei ON temp_primary_diagnosis (encounter_id);

UPDATE temp_obgyn_visit t JOIN temp_primary_diagnosis tp ON tp.encounter_id = t.encounter_id
SET t.primary_diagnosis = tp.primary_diagnosis;

-- return only mch secondary diagnosis
DROP TEMPORARY TABLE IF EXISTS temp_secondary_diagnosis_obs_group_id;
CREATE TEMPORARY TABLE temp_secondary_diagnosis_obs_group_id
(
encounter_id INT,
obs_id INT,
obs_group_id INT
);

CREATE INDEX temp_secondary_diagnosis_obs_group_id_encounter_id ON temp_secondary_diagnosis_obs_group_id (encounter_id);
CREATE INDEX temp_secondary_diagnosis_obs_group_id_obs_id ON temp_secondary_diagnosis_obs_group_id (obs_id);
CREATE INDEX temp_secondary_diagnosis_obs_group_id_obs_group_id ON temp_secondary_diagnosis_obs_group_id (obs_group_id);

INSERT INTO temp_secondary_diagnosis_obs_group_id(encounter_id, obs_id, obs_group_id)
SELECT
encounter_id, obs_id, obs_group_id
                    FROM
                        temp_obs
                    WHERE
                        concept_id = @diagnosis_order
                            AND voided = 0
                            AND value_coded = @secondary_diagnosis
                            AND encounter_id IN (SELECT encounter_id FROM temp_diagnosis_obs_id);

DROP TEMPORARY TABLE IF EXISTS temp_secondary_diagnosis_stage;
CREATE TEMPORARY TABLE temp_secondary_diagnosis_stage
(
encounter_id INT,
obs_id INT,
value_coded INT,
diagnosis VARCHAR(255)
);

CREATE INDEX temp_secondary_diagnosis_stage_encounter_id ON temp_secondary_diagnosis_stage (encounter_id);
CREATE INDEX temp_secondary_diagnosis_stage_value_coded ON temp_secondary_diagnosis_stage (value_coded);

INSERT INTO temp_secondary_diagnosis_stage (encounter_id, obs_id, value_coded)
SELECT
encounter_id, obs_id, value_coded
                    FROM
                        temp_obs
                    WHERE
                        concept_id = @diagnosis
                            AND voided = 0
                            AND obs_group_id IN (SELECT obs_group_id FROM temp_secondary_diagnosis_obs_group_id);

DROP TEMPORARY TABLE IF EXISTS temp_secondary_diagnosis_stage_names;
CREATE TEMPORARY TABLE temp_secondary_diagnosis_stage_names
AS SELECT encounter_id, obs_id, CONCEPT_NAME(value_coded, 'en') secondary_diagnosis FROM temp_secondary_diagnosis_stage;

DROP TEMPORARY TABLE IF EXISTS temp_secondary_diagnosis;
CREATE TEMPORARY TABLE temp_secondary_diagnosis
AS
SELECT
encounter_id, GROUP_CONCAT(t.secondary_diagnosis ORDER BY t.obs_id SEPARATOR ' | ') secondary_diagnosis
                    FROM
                        temp_secondary_diagnosis_stage_names t
                    GROUP BY t.encounter_id;
CREATE INDEX temp_secondary_diagnosis_ei ON temp_secondary_diagnosis (encounter_id);

UPDATE temp_obgyn_visit t JOIN temp_secondary_diagnosis tp ON tp.encounter_id = t.encounter_id
SET t.secondary_diagnosis = tp.secondary_diagnosis;

-- non coded diagnosis    
set @c_pih_diagnosis_or_problem_non_coded = concept_from_mapping('PIH','Diagnosis or problem, non-coded');
UPDATE temp_obgyn_visit te
        JOIN
    temp_obs_latest l ON te.encounter_id = l.encounter_id
        AND l.concept_id = @c_pih_diagnosis_or_problem_non_coded
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    diagnosis_non_coded = value_text;

-- UPDATE temp_obgyn_visit te 
-- SET 
--    procedures = OBS_VALUE_CODED_LIST(te.encounter_id, 'CIEL', '1651', 'en');
set @c_ciel_1651 = concept_from_mapping('CIEL','1651');
UPDATE temp_obgyn_visit t 
INNER JOIN 
	(SELECT o.encounter_id, GROUP_CONCAT(DISTINCT  CONCEPT_NAME(o.value_coded,'en') ORDER BY CONCEPT_NAME(o.value_coded,'en') SEPARATOR ' | ') AS ret
	FROM temp_obs o
	WHERE o.concept_id = @c_ciel_1651
	GROUP BY o.encounter_id) i ON i.encounter_id = t.encounter_id
SET t.procedures = i.ret;

-- UPDATE temp_obgyn_visit te 
-- SET 
--    procedures_other = OBS_VALUE_TEXT(te.encounter_id, 'CIEL', '165264');
set @c_ciel_165264 = concept_from_mapping('CIEL','165264');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_ciel_165264
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.procedures_other = o.value_text
;   

-- UPDATE temp_obgyn_visit te 
-- SET 
--     family_planning_use = OBS_VALUE_CODED_LIST(te.encounter_id, 'CIEL', '965', 'en');
set @c_ciel_965 = concept_from_mapping('CIEL','965');
UPDATE temp_obgyn_visit t 
INNER JOIN 
	(SELECT o.encounter_id, GROUP_CONCAT(DISTINCT  CONCEPT_NAME(o.value_coded,'en') ORDER BY CONCEPT_NAME(o.value_coded,'en') SEPARATOR ' | ') AS ret
	FROM temp_obs o
	WHERE o.concept_id = @c_ciel_965
	GROUP BY o.encounter_id) i ON i.encounter_id = t.encounter_id
SET t.family_planning_use = i.ret;
    
set @c_pih_family_planning_construct = concept_from_mapping('PIH','Family planning construct');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_family_planning_construct
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.family_planning_group = o.obs_id;


-- latest entered method (highest obs_id) in the construct
DROP TEMPORARY TABLE IF EXISTS temp_fp_method_latest;
CREATE TEMPORARY TABLE temp_fp_method_latest (encounter_id INT, obs_group_id INT, obs_id INT, INDEX (obs_group_id))
SELECT encounter_id, obs_group_id, MAX(obs_id) AS obs_id FROM temp_obs
WHERE concept_id = @c_pih_method_of_family_planning AND obs_group_id IS NOT NULL
GROUP BY encounter_id, obs_group_id;

UPDATE temp_obgyn_visit te
        JOIN
    temp_fp_method_latest l ON te.encounter_id = l.encounter_id
        AND l.obs_group_id = te.family_planning_group
        JOIN
    temp_obs o ON o.obs_id = l.obs_id
SET 
    family_planning_method = CONCEPT_NAME(o.value_coded, 'en');
 
set @c_pih_14321 = concept_from_mapping('PIH','14321');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_14321
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.family_planning_patient_type = CONCEPT_NAME(o.value_coded,'en');

set @c_ciel_165309 = concept_from_mapping('CIEL','165309');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_ciel_165309
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.fp_counseling_received = CONCEPT_NAME(o.value_coded,'en');

set @c_pih_13006 = concept_from_mapping('PIH','13006');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_13006
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.condoms_provided = CONCEPT_NAME(o.value_coded,'en');

set @c_pih_20151 = concept_from_mapping('PIH','20151');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_20151
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.number_of_condoms = o.value_numeric;

set @c_pih_11348 = concept_from_mapping('PIH','11348');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_11348
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.location_of_delivery = CONCEPT_NAME(o.value_coded,'en');

set @c_ciel_5599 = concept_from_mapping('CIEL','5599');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_ciel_5599
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.delivery_datetime = o.value_datetime;

set @c_pih_11466 = concept_from_mapping('PIH','11466');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_11466
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.fp_start_date = o.value_datetime;

set @c_pih_11465 = concept_from_mapping('PIH','11465');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_11465
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.fp_end_date = o.value_datetime;

set @c_pih_3203 = concept_from_mapping('PIH','3203');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_3203
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.implant_date = o.value_datetime;

## Suspected STD
# Chlamydia
-- suspected STIs: the answer among this encounter's obs (temp_obs_latest_answer), concepts in variables
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_120733 = concept_from_mapping('CIEL','120733');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_120733
SET t.chlamydia = 1;

# Gonorrhea
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_117767 = concept_from_mapping('CIEL','117767');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_117767
SET t.gonorrhea = 1;

# Genital herpes
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_117829 = concept_from_mapping('CIEL','117829');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_117829
SET t.genital_herpes = 1;

# Hepatitis B
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_111759 = concept_from_mapping('CIEL','111759');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_111759
SET t.hep_b = 1;

# Human papillomavirus
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_1213 = concept_from_mapping('CIEL','1213');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_1213
SET t.hpv = 1;

# Trichomoniasis
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_117146 = concept_from_mapping('CIEL','117146');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_117146
SET t.trichomoniasis = 1;

# Bacterial vaginosis
set @c_pih_14365 = concept_from_mapping('PIH','14365');
set @c_ciel_148002 = concept_from_mapping('CIEL','148002');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_pih_14365 AND l.value_coded = @c_ciel_148002
SET t.bacterial_vaginosis = 1;

# STI treatment
set @c_ciel_160742 = concept_from_mapping('CIEL','160742');
set @c_ciel_167125 = concept_from_mapping('CIEL','167125');
UPDATE temp_obgyn_visit t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.concept_id = @c_ciel_160742 AND l.value_coded = @c_ciel_167125
SET t.sti_treatment = 1;

# Syphilis treatment status
set @completed = concept_from_mapping('PIH','1267');
set @c_pih_13024 = concept_from_mapping('PIH','13024');
UPDATE temp_obgyn_visit t 
INNER JOIN temp_obs_latest l ON l.encounter_id =  t.encounter_id AND l.concept_id = @c_pih_13024
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.syphilis_treatment_status = if(o.value_coded = @completed,'Stopped' ,CONCEPT_NAME(o.value_coded,'en'));

# other STIs
set @sti_set = concept_from_mapping('PIH','13076');
drop temporary table if exists sti_dxs;
create temporary table sti_dxs
select answer_concept from concept_answer ca
where ca.concept_id = @sti_set;

create index sti_dxs_ci on sti_dxs(answer_concept);

update temp_obgyn_visit t
INNER JOIN (select encounter_id, group_concat(concept_name(value_coded, @locale) ORDER BY o.obs_id SEPARATOR ' | ') 'stis' 
	from temp_obs o 
	inner join sti_dxs s on s.answer_concept = o.value_coded
	where o.concept_id = @diagnosis
group by encounter_id) o on o.encounter_id = t.encounter_id
set t.other_sti = o.stis;		

-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_obgyn_visit_emrids;
create temporary table temp_obgyn_visit_emrids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_obgyn_visit) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_obgyn_visit_emrids_k on temp_obgyn_visit_emrids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_obgyn_visit_emrids_pick;
create temporary table temp_obgyn_visit_emrids_pick (pick_key int primary key, pick_id int);
insert into temp_obgyn_visit_emrids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_obgyn_visit_emrids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_obgyn_visit where patient_id is not null) t;

update temp_obgyn_visit x
inner join temp_obgyn_visit_emrids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.emr_id = b.identifier;

-- Sets visit_id from the encounter.
update temp_obgyn_visit t
inner join encounter e on e.encounter_id = t.encounter_id
set t.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_obgyn_visit t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_obgyn_visit t
inner join visit v on v.visit_id = t.visit_id
inner join locations l on l.location_id = v.location_id
set t.visit_location = l.location_name,
    t.site = l.location_name;

# final query
SELECT
    emr_id,
    CONCAT(@partition,'-',encounter_id),
    concat(@partition, '-', mch_program_id),
    visit_date,
    encounter_location,
    site,
    if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
    visit_location,
    visit_type,
    consultation_type,
    consultation_type_fp,
    age_at_visit,
    date_entered,
    user_entered,
    examining_doctor,
    pregnant,
    breastfeeding,
    pregnant_lmp,
    pregnant_edd,
    next_visit_date,
    triage_level,
    referral_type,
    referral_type_other,
    referred_from_facility,
    implant_inserted,
    IUD_inserted,
    tubal_ligation_completed,
    abortion_completed,
    bcg_1,
    polio_0,
    polio_1,
    polio_2,
    polio_3,
    polio_booster_1,
    polio_booster_2,
    pentavalent_1,
    pentavalent_2,
    pentavalent_3,
    rotavirus_1,
    rotavirus_2,
    mmr_1,
    tetanus_0,
    tetanus_1,
    tetanus_2,
    tetanus_3,
    tetanus_booster_1,
    tetanus_booster_2,
    gyno_exam,
    wh_exam,
    pap_test_performed,
    via,
    previous_history,
    hiv_test_admin,
    hiv_test_date,
    hiv_test_result,
    received_post_test_counseling,
    post_test_counseling_date,
    cervical_cancer_screening_date,
    cervical_cancer_screening_result,
    primary_diagnosis,
    secondary_diagnosis,
    diagnosis_non_coded,
    procedures,
    procedures_other,
    medication_order,
    IF(family_planning_use LIKE '%Yes%', 1, NULL),
    family_planning_patient_type,
    family_planning_method,
    IF(fp_counseling_received LIKE '%Family planning counseling%', 1, NULL),
    fp_start_date,
    fp_end_date,
    implant_date,
    condoms_provided,
    number_of_condoms,
    location_of_delivery,
    delivery_datetime,
    risk_factors,
    sti_treatment,
    syphilis_treatment_status,
    other_sti,
    chlamydia,
    gonorrhea,
    genital_herpes,
    hep_b,
    hpv,
    trichomoniasis,
    bacterial_vaginosis,
    index_patient_asc,
    index_patient_desc,
    index_type_asc,
    index_type_desc
FROM
    temp_obgyn_visit
ORDER BY patient_id;
