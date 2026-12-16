SET sql_safe_updates = 0;

SELECT patient_identifier_type_id INTO @zl_emr_id FROM patient_identifier_type WHERE uuid = 'a541af1e-105c-40bf-b345-ba1fd6a59b85';
SELECT patient_identifier_type_id INTO @dossier FROM patient_identifier_type WHERE uuid = '3B954DB1-0D41-498E-A3F9-1E20CCC47323';
SELECT patient_identifier_type_id INTO @hiv_id FROM patient_identifier_type WHERE uuid = '139766e8-15f5-102d-96e4-000c29c2a5d7';

SET @hiv_program_id = (SELECT program_id FROM program WHERE retired = 0 AND uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc');
SET @ovc_baseline_encounter_type = ENCOUNTER_TYPE('OVC Intake');
SET @socio_economics_encounter_type = ENCOUNTER_TYPE('Socio-economics');
SET @hiv_initial_encounter_type = ENCOUNTER_TYPE('HIV Intake');
SET @hiv_followup_encounter_type = ENCOUNTER_TYPE('HIV Followup');
SET @hiv_dispensing_encounter = ENCOUNTER_TYPE('HIV drug dispensing');
SET @mothers_first_name = (SELECT person_attribute_type_id FROM person_attribute_type p WHERE p.name = 'First Name of Mother');
SET @telephone_number = (SELECT person_attribute_type_id FROM person_attribute_type p WHERE p.name = 'Telephone Number');
SET @transfer_to_zl=concept_from_mapping('PIH','13275');
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

DROP TEMPORARY TABLE IF EXISTS temp_patient;
CREATE TEMPORARY TABLE temp_patient
(
    patient_id                  INT(11),
    patient_program_id			INT(11),
    zl_emr_id                   VARCHAR(255),
    hivemr_v1_id                VARCHAR(255),
    hiv_dossier_id              VARCHAR(255),
    given_name                  VARCHAR(50),
    family_name                 VARCHAR(50),
    nickname					VARCHAR(50),
    gender                      VARCHAR(50),
    birthdate                   DATE,
    birthplace_commune          VARCHAR(100),
    birthplace_sc               VARCHAR(100),
    birthplace_locality         VARCHAR(100),
    birthplace_province         VARCHAR(100),
    patient_registration_date	DATE,
    user_entered	        VARCHAR(100),
    initial_enrollment_location VARCHAR(100),
    program_location_id         INT,
    latest_enrollment_location VARCHAR(100),
    dead                        VARCHAR(1),
    death_date                  DATE,
    cause_of_death              VARCHAR(255),
    cause_of_death_non_coded    VARCHAR(255),
    patient_msm                 VARCHAR(11),
    patient_sw                  VARCHAR(11),
    patient_pris                VARCHAR(11),
    patient_trans               VARCHAR(11),
    patient_idu                 VARCHAR(11),
    parent_firstname            VARCHAR(255),
    parent_lastname             VARCHAR(255),
    parent_relationship         VARCHAR(50),
    marital_status              VARCHAR(60),
    occupation                  VARCHAR(100),
    mothers_first_name          VARCHAR(50),
    telephone_number            VARCHAR(100),
    health_center               VARCHAR(255),
    site                        VARCHAR(255),
    address                     TEXT,
    department                  VARCHAR(100),
    commune                     VARCHAR(100),
    section_communal            VARCHAR(100),
    locality                    VARCHAR(100),
    street_landmark             TEXT,
    age                         DOUBLE,
    partner_hiv_status			VARCHAR(255),
	art_dispensing_start_date	DATETIME,
	first_art_dispensing_regimen VARCHAR(1000),
	art_order_start_date		DATETIME,
	months_on_art				INT,
	initial_art_regimen_order	VARCHAR(1000),
	initial_art_regimen			VARCHAR(1000),
	art_regimen					VARCHAR(1000),
	art_start_date				DATETIME,
	biometrics_code             VARCHAR(50),
    biometrics_collected        BIT,    
    latest_biometrics_collection_date     DATETIME,
    biometrics_collector VARCHAR(100),
    transfer_from_location VARCHAR(100),
    transfer_from_date DATE
);

CREATE INDEX temp_patient_patient_id ON temp_patient (patient_id);

INSERT INTO temp_patient (patient_id)
SELECT patient_id FROM patient WHERE voided=0;

## Delete test patients
DELETE FROM temp_patient WHERE
patient_id IN (
               SELECT
                      a.person_id
                      FROM person_attribute a
                      INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
                      AND a.value = 'true' AND t.name = 'Test Patient'
               );

-- the patients' ZL EMR IDs and biometrics reference codes, copied once and picked per patient
-- (zlemr() and patient_identifier() inlined)
DROP TEMPORARY TABLE IF EXISTS temp_patient_identifiers;
CREATE TEMPORARY TABLE temp_patient_identifiers
(patient_id            INT,
 id_kind               CHAR(3),
 preferred             TINYINT,
 date_created          DATETIME,
 patient_identifier_id INT,
 identifier            VARCHAR(50),
 INDEX temp_patient_identifiers_p (patient_id, id_kind, preferred, date_created, patient_identifier_id));
INSERT INTO temp_patient_identifiers (patient_id, id_kind, preferred, date_created, patient_identifier_id, identifier)
SELECT i.patient_id, 'emr', i.preferred, i.date_created, i.patient_identifier_id, i.identifier
FROM patient_identifier i
INNER JOIN patient_identifier_type it ON it.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_patient t ON t.patient_id = i.patient_id
WHERE (it.name = 'ZL EMR ID' OR it.uuid = 'ZL EMR ID')
  AND i.voided = 0;
INSERT INTO temp_patient_identifiers (patient_id, id_kind, preferred, date_created, patient_identifier_id, identifier)
SELECT i.patient_id, 'bio', i.preferred, i.date_created, i.patient_identifier_id, i.identifier
FROM patient_identifier i
INNER JOIN patient_identifier_type it ON it.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_patient t ON t.patient_id = i.patient_id
WHERE (it.name = 'e26ca279-8f57-44a5-9ed8-8cc16e90e559' OR it.uuid = 'e26ca279-8f57-44a5-9ed8-8cc16e90e559')
  AND i.voided = 0;

-- ZL EMR ID
UPDATE temp_patient t
SET t.zl_emr_id =
      (SELECT i.identifier FROM temp_patient_identifiers i
        WHERE i.patient_id = t.patient_id AND i.id_kind = 'emr'
        ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

-- user names, as person_name_of_user() picks them: copied once, picked per user
DROP TEMPORARY TABLE IF EXISTS temp_user_name_candidates;
CREATE TEMPORARY TABLE temp_user_name_candidates
(user_id        INT,
 preferred      TINYINT,
 date_created   DATETIME,
 person_name_id INT,
 user_name      TEXT,
 INDEX temp_user_name_candidates_u (user_id, preferred, date_created, person_name_id));
INSERT INTO temp_user_name_candidates (user_id, preferred, date_created, person_name_id, user_name)
SELECT u.user_id, pn.preferred, pn.date_created, pn.person_name_id, CONCAT(pn.given_name, ' ', pn.family_name)
FROM users u
INNER JOIN person_name pn ON pn.person_id = u.person_id
WHERE pn.voided = 0;

DROP TEMPORARY TABLE IF EXISTS temp_user_names;
CREATE TEMPORARY TABLE temp_user_names (user_id INT PRIMARY KEY, user_name TEXT);
INSERT INTO temp_user_names (user_id, user_name)
SELECT u.user_id,
       (SELECT n.user_name FROM temp_user_name_candidates n
         WHERE n.user_id = u.user_id
         ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1)
FROM users u;
              
-- HIV EMR V1
UPDATE temp_patient t
INNER JOIN
   (SELECT patient_id, GROUP_CONCAT(identifier ORDER BY pid.patient_identifier_id) 'ids'
    FROM patient_identifier pid
    WHERE pid.voided = 0
    AND pid.identifier_type = @hiv_id
    GROUP BY patient_id
   ) ids ON ids.patient_id = t.patient_id
SET t.hivemr_v1_id = ids.ids;    

-- DOSSIER ID
UPDATE temp_patient t
INNER JOIN
   (SELECT patient_id, GROUP_CONCAT(identifier ORDER BY pid.patient_identifier_id) 'ids'
    FROM patient_identifier pid
    WHERE pid.voided = 0
    AND pid.identifier_type = @dossier
    GROUP BY patient_id
   ) ids ON ids.patient_id = t.patient_id
SET t.hiv_dossier_id = ids.ids;    

-- gender (GENDER() reads only non-voided persons) and birthdate
UPDATE temp_patient t
INNER JOIN person p ON p.person_id = t.patient_id
SET t.gender = IF(p.voided = 0, p.gender, NULL),
    t.birthdate = p.birthdate;

-- the preferred name and address, each picked once per patient (as the PERSON_*_NAME / person_address_* functions pick)
DROP TEMPORARY TABLE IF EXISTS temp_patient_name_address;
CREATE TEMPORARY TABLE temp_patient_name_address (patient_id INT PRIMARY KEY, person_name_id INT, person_address_id INT);
-- the candidate names and addresses copied once
DROP TEMPORARY TABLE IF EXISTS temp_patient_name_candidates;
CREATE TEMPORARY TABLE temp_patient_name_candidates
(person_id INT, preferred TINYINT, date_created DATETIME, person_name_id INT,
 INDEX temp_patient_name_candidates_p (person_id, preferred, date_created, person_name_id));
INSERT INTO temp_patient_name_candidates (person_id, preferred, date_created, person_name_id)
SELECT n.person_id, n.preferred, n.date_created, n.person_name_id
FROM person_name n
INNER JOIN temp_patient t ON t.patient_id = n.person_id
WHERE n.voided = 0;

DROP TEMPORARY TABLE IF EXISTS temp_patient_address_candidates;
CREATE TEMPORARY TABLE temp_patient_address_candidates
(person_id INT, preferred TINYINT, date_created DATETIME, person_address_id INT,
 INDEX temp_patient_address_candidates_p (person_id, preferred, date_created, person_address_id));
INSERT INTO temp_patient_address_candidates (person_id, preferred, date_created, person_address_id)
SELECT a.person_id, a.preferred, a.date_created, a.person_address_id
FROM person_address a
INNER JOIN temp_patient t ON t.patient_id = a.person_id
WHERE a.voided = 0;

INSERT INTO temp_patient_name_address (patient_id, person_name_id)
SELECT t.patient_id,
       (SELECT n.person_name_id FROM temp_patient_name_candidates n
        WHERE n.person_id = t.patient_id
        ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1)
FROM temp_patient t;
UPDATE temp_patient_name_address t
SET t.person_address_id =
       (SELECT a.person_address_id FROM temp_patient_address_candidates a
        WHERE a.person_id = t.patient_id
        ORDER BY a.preferred DESC, a.date_created DESC, a.person_address_id DESC LIMIT 1);

UPDATE temp_patient t
INNER JOIN temp_patient_name_address x ON x.patient_id = t.patient_id
INNER JOIN person_name n ON n.person_name_id = x.person_name_id
SET t.given_name = n.given_name,
    t.family_name = n.family_name,
    t.nickname = n.middle_name;

-- note that "street landmark" and "address" are the same data.  Note sure what downstream processes use it, so I left it like that
UPDATE temp_patient t
INNER JOIN temp_patient_name_address x ON x.patient_id = t.patient_id
INNER JOIN person_address a ON a.person_address_id = x.person_address_id
SET t.department = a.state_province,
    t.commune = a.city_village,
    t.section_communal = a.address3,
    t.locality = a.address1,
    t.street_landmark = a.address2,
    t.address = a.address2;

update temp_patient t set age =  ROUND(DATEDIFF(NOW(),t.birthdate) / 365.25 , 1);

## locations
-- initial_enrollment_location : The registration location for the patient
-- latest_enrollment_location:  The current location of the hiv program
-- The HIV enrollments are read once; each patient's first, most recent and current one are picked from that copy
-- (initialProgramLocation, mostRecentPatientProgramId, PROGRAMLOCATIONID and currentProgramLocation inlined)
DROP TEMPORARY TABLE IF EXISTS temp_hiv_enrollments;
CREATE TEMPORARY TABLE temp_hiv_enrollments
(patient_id INT, patient_program_id INT, date_enrolled DATETIME, date_completed_or_max DATETIME, location_id INT,
 INDEX (patient_id, date_enrolled, date_completed_or_max, patient_program_id));
INSERT INTO temp_hiv_enrollments (patient_id, patient_program_id, date_enrolled, date_completed_or_max, location_id)
SELECT pp.patient_id, pp.patient_program_id, pp.date_enrolled, IFNULL(pp.date_completed,'9999-12-31'), pp.location_id
FROM patient_program pp
WHERE pp.program_id = @hiv_program_id
AND pp.voided = 0;

DROP TEMPORARY TABLE IF EXISTS temp_hiv_enrollment_picks;
CREATE TEMPORARY TABLE temp_hiv_enrollment_picks (patient_id INT PRIMARY KEY, initial_pp_id INT, recent_pp_id INT, current_pp_id INT);
INSERT INTO temp_hiv_enrollment_picks (patient_id)
SELECT DISTINCT patient_id FROM temp_hiv_enrollments;
UPDATE temp_hiv_enrollment_picks x SET x.initial_pp_id =
    (SELECT e.patient_program_id FROM temp_hiv_enrollments e WHERE e.patient_id = x.patient_id
     ORDER BY e.date_enrolled ASC, e.date_completed_or_max ASC, e.patient_program_id ASC LIMIT 1);
UPDATE temp_hiv_enrollment_picks x SET x.recent_pp_id =
    (SELECT e.patient_program_id FROM temp_hiv_enrollments e WHERE e.patient_id = x.patient_id
     ORDER BY e.date_enrolled DESC, e.patient_program_id DESC LIMIT 1);
UPDATE temp_hiv_enrollment_picks x SET x.current_pp_id =
    (SELECT e.patient_program_id FROM temp_hiv_enrollments e WHERE e.patient_id = x.patient_id
     ORDER BY e.date_enrolled DESC, e.date_completed_or_max DESC, e.patient_program_id DESC LIMIT 1);

UPDATE temp_patient t
INNER JOIN temp_hiv_enrollment_picks x ON x.patient_id = t.patient_id
INNER JOIN patient_program i ON i.patient_program_id = x.initial_pp_id
INNER JOIN patient_program r ON r.patient_program_id = x.recent_pp_id
INNER JOIN patient_program c ON c.patient_program_id = x.current_pp_id
LEFT OUTER JOIN location il ON il.location_id = i.location_id
LEFT OUTER JOIN location cl ON cl.location_id = c.location_id
SET t.initial_enrollment_location = il.name,
    t.patient_program_id = x.recent_pp_id,
    t.program_location_id = r.location_id,
    t.latest_enrollment_location = cl.name;

## birth address (the latest entered obs of each)
set @c_pih_city_village = concept_from_mapping('PIH','City Village');
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_city_village
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs o ON o.obs_id = l.obs_id
SET birthplace_commune = o.value_text;
set @c_pih_address3 = concept_from_mapping('PIH','Address3');
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_address3
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs o ON o.obs_id = l.obs_id
SET birthplace_sc = o.value_text;
set @c_pih_address1 = concept_from_mapping('PIH','Address1');
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_address1
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs o ON o.obs_id = l.obs_id
SET birthplace_locality = o.value_text;	
set @c_pih_state_province = concept_from_mapping('PIH','State Province');
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_state_province
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs o ON o.obs_id = l.obs_id
SET birthplace_province = o.value_text;

select encounter_type_id into @regEncId from encounter_type where uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6';
-- registration date: the earliest registration encounter's date; user entered: who created the patient's first
-- registration encounter (lowest encounter_id). One grouped pass over the registration encounters, not a lookup per
-- patient (8.4 ran the per-patient subqueries about twice as slowly as 5.6).
update temp_patient t
inner join (
    select patient_id, min(encounter_datetime) as first_datetime, min(encounter_id) as first_encounter_id
    from encounter
    where voided = 0 and encounter_type = @regEncId
    group by patient_id
) r on r.patient_id = t.patient_id
inner join encounter e on e.encounter_id = r.first_encounter_id
left outer join temp_user_names un on un.user_id = e.creator
set t.patient_registration_date = date(r.first_datetime),
    t.user_entered = un.user_name;


set @civil_status = CONCEPT_FROM_MAPPING('PIH','CIVIL STATUS');
set @occupation = CONCEPT_FROM_MAPPING('PIH','Occupation');

-- the latest entered obs (P10)
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE 
voided = 0 AND concept_id = @civil_status 
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs m ON m.obs_id = l.obs_id
SET marital_status = CONCEPT_NAME(value_coded, 'en');

-- the latest entered obs (P10)
UPDATE temp_patient t JOIN (SELECT person_id, MAX(obs_id) obs_id FROM obs WHERE 
voided = 0 AND concept_id = @occupation
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN obs m ON m.obs_id = l.obs_id
SET occupation = CONCEPT_NAME(value_coded, 'en');

-- the latest attribute (P10)
UPDATE temp_patient t JOIN (SELECT person_id, MAX(person_attribute_id) person_attribute_id FROM person_attribute WHERE 
voided = 0 AND  person_attribute_type_id = @mothers_first_name
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN person_attribute m ON m.person_attribute_id = l.person_attribute_id
SET mothers_first_name = m.value;

-- the latest attribute (P10)
UPDATE temp_patient t JOIN (SELECT person_id, MAX(person_attribute_id) person_attribute_id FROM person_attribute WHERE
voided = 0 AND  person_attribute_type_id = @telephone_number
GROUP BY person_id) l ON l.person_id = t.patient_id JOIN person_attribute m ON m.person_attribute_id = l.person_attribute_id
SET telephone_number = m.value;

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- The health center values are copied first, so the location join only compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_hiv_health_center;
create temporary table temp_hiv_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id from person_attribute
    where voided = 0
    and person_attribute_type_id = @healthCenterAttr
    group by person_id) lpa -- the latest attribute (P10)
inner join person_attribute pa on pa.person_attribute_id = lpa.person_attribute_id;

update temp_patient t
inner join temp_hiv_health_center h on h.person_id = t.patient_id
inner join location l on l.location_id = h.value
set t.health_center = l.name,
    t.site = l.name;

# key populations
DROP TEMPORARY TABLE IF EXISTS temp_key_popn_encounter;
CREATE TEMPORARY TABLE temp_key_popn_encounter
(
patient_id      INT,
encounter_id    INT,
encounter_date  DATE,
concept_id      INT,
value_coded     INT
);

CREATE INDEX temp_key_popn_encounter_patient_id ON temp_key_popn_encounter (patient_id);
CREATE INDEX temp_key_popn_encounter_encounter_id ON temp_key_popn_encounter (encounter_id);
CREATE INDEX temp_key_popn_encounter_concept_id ON temp_key_popn_encounter (concept_id);
CREATE INDEX temp_key_popn_encounter_value_coded ON temp_key_popn_encounter (value_coded);

-- The concepts are variables, not function calls in the IN list: MySQL 8.4 then reads just these obs by concept,
-- as 5.6 does, instead of every HIV Intake encounter's obs.
SET @key_popn_msm = CONCEPT_FROM_MAPPING("CIEL", "160578");
SET @key_popn_sw = CONCEPT_FROM_MAPPING("CIEL", "160579");
SET @key_popn_pris = CONCEPT_FROM_MAPPING("CIEL", "156761");
SET @key_popn_trans = CONCEPT_FROM_MAPPING("PIH", "11561");
SET @key_popn_iv = CONCEPT_FROM_MAPPING("CIEL", "105");
INSERT INTO  temp_key_popn_encounter (patient_id, encounter_id, encounter_date, concept_id, value_coded)
SELECT patient_id, e.encounter_id, DATE(encounter_datetime), concept_id, value_coded
FROM encounter e
INNER JOIN obs o
	ON e.voided = 0
	AND o.voided = 0
	AND encounter_type = @hiv_initial_encounter_type
    AND o.concept_id IN (@key_popn_msm, @key_popn_sw, @key_popn_pris, @key_popn_trans, @key_popn_iv)
	AND e.encounter_id = o.encounter_id;

-- Each stage table below takes the value from the latest encounter on the latest date (highest encounter_id), and in it
-- the latest entered obs (highest obs_id): temp_key_popn_encounter has no obs_id, so the obs is picked here (P10)
DROP TEMPORARY TABLE IF EXISTS temp_key_popn_obs;
CREATE TEMPORARY TABLE temp_key_popn_obs
SELECT o.encounter_id, o.concept_id, MAX(o.obs_id) obs_id
FROM obs o
WHERE o.voided = 0
AND o.concept_id IN (@key_popn_msm, @key_popn_sw, @key_popn_pris, @key_popn_trans, @key_popn_iv)
GROUP BY o.encounter_id, o.concept_id;
CREATE INDEX temp_key_popn_obs_ec ON temp_key_popn_obs (encounter_id, concept_id);

## create a staging table to hold the maximum encounter_dates per patient
##
DROP TEMPORARY TABLE IF EXISTS temp_stage_key_popn_msm;
CREATE TEMPORARY TABLE temp_stage_key_popn_msm
(
patient_id      INT,
encounter_date  DATE,
concept_id      INT,
patient_msm     VARCHAR(11)
);

CREATE INDEX temp_stage_key_popn_msm_patient_id ON temp_stage_key_popn_msm (patient_id);
CREATE INDEX temp_stage_key_popn_msm_concept_id ON temp_stage_key_popn_msm (concept_id);

INSERT INTO temp_stage_key_popn_msm(patient_id, encounter_date, concept_id)
SELECT patient_id, MAX(encounter_date), concept_id FROM temp_key_popn_encounter WHERE concept_id = @key_popn_msm GROUP BY patient_id;

set @c_ciel_160578 = concept_from_mapping('CIEL','160578');
UPDATE temp_stage_key_popn_msm msm INNER JOIN (SELECT patient_id, encounter_date, MAX(encounter_id) encounter_id FROM temp_key_popn_encounter WHERE concept_id = @c_ciel_160578
GROUP BY patient_id, encounter_date) tkpe ON msm.patient_id = tkpe.patient_id AND msm.encounter_date = tkpe.encounter_date
INNER JOIN temp_key_popn_obs ko ON ko.encounter_id = tkpe.encounter_id AND ko.concept_id = @key_popn_msm
INNER JOIN obs o ON o.obs_id = ko.obs_id
SET patient_msm = CONCEPT_NAME(o.value_coded, 'en');

##
DROP TEMPORARY TABLE IF EXISTS temp_stage_key_popn_sw;
CREATE TEMPORARY TABLE temp_stage_key_popn_sw
(
patient_id      INT,
encounter_date  DATE,
concept_id      INT,
patient_sw      VARCHAR(11)
);

CREATE INDEX temp_stage_key_popn_sw_patient_id ON temp_stage_key_popn_sw (patient_id);
CREATE INDEX temp_stage_key_popn_sw_concept_id ON temp_stage_key_popn_sw (concept_id);

INSERT INTO temp_stage_key_popn_sw(patient_id, encounter_date, concept_id)
SELECT patient_id, MAX(encounter_date), concept_id FROM temp_key_popn_encounter WHERE concept_id = @key_popn_sw GROUP BY patient_id;

set @c_ciel_160579 = concept_from_mapping('CIEL','160579');
UPDATE temp_stage_key_popn_sw sw INNER JOIN (SELECT patient_id, encounter_date, MAX(encounter_id) encounter_id FROM temp_key_popn_encounter WHERE concept_id = @c_ciel_160579
GROUP BY patient_id, encounter_date) tkpe ON sw.patient_id = tkpe.patient_id AND sw.encounter_date = tkpe.encounter_date
INNER JOIN temp_key_popn_obs ko ON ko.encounter_id = tkpe.encounter_id AND ko.concept_id = @key_popn_sw
INNER JOIN obs o ON o.obs_id = ko.obs_id
SET patient_sw = CONCEPT_NAME(o.value_coded, 'en');

##
DROP TEMPORARY TABLE IF EXISTS temp_stage_key_popn_pris;
CREATE TEMPORARY TABLE temp_stage_key_popn_pris
(
patient_id      INT,
encounter_date  DATE,
concept_id      INT,
patient_pris    VARCHAR(11)
);

CREATE INDEX temp_stage_key_popn_pris_patient_id ON temp_stage_key_popn_pris (patient_id);
CREATE INDEX temp_stage_key_popn_pris_concept_id ON temp_stage_key_popn_pris (concept_id);

INSERT INTO temp_stage_key_popn_pris(patient_id, encounter_date, concept_id)
SELECT patient_id, MAX(encounter_date), concept_id FROM temp_key_popn_encounter WHERE concept_id = @key_popn_pris GROUP BY patient_id;

set @c_ciel_156761 = concept_from_mapping('CIEL','156761');
UPDATE temp_stage_key_popn_pris pris INNER JOIN (SELECT patient_id, encounter_date, MAX(encounter_id) encounter_id FROM temp_key_popn_encounter WHERE concept_id = @c_ciel_156761
GROUP BY patient_id, encounter_date) tkpe ON pris.patient_id = tkpe.patient_id AND pris.encounter_date = tkpe.encounter_date
INNER JOIN temp_key_popn_obs ko ON ko.encounter_id = tkpe.encounter_id AND ko.concept_id = @key_popn_pris
INNER JOIN obs o ON o.obs_id = ko.obs_id
SET patient_pris = CONCEPT_NAME(o.value_coded, 'en');

####
DROP TEMPORARY TABLE IF EXISTS temp_stage_key_popn_trans;
CREATE TEMPORARY TABLE temp_stage_key_popn_trans
(
patient_id      INT,
encounter_date  DATE,
concept_id      INT,
patient_trans   VARCHAR(11)
);

CREATE INDEX temp_stage_key_popn_trans_patient_id ON temp_stage_key_popn_trans (patient_id);
CREATE INDEX temp_stage_key_popn_trans_concept_id ON temp_stage_key_popn_trans (concept_id);

INSERT INTO temp_stage_key_popn_trans(patient_id, encounter_date, concept_id)
SELECT patient_id, MAX(encounter_date), concept_id FROM temp_key_popn_encounter WHERE concept_id = @key_popn_trans GROUP BY patient_id;

set @c_pih_11561 = concept_from_mapping('PIH','11561');
UPDATE temp_stage_key_popn_trans trans INNER JOIN (SELECT patient_id, encounter_date, MAX(encounter_id) encounter_id FROM temp_key_popn_encounter WHERE concept_id = @c_pih_11561
GROUP BY patient_id, encounter_date) tkpe ON trans.patient_id = tkpe.patient_id AND trans.encounter_date = tkpe.encounter_date
INNER JOIN temp_key_popn_obs ko ON ko.encounter_id = tkpe.encounter_id AND ko.concept_id = @key_popn_trans
INNER JOIN obs o ON o.obs_id = ko.obs_id
SET patient_trans = CONCEPT_NAME(o.value_coded, 'en');

###
DROP TEMPORARY TABLE IF EXISTS temp_stage_key_popn_iv;
CREATE TEMPORARY TABLE temp_stage_key_popn_iv
(
patient_id      INT,
encounter_date  DATE,
concept_id      INT,
patient_idu     VARCHAR(11)
);

CREATE INDEX temp_stage_key_popn_iv_patient_id ON temp_stage_key_popn_iv (patient_id);
CREATE INDEX temp_stage_key_popn_iv_concept_id ON temp_stage_key_popn_iv (concept_id);

INSERT INTO temp_stage_key_popn_iv(patient_id, encounter_date, concept_id)
SELECT patient_id, MAX(encounter_date), concept_id FROM temp_key_popn_encounter WHERE concept_id = @key_popn_iv GROUP BY patient_id;

set @c_ciel_105 = concept_from_mapping('CIEL','105');
UPDATE temp_stage_key_popn_iv iv INNER JOIN (SELECT patient_id, encounter_date, MAX(encounter_id) encounter_id FROM temp_key_popn_encounter WHERE concept_id = @c_ciel_105
GROUP BY patient_id, encounter_date) tkpe ON iv.patient_id = tkpe.patient_id AND iv.encounter_date = tkpe.encounter_date
INNER JOIN temp_key_popn_obs ko ON ko.encounter_id = tkpe.encounter_id AND ko.concept_id = @key_popn_iv
INNER JOIN obs o ON o.obs_id = ko.obs_id
SET patient_idu = CONCEPT_NAME(o.value_coded, 'en');

## key population final table with the latest data
DROP TEMPORARY TABLE IF EXISTS temp_key_popn;
CREATE TEMPORARY TABLE temp_key_popn(
    patient_id      INT,
    patient_msm     VARCHAR(11),
    patient_sw      VARCHAR(11),
    patient_pris    VARCHAR(11),
    patient_trans   VARCHAR(11),
    patient_idu     VARCHAR(11)
);

CREATE INDEX temp_key_popn_patient_id ON temp_key_popn (patient_id);

INSERT INTO temp_key_popn (patient_id , patient_msm, patient_sw, patient_pris, patient_trans, patient_idu )
SELECT DISTINCT(tkpe.patient_id), patient_msm, patient_sw, patient_pris, patient_trans, patient_idu
FROM temp_key_popn_encounter tkpe
LEFT JOIN temp_stage_key_popn_msm 	msm ON tkpe.patient_id = msm.patient_id
LEFT JOIN temp_stage_key_popn_sw 	sw ON tkpe.patient_id = sw.patient_id
LEFT JOIN temp_stage_key_popn_pris 	pris ON tkpe.patient_id = pris.patient_id
LEFT JOIN temp_stage_key_popn_trans trans ON tkpe.patient_id = trans.patient_id
LEFT JOIN temp_stage_key_popn_iv iv ON tkpe.patient_id = iv.patient_id;

UPDATE temp_patient tp INNER JOIN temp_key_popn tkp ON tp.patient_id = tkp.patient_id
SET tp.patient_msm = tkp.patient_msm,
	tp.patient_sw = tkp.patient_sw,
	tp.patient_pris = tkp.patient_pris,
	tp.patient_trans = tkp.patient_trans,
	tp.patient_idu = tkp.patient_idu;

# Dead
UPDATE temp_patient tp INNER JOIN person p ON tp.patient_id = p.person_id
SET tp.dead = IF(p.dead = 1, "Y", NULL);

# Date of death
UPDATE temp_patient tp INNER JOIN person p ON tp.patient_id = p.person_id AND p.dead = 1
SET tp.death_date = DATE(p.death_date);

# Cause of death
UPDATE temp_patient tp INNER JOIN person p ON tp.patient_id = p.person_id AND p.dead = 1
SET tp.cause_of_death = CONCEPT_NAME(p.cause_of_death, 'en');

# Cause of death non coded
UPDATE temp_patient tp INNER JOIN person p ON tp.patient_id = p.person_id AND p.dead = 1
SET tp.cause_of_death_non_coded = p.cause_of_death_non_coded;

### ovc parent
DROP TEMPORARY TABLE IF EXISTS temp_ovc_parent;
CREATE TEMPORARY TABLE temp_ovc_parent(
    patient_id                  INT,
    encounter_id                INT,
    contact_construct_obs_id    INT,
    parent_firstname            VARCHAR(255),
    parent_lastname             VARCHAR(255),
    parent_relationship         VARCHAR(50)
);

CREATE INDEX temp_ovc_parent_patient_id ON temp_ovc_parent (patient_id);
CREATE INDEX temp_ovc_parent_encounter_id ON temp_ovc_parent (encounter_id);

set @c_pih_contact_construct = CONCEPT_FROM_MAPPING('PIH', 'Contact construct');
INSERT INTO temp_ovc_parent(patient_id, contact_construct_obs_id) 
SELECT person_id, MAX(obs_id) FROM obs WHERE voided = 0
AND concept_id = @c_pih_contact_construct 
AND encounter_id IN (SELECT encounter_id FROM encounter WHERE voided = 0 AND encounter_type = @ovc_baseline_encounter_type)
GROUP BY person_id;

UPDATE temp_ovc_parent tp JOIN obs o ON obs_id = contact_construct_obs_id
SET tp.encounter_id = o.encounter_id;

set @c_pih_first_name = concept_from_mapping('PIH','FIRST NAME');
UPDATE temp_ovc_parent ovc JOIN (SELECT encounter_id, obs_group_id, MAX(obs_id) obs_id FROM obs
WHERE concept_id = @c_pih_first_name AND voided = 0
GROUP BY encounter_id, obs_group_id) l ON l.encounter_id = ovc.encounter_id AND l.obs_group_id = ovc.contact_construct_obs_id -- latest entered (P10)
JOIN obs o ON o.obs_id = l.obs_id
SET parent_firstname = value_text;

set @c_pih_last_name = concept_from_mapping('PIH','LAST NAME');
UPDATE temp_ovc_parent ovc JOIN (SELECT encounter_id, obs_group_id, MAX(obs_id) obs_id FROM obs
WHERE concept_id = @c_pih_last_name AND voided = 0
GROUP BY encounter_id, obs_group_id) l ON l.encounter_id = ovc.encounter_id AND l.obs_group_id = ovc.contact_construct_obs_id -- latest entered (P10)
JOIN obs o ON o.obs_id = l.obs_id
SET parent_lastname = value_text;

set @c_pih_relationship_of_relative_to_patient = concept_from_mapping('PIH','RELATIONSHIP OF RELATIVE TO PATIENT');
UPDATE temp_ovc_parent ovc JOIN (SELECT encounter_id, obs_group_id, MAX(obs_id) obs_id FROM obs
WHERE concept_id = @c_pih_relationship_of_relative_to_patient AND voided = 0
GROUP BY encounter_id, obs_group_id) l ON l.encounter_id = ovc.encounter_id AND l.obs_group_id = ovc.contact_construct_obs_id -- latest entered (P10)
JOIN obs o ON o.obs_id = l.obs_id
SET parent_relationship = CONCEPT_NAME(value_coded, 'en');

UPDATE temp_patient tp JOIN temp_ovc_parent o ON tp.patient_id = o.patient_id
SET
    tp.parent_firstname = o.parent_firstname,
    tp.parent_lastname = o.parent_lastname,
    tp.parent_relationship = o.parent_relationship;

DROP TEMPORARY TABLE IF EXISTS temp_socio_economics;
CREATE TEMPORARY TABLE temp_socio_economics(
	patient_id INT,
	emr_id VARCHAR(50),
	encounter_id INT,
	socio_people_in_house INT,
	socio_rooms_in_house INT,
	socio_roof_type VARCHAR(20),
	socio_floor_type VARCHAR(20),
	socio_has_latrine VARCHAR(20),
	socio_has_radio VARCHAR(20),
	socio_years_of_education VARCHAR(50),
	socio_transport_method VARCHAR(50),
	socio_transport_time VARCHAR(50),
	socio_transport_walking_time VARCHAR(50)
);

CREATE INDEX temp_socio_economics_patient_id ON temp_socio_economics (patient_id);
CREATE INDEX temp_socio_economics_encounter_id ON temp_socio_economics (encounter_id);

-- in cases where there are more than one socio economic form
-- return latest
INSERT INTO temp_socio_economics (patient_id, encounter_id)
SELECT patient_id, MAX(encounter_id) FROM encounter WHERE encounter_id IN
(SELECT encounter_id FROM encounter WHERE voided = 0 AND encounter_type = @socio_economics_encounter_type) 
AND voided = 0
GROUP BY patient_id;

-- the socio-economic answers: the encounters' obs read once (OBS_VALUE_NUMERIC and OBS_VALUE_CODED_LIST inlined)
set @c_pih_number_of_people_who_live_in_house_including_patient = CONCEPT_FROM_MAPPING('PIH', 'NUMBER OF PEOPLE WHO LIVE IN HOUSE INCLUDING PATIENT');
set @c_pih_number_of_rooms_in_house = CONCEPT_FROM_MAPPING('PIH', 'NUMBER OF ROOMS IN HOUSE');
set @c_pih_roof_material = CONCEPT_FROM_MAPPING('PIH', 'ROOF MATERIAL');
set @c_pih_1315 = CONCEPT_FROM_MAPPING('PIH', '1315');
set @c_pih_latrine = CONCEPT_FROM_MAPPING('PIH', 'Latrine');
set @c_pih_1318 = CONCEPT_FROM_MAPPING('PIH', '1318');
set @c_pih_highest_level_of_school_completed = CONCEPT_FROM_MAPPING('PIH', 'HIGHEST LEVEL OF SCHOOL COMPLETED');
set @c_pih_975 = CONCEPT_FROM_MAPPING('PIH', '975');
set @c_pih_clinic_travel_time = CONCEPT_FROM_MAPPING('PIH', 'CLINIC TRAVEL TIME');

DROP TEMPORARY TABLE IF EXISTS temp_socio_obs;
CREATE TEMPORARY TABLE temp_socio_obs
SELECT o.obs_id, o.encounter_id, o.concept_id, o.value_coded, o.value_numeric, o.date_created
FROM obs o
INNER JOIN temp_socio_economics t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0
AND o.concept_id IN (@c_pih_number_of_people_who_live_in_house_including_patient, @c_pih_number_of_rooms_in_house,
    @c_pih_roof_material, @c_pih_1315, @c_pih_latrine, @c_pih_1318, @c_pih_highest_level_of_school_completed,
    @c_pih_975, @c_pih_clinic_travel_time);
CREATE INDEX temp_socio_obs_ec ON temp_socio_obs (encounter_id, concept_id);

DROP TEMPORARY TABLE IF EXISTS temp_socio_answers;
CREATE TEMPORARY TABLE temp_socio_answers (encounter_id INT, concept_id INT, answers TEXT, PRIMARY KEY (encounter_id, concept_id));
INSERT INTO temp_socio_answers (encounter_id, concept_id, answers)
SELECT encounter_id, concept_id,
       group_concat(distinct concept_name(value_coded, 'en') order by concept_name(value_coded, 'en') separator ' | ')
FROM temp_socio_obs
WHERE value_coded IS NOT NULL
GROUP BY encounter_id, concept_id;

UPDATE temp_socio_economics t SET socio_people_in_house =
    (SELECT o.value_numeric FROM temp_socio_obs o
     WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_number_of_people_who_live_in_house_including_patient
     ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_socio_economics t SET socio_rooms_in_house =
    (SELECT o.value_numeric FROM temp_socio_obs o
     WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_number_of_rooms_in_house
     ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_roof_material
SET t.socio_roof_type = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_1315
SET t.socio_floor_type = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_latrine
SET t.socio_has_latrine = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_1318
SET t.socio_has_radio = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_highest_level_of_school_completed
SET t.socio_years_of_education = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_975
SET t.socio_transport_method = a.answers;
UPDATE temp_socio_economics t INNER JOIN temp_socio_answers a ON a.encounter_id = t.encounter_id AND a.concept_id = @c_pih_clinic_travel_time
SET t.socio_transport_time = a.answers;

DROP TEMPORARY TABLE IF EXISTS temp_socio_hiv_intake;
CREATE TEMPORARY TABLE temp_socio_hiv_intake(
patient_id INT,
emr_id VARCHAR(50),
encounter_id INT,
socio_smoker VARCHAR(50),
socio_smoker_years DOUBLE,
socio_smoker_cigarette_per_day INT,
socio_alcohol VARCHAR(50),
socio_alcohol_type TEXT,
socio_alcohol_drinks_per_day INT,
socio_alcohol_days_per_week INT
);

CREATE INDEX temp_socio_hiv_intake_patient_id ON temp_socio_hiv_intake (patient_id);
CREATE INDEX temp_socio_hiv_intake_encounter_id ON temp_socio_hiv_intake (encounter_id);

INSERT INTO temp_socio_hiv_intake (patient_id, encounter_id)
SELECT patient_id, MAX(encounter_id) FROM encounter WHERE voided = 0 AND encounter_type = @hiv_initial_encounter_type
GROUP BY patient_id;


-- note that I noticed that the following statements for socio indicators in the intake form were very slow.
-- to alleviate this, I loaded all of the obs for the encounters in the "unhealthy habits" set into a smaller temp table.
-- all of the columns are populated from that table 
set @c_pih_11950 = concept_from_mapping('PIH','11950');
DROP TEMPORARY TABLE IF EXISTS temp_hiv_intake_obs;
create temporary table temp_hiv_intake_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments 
from obs o
inner join temp_socio_hiv_intake t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id in
	(select concept_id from concept_set cs where cs.concept_set = @c_pih_11950)
;

CREATE INDEX temp_hiv_intake_obs_ei ON temp_hiv_intake_obs (encounter_id);

-- the latest entered obs (highest obs_id) of each concept per encounter, so each update below matches one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_hiv_intake_obs_latest;
create temporary table temp_hiv_intake_obs_latest
select encounter_id, concept_id, max(obs_id) obs_id from temp_hiv_intake_obs group by encounter_id, concept_id;
CREATE INDEX temp_hiv_intake_obs_latest_ec ON temp_hiv_intake_obs_latest (encounter_id, concept_id);

set @c_pih_history_of_tobacco_use = concept_from_mapping('PIH','HISTORY OF TOBACCO USE');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_pih_history_of_tobacco_use
inner join obs o on o.obs_id = l.obs_id
set socio_smoker = concept_name(o.value_coded, 'en');

set @c_ciel_159931 = concept_from_mapping('CIEL','159931');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_ciel_159931
inner join obs o on o.obs_id = l.obs_id
set socio_smoker_years = o.value_numeric;

set @c_pih_11949 = concept_from_mapping('PIH','11949');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_pih_11949
inner join obs o on o.obs_id = l.obs_id
set socio_smoker_cigarette_per_day = o.value_numeric;

set @c_pih_history_of_alcohol_use = concept_from_mapping('PIH','HISTORY OF ALCOHOL USE');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_pih_history_of_alcohol_use
inner join obs o on o.obs_id = l.obs_id
set socio_alcohol = concept_name(o.value_coded, 'en');

set @c_pih_3342 = concept_from_mapping('PIH','3342');
set @c_pih_other = concept_from_mapping('PIH','OTHER');
update temp_socio_hiv_intake t
inner join (select encounter_id, max(obs_id) obs_id from temp_hiv_intake_obs
	where concept_id = @c_pih_3342
	and value_coded = @c_pih_other
	group by encounter_id) l on l.encounter_id = t.encounter_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set socio_alcohol_type = o.comments;

set @c_pih_alcoholic_drinks_per_day = concept_from_mapping('PIH','ALCOHOLIC DRINKS PER DAY');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_pih_alcoholic_drinks_per_day
inner join obs o on o.obs_id = l.obs_id
set socio_alcohol_drinks_per_day = o.value_numeric;

set @c_pih_number_of_days_per_week_alcohol_is_used = concept_from_mapping('PIH','NUMBER OF DAYS PER WEEK ALCOHOL IS USED');
update temp_socio_hiv_intake t
inner join temp_hiv_intake_obs_latest l on l.encounter_id = t.encounter_id
	and l.concept_id = @c_pih_number_of_days_per_week_alcohol_is_used
inner join obs o on o.obs_id = l.obs_id
set socio_alcohol_days_per_week = o.value_numeric;

DROP TEMPORARY TABLE IF EXISTS temp_hiv_vitals_weight;
CREATE TEMPORARY TABLE temp_hiv_vitals_weight (
person_id INT,
encounter_id INT, 
last_weight DOUBLE,
last_weight_date DATE
); 

CREATE INDEX temp_hiv_vitals_weight_patient_id ON temp_hiv_vitals_weight (person_id);
CREATE INDEX temp_hiv_vitals_weight_encounter_id ON temp_hiv_vitals_weight (encounter_id);

-- One pass over obs for every weight obs; the latest encounter per patient and its value come from that copy.
-- A per-row lookup into obs itself is far slower on MySQL 8.4.
SET @weight_kg = CONCEPT_FROM_MAPPING('PIH', 'WEIGHT (KG)');
DROP TEMPORARY TABLE IF EXISTS temp_weight_obs;
CREATE TEMPORARY TABLE temp_weight_obs
SELECT person_id, encounter_id, obs_id, date_created, value_numeric FROM obs WHERE voided = 0 AND concept_id = @weight_kg;
CREATE INDEX temp_weight_obs_ei ON temp_weight_obs (encounter_id, date_created, obs_id);

INSERT INTO temp_hiv_vitals_weight (person_id, encounter_id)
SELECT person_id, MAX(encounter_id) FROM temp_weight_obs GROUP BY person_id;

UPDATE temp_hiv_vitals_weight t SET last_weight = (SELECT o.value_numeric FROM temp_weight_obs o
    WHERE o.encounter_id = t.encounter_id ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_hiv_vitals_weight t INNER JOIN encounter e ON e.encounter_id = t.encounter_id AND e.voided = 0
SET t.last_weight_date = DATE(e.encounter_datetime);

DROP TEMPORARY TABLE IF EXISTS temp_hiv_vitals_height;
CREATE TEMPORARY TABLE temp_hiv_vitals_height (
person_id INT,
encounter_id INT, 
last_height DOUBLE,
last_height_date DATE
); 

CREATE INDEX temp_hiv_vitals_height_patient_id ON temp_hiv_vitals_height (person_id);
CREATE INDEX temp_hiv_vitals_height_encounter_id ON temp_hiv_vitals_height (encounter_id);

-- As for weight above
SET @height_cm = CONCEPT_FROM_MAPPING('PIH', 'HEIGHT (CM)');
DROP TEMPORARY TABLE IF EXISTS temp_height_obs;
CREATE TEMPORARY TABLE temp_height_obs
SELECT person_id, encounter_id, obs_id, date_created, value_numeric FROM obs WHERE voided = 0 AND concept_id = @height_cm;
CREATE INDEX temp_height_obs_ei ON temp_height_obs (encounter_id, date_created, obs_id);

INSERT INTO temp_hiv_vitals_height (person_id, encounter_id)
SELECT person_id, MAX(encounter_id) FROM temp_height_obs GROUP BY person_id;

UPDATE temp_hiv_vitals_height t SET last_height = (SELECT o.value_numeric FROM temp_height_obs o
    WHERE o.encounter_id = t.encounter_id ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_hiv_vitals_height t INNER JOIN encounter e ON e.encounter_id = t.encounter_id AND e.voided = 0
SET t.last_height_date = DATE(e.encounter_datetime);

-- last_visit_date
### For this section, putting into account restrospective data entry,
### thus using max(encounter_date) instead of max(encounter_id)
DROP TEMPORARY TABLE IF EXISTS temp_hiv_last_visits;
CREATE TEMPORARY TABLE temp_hiv_last_visits (
patient_id INT,
last_visit_date DATETIME
);

CREATE INDEX temp_hiv_last_visits_patient_id ON temp_hiv_last_visits (patient_id);

INSERT INTO temp_hiv_last_visits (patient_id, last_visit_date)
SELECT patient_id, MAX(encounter_datetime) FROM encounter WHERE voided = 0
AND encounter_id IN (SELECT encounter_id FROM encounter WHERE encounter_type IN (@hiv_initial_encounter_type, @hiv_followup_encounter_type) AND voided = 0)
GROUP BY patient_id;

-- next_visit_date
### For this section, putting into account restrospective data entry, 
### thus using max(encounter_date) instead of max(encounter_id)
DROP TEMPORARY TABLE IF EXISTS temp_hiv_next_visit_date;
CREATE TEMPORARY TABLE temp_hiv_next_visit_date
(
person_id INT,
next_visit_date DATETIME,
days_late_to_visit DOUBLE
);
set @c_pih_return_visit_date = CONCEPT_FROM_MAPPING("PIH", "RETURN VISIT DATE");
INSERT INTO temp_hiv_next_visit_date (person_id, next_visit_date)
SELECT person_id, MAX(value_datetime) FROM obs WHERE voided = 0 AND concept_id = @c_pih_return_visit_date
AND encounter_id IN (SELECT encounter_id FROM encounter WHERE encounter_type IN (@hiv_initial_encounter_type, @hiv_followup_encounter_type) AND voided = 0) GROUP BY person_id;

CREATE INDEX temp_hiv_next_visit_date_pid ON temp_hiv_next_visit_date(person_id);

UPDATE temp_hiv_next_visit_date t SET days_late_to_visit =  TIMESTAMPDIFF(DAY, next_visit_date, NOW());

--
DROP TABLE IF EXISTS temp_hiv_diagnosis_date;
CREATE TEMPORARY TABLE temp_hiv_diagnosis_date
(
person_id INT,
encounter_id INT,
hiv_diagnosis_date DATE
);

CREATE INDEX temp_hiv_diagnosis_date_person_id ON temp_hiv_diagnosis_date (person_id);
CREATE INDEX temp_hiv_diagnosis_date_encounter_id ON temp_hiv_diagnosis_date (encounter_id);

set @c_ciel_164400 = CONCEPT_FROM_MAPPING('CIEL', '164400');
INSERT INTO temp_hiv_diagnosis_date (person_id, encounter_id, hiv_diagnosis_date)
SELECT person_id, encounter_id, DATE(MIN(value_datetime)) FROM obs WHERE voided = 0 AND
concept_id = @c_ciel_164400 GROUP BY person_id;

DROP TABLE IF EXISTS temp_hiv_dispensing;
CREATE TEMPORARY TABLE temp_hiv_dispensing
(
person_id INT,
latest_encounter INT,
last_pickup_date DATE,
last_pickup_months_dispensed DOUBLE,
last_pickup_treatment_line VARCHAR(5),
next_pickup_date DATE,
days_late_to_pickup DOUBLE,
agent TEXT
);

CREATE INDEX temp_hiv_dispensing_person_id ON temp_hiv_dispensing (person_id);
CREATE INDEX temp_hiv_dispensing_latest_encounter ON temp_hiv_dispensing (latest_encounter);

set @c_pih_1535 = CONCEPT_FROM_MAPPING('PIH', '1535');
INSERT INTO temp_hiv_dispensing (person_id)
SELECT person_id FROM 
obs WHERE voided = 0 AND
concept_id = @c_pih_1535 AND encounter_id IN (SELECT encounter_id FROM encounter
WHERE voided = 0 AND encounter_type = @hiv_dispensing_encounter)
-- AND value_coded IN (CONCEPT_FROM_MAPPING('PIH', '3013') , CONCEPT_FROM_MAPPING('PIH', '2848'))
GROUP BY person_id;

-- The latest dispensing encounter (latest encounter_datetime, then highest encounter_id) and its date. This used to
-- take the date of the patient's latest encounter of any type, and then look for a dispensing encounter at exactly
-- that datetime, compared with the DATE column (so at midnight): when the two differed, latest_encounter was left
-- empty, and with it the fields below. Grouped passes over the dispensing encounters, not a lookup per patient.
UPDATE temp_hiv_dispensing t
INNER JOIN (
    SELECT e.patient_id, MAX(e.encounter_id) AS encounter_id
    FROM encounter e
    INNER JOIN (
        SELECT patient_id, MAX(encounter_datetime) AS last_datetime
        FROM encounter
        WHERE voided = 0 AND encounter_type = @hiv_dispensing_encounter
        GROUP BY patient_id
    ) l ON l.patient_id = e.patient_id AND l.last_datetime = e.encounter_datetime
    WHERE e.voided = 0 AND e.encounter_type = @hiv_dispensing_encounter
    GROUP BY e.patient_id
) x ON x.patient_id = t.person_id
INNER JOIN encounter le ON le.encounter_id = x.encounter_id
SET t.latest_encounter = le.encounter_id,
    t.last_pickup_date = DATE(le.encounter_datetime);

-- the latest dispensing encounters' obs, read once (OBS_VALUE_NUMERIC and OBS_VALUE_CODED_LIST inlined)
set @c_pih_3102 = CONCEPT_FROM_MAPPING('PIH', '3102');
set @c_ciel_166073 = CONCEPT_FROM_MAPPING('CIEL', '166073');
SET @agent_concept = CONCEPT_FROM_MAPPING('CIEL', '164141');
DROP TEMPORARY TABLE IF EXISTS temp_last_pickup_obs;
CREATE TEMPORARY TABLE temp_last_pickup_obs
SELECT o.obs_id, o.encounter_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text, o.date_created
FROM obs o
INNER JOIN temp_hiv_dispensing t ON t.latest_encounter = o.encounter_id
WHERE o.voided = 0
AND o.concept_id IN (@c_pih_3102, @c_ciel_166073, @agent_concept);
CREATE INDEX temp_last_pickup_obs_ec ON temp_last_pickup_obs (encounter_id, concept_id);

UPDATE temp_hiv_dispensing t SET last_pickup_months_dispensed =
    (SELECT o.value_numeric FROM temp_last_pickup_obs o
     WHERE o.encounter_id = t.latest_encounter AND o.concept_id = @c_pih_3102
     ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

DROP TEMPORARY TABLE IF EXISTS temp_last_pickup_line;
CREATE TEMPORARY TABLE temp_last_pickup_line (encounter_id INT PRIMARY KEY, answers TEXT);
INSERT INTO temp_last_pickup_line (encounter_id, answers)
SELECT encounter_id,
       group_concat(distinct concept_name(value_coded, 'en') order by concept_name(value_coded, 'en') separator ' | ')
FROM temp_last_pickup_obs
WHERE concept_id = @c_ciel_166073
AND value_coded IS NOT NULL
GROUP BY encounter_id;

UPDATE temp_hiv_dispensing t INNER JOIN temp_last_pickup_line l ON l.encounter_id = t.latest_encounter
SET t.last_pickup_treatment_line = l.answers;

SET @next_pickup_concept = CONCEPT_FROM_MAPPING('CIEL', '5096');
-- the latest entered obs (highest obs_id) if the encounter has more than one (P10)
UPDATE temp_hiv_dispensing t INNER JOIN (SELECT encounter_id, MAX(obs_id) obs_id FROM obs WHERE voided = 0 AND concept_id = @next_pickup_concept
GROUP BY encounter_id) l ON l.encounter_id = t.latest_encounter
INNER JOIN obs o ON o.obs_id = l.obs_id
SET t.next_pickup_date = DATE(o.value_datetime);
UPDATE temp_hiv_dispensing t SET days_late_to_pickup = TIMESTAMPDIFF(DAY, next_pickup_date, NOW());

UPDATE temp_hiv_dispensing t SET agent = (SELECT o.value_text FROM temp_last_pickup_obs o
    WHERE o.encounter_id = t.latest_encounter AND o.concept_id = @agent_concept ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

-- initial art dispensing info
set @arv1 = CONCEPT_FROM_MAPPING('PIH', '3013');
set @arv2 = CONCEPT_FROM_MAPPING('PIH', '2848');
set @arv3 = CONCEPT_FROM_MAPPING('PIH', '13960');
-- INSERT INTO temp_art_dispensing (person_id, art_dispensing_obs_id)
-- will be one row per dispensing construct 
DROP TEMPORARY TABLE IF EXISTS temp_art_obs;
create temporary table temp_art_obs
SELECT o.person_id, o.encounter_id, o.obs_group_id, o.value_coded, o.obs_datetime
FROM obs o
INNER JOIN encounter e ON e.encounter_id = o.encounter_id AND e.voided = 0 AND e.encounter_type = @hiv_dispensing_encounter
WHERE o.voided = 0
AND o.concept_id = @c_pih_1535
AND o.value_coded IN (@arv1, @arv2, @arv3)
;
create index temp_art_obs1 on temp_art_obs(person_id, obs_datetime);
create index temp_art_obs2 on temp_art_obs(encounter_id, value_coded);

-- first ART dispensing encounter per patient: earliest dispensing with any ARV obs
-- (ties on datetime broken by lowest encounter_id). All ARV slots are read from
-- this one encounter, so ARVs first given at a later visit are not mixed in.
DROP TEMPORARY TABLE IF EXISTS temp_min_art_obs_dates;
CREATE TEMPORARY TABLE temp_min_art_obs_dates
select person_id, min(obs_datetime) "min_obs_datetime"
from temp_art_obs
group by person_id;
create index temp_min_art_obs_dates1 on temp_min_art_obs_dates(person_id, min_obs_datetime);

DROP TEMPORARY TABLE IF EXISTS temp_first_art_encounter;
CREATE TEMPORARY TABLE temp_first_art_encounter
select o.person_id, min(o.encounter_id) "encounter_id"
from temp_art_obs o
inner join temp_min_art_obs_dates mo on mo.person_id = o.person_id
	and mo.min_obs_datetime = o.obs_datetime
group by o.person_id;
create index temp_first_art_encounter1 on temp_first_art_encounter(encounter_id);

-- one row per ARV slot on the first encounter
DROP TEMPORARY TABLE IF EXISTS temp_first_art_slots;
CREATE TEMPORARY TABLE temp_first_art_slots
select o.person_id, o.value_coded, min(o.obs_group_id) "obs_group_id", min(o.obs_datetime) "obs_datetime"
from temp_art_obs o
inner join temp_first_art_encounter fe on fe.encounter_id = o.encounter_id
group by o.person_id, o.value_coded;
create index temp_first_art_slots1 on temp_first_art_slots(person_id, value_coded);

DROP TEMPORARY TABLE IF EXISTS temp_art_summary;
CREATE TEMPORARY TABLE temp_art_summary
(patient_id 		INT(11),
arv1_obs_group_id	INT(11),
arv1_obs_date		datetime,
arv1_drug			varchar(255),
arv2_obs_group_id	INT(11),
arv2_obs_date		datetime,
arv2_drug			varchar(255),
arv3_obs_group_id	INT(11),
arv3_obs_date		datetime,
arv3_drug			varchar(255)
);

insert into temp_art_summary(patient_id)
select person_id from temp_first_art_encounter;

CREATE INDEX temp_art_summary_pid ON temp_art_summary(patient_id);

update temp_art_summary t 
inner join temp_first_art_slots s on s.person_id = t.patient_id and s.value_coded = @arv1
set t.arv1_obs_group_id = s.obs_group_id,
	t.arv1_obs_date = s.obs_datetime;

update temp_art_summary t 
inner join temp_first_art_slots s on s.person_id = t.patient_id and s.value_coded = @arv2
set t.arv2_obs_group_id = s.obs_group_id,
	t.arv2_obs_date = s.obs_datetime;

update temp_art_summary t 
inner join temp_first_art_slots s on s.person_id = t.patient_id and s.value_coded = @arv3
set t.arv3_obs_group_id = s.obs_group_id,
	t.arv3_obs_date = s.obs_datetime;

-- the drugs of each first ARV group, one grouped pass (obs_from_group_id_value_coded_list inlined)
set @c_pih_1282 = concept_from_mapping('PIH','1282');
DROP TEMPORARY TABLE IF EXISTS temp_first_art_drugs;
CREATE TEMPORARY TABLE temp_first_art_drugs (obs_group_id INT PRIMARY KEY, drugs TEXT);
INSERT INTO temp_first_art_drugs (obs_group_id, drugs)
SELECT o.obs_group_id,
       group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
FROM obs o
INNER JOIN (SELECT DISTINCT obs_group_id FROM temp_first_art_slots) s ON s.obs_group_id = o.obs_group_id
WHERE o.voided = 0
AND o.concept_id = @c_pih_1282
AND o.value_coded IS NOT NULL
GROUP BY o.obs_group_id;

update temp_art_summary t 
inner join temp_first_art_drugs d on d.obs_group_id = t.arv1_obs_group_id
set t.arv1_drug = d.drugs;

update temp_art_summary t 
inner join temp_first_art_drugs d on d.obs_group_id = t.arv2_obs_group_id
set t.arv2_drug = d.drugs;

update temp_art_summary t 
inner join temp_first_art_drugs d on d.obs_group_id = t.arv3_obs_group_id
set t.arv3_drug = d.drugs;

update temp_patient t 
inner join temp_art_summary tas on tas.patient_id = t.patient_id
set art_dispensing_start_date = COALESCE(arv1_obs_date, arv2_obs_date, arv3_obs_date),
	first_art_dispensing_regimen = CONCAT_WS(',', tas.arv1_drug, tas.arv2_drug, tas.arv3_drug);



-- hiv art orders
DROP TABLE IF EXISTS temp_hiv_art;
CREATE TEMPORARY TABLE temp_hiv_art
(
patient_id INT,
order_id INT,
art_start_date DATE,
initial_art_regimen TEXT,
art_regimen TEXT
);

CREATE INDEX temp_hiv_art_patient ON temp_hiv_art (patient_id);

set @ART_order_reason = concept_from_mapping( 'CIEL','138405');

-- the first ART order (by date_activated, date_created, order_id) for each patient
-- (a GROUP BY over an ordered derived table picks that row only on MySQL 5.6, not on 5.7 or later)
-- the ART orders, read once
DROP TEMPORARY TABLE IF EXISTS temp_art_orders;
CREATE TEMPORARY TABLE temp_art_orders
(patient_id INT, order_id INT, date_activated DATETIME, date_created DATETIME, concept_id INT, date_stopped DATETIME, voided TINYINT,
 INDEX (patient_id, date_activated, date_created, order_id));
INSERT INTO temp_art_orders (patient_id, order_id, date_activated, date_created, concept_id, date_stopped, voided)
SELECT o.patient_id, o.order_id, o.date_activated, o.date_created, o.concept_id, o.date_stopped, o.voided
FROM orders o
WHERE o.order_reason = @ART_order_reason
AND o.voided = 0;

INSERT INTO temp_hiv_art (patient_id)
	SELECT DISTINCT patient_id FROM temp_art_orders
;

UPDATE temp_hiv_art t SET t.order_id =
	(SELECT o.order_id FROM temp_art_orders o
	WHERE o.patient_id = t.patient_id
	ORDER BY o.date_activated, o.date_created, o.order_id LIMIT 1);

UPDATE temp_hiv_art t INNER JOIN orders o ON o.order_id = t.order_id
SET t.art_start_date = o.date_activated,
	t.initial_art_regimen = concept_name(o.concept_id, 'en');


-- the active (not stopped) ART orders' drugs, as ActiveDrugConceptNameList
DROP TEMPORARY TABLE IF EXISTS temp_art_active_regimen;
CREATE TEMPORARY TABLE temp_art_active_regimen (patient_id INT PRIMARY KEY, art_regimen TEXT);
INSERT INTO temp_art_active_regimen (patient_id, art_regimen)
SELECT patient_id, group_concat(concept_name(concept_id, 'en') order by order_id)
FROM temp_art_orders
WHERE date_stopped IS NULL
AND voided = 0
GROUP BY patient_id;

UPDATE temp_hiv_art t INNER JOIN temp_art_active_regimen r ON r.patient_id = t.patient_id
SET t.art_regimen = r.art_regimen;

update temp_patient t 
inner join temp_hiv_art tha on tha.patient_id = t.patient_id 
set t.art_order_start_date = tha.art_start_date,
	t.initial_art_regimen_order = tha.initial_art_regimen,
	t.art_regimen = tha.art_regimen;

update temp_patient t
set art_start_date = 
	CASE WHEN art_order_start_date <= art_dispensing_start_date THEN art_order_start_date
		ELSE art_dispensing_start_date
	END ;

UPDATE temp_patient  t SET t.months_on_art = TIMESTAMPDIFF(MONTH, t.art_start_date, NOW());

update temp_patient t
set t.initial_art_regimen = 
	CASE WHEN art_order_start_date <= art_dispensing_start_date THEN initial_art_regimen_order
		ELSE first_art_dispensing_regimen
	END ;



-- 
-- partner's HIV status
-- 
drop temporary table if exists temp_partner_status;
create temporary table temp_partner_status
(tps_id							int(11) auto_increment,
patient_id						int(11),
status_datetime					datetime,
status							varchar(255),
contact_construct_obs_group_id	int(11),
PRIMARY KEY (tps_id)
);
-- tps_id follows obs_id (each insert has an order by): it breaks ties between statuses at the same
-- datetime below, so it must not depend on the order MySQL happens to return rows in.

-- add Partner HIV status observations (currently captured on HIV CT Form)
-- note that an answer of 'Partner Confirmed HIV+' is translated to 'positive' to match results from other observations below
set @c_pih_partner_confirmed_hiv = concept_from_mapping('PIH','PARTNER CONFIRMED HIV+');
set @positive_name = concept_name(concept_from_mapping('PIH','POSITIVE'), @locale);
set @c_ciel_1436 = concept_from_mapping('CIEL','1436');
insert into temp_partner_status(patient_id, status, status_datetime)
select person_id,
	CASE 
		when o.value_coded = @c_pih_partner_confirmed_hiv then @positive_name
		else concept_name(o.value_coded,@locale)
	END,
	o.obs_datetime  
from obs o 
where concept_id = @c_ciel_1436
and voided = 0
order by o.obs_id
;

-- add contact constructs where contact = partner/spouse
set @c_pih_13265 = concept_from_mapping('PIH','13265');
set @c_pih_5617 = concept_from_mapping('PIH','5617');
insert into temp_partner_status(contact_construct_obs_group_id)
select obs_group_id from obs o
where concept_id = @c_pih_13265
and o.value_coded = @c_pih_5617
and voided = 0
order by o.obs_id
;

create index temp_partner_status_cc on temp_partner_status(contact_construct_obs_group_id);

-- update partner contact constructs for HIV result
set @c_pih_2169 = concept_from_mapping('PIH','2169');
update temp_partner_status t
inner join (select obs_group_id, max(obs_id) obs_id from obs
	where concept_id = @c_pih_2169
	and voided = 0
	and obs_group_id is not null
	group by obs_group_id) l on l.obs_group_id = t.contact_construct_obs_group_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set t.patient_id = o.person_id,
	t.status_datetime = o.obs_datetime ,
	t.status = concept_name(o.value_coded,@locale)
;	


	-- join in most recent result into main patient temp table
drop temporary table if exists temp_partner_status2;
create temporary table temp_partner_status2
select tps_id, patient_id, status_datetime, status from temp_partner_status;

create index temp_partner_status2_c1 on temp_partner_status2(patient_id, status_datetime);

-- each patient's latest status, found once per patient (P4)
drop temporary table if exists temp_partner_status_latest;
create temporary table temp_partner_status_latest (patient_id int primary key, tps_id int);
insert into temp_partner_status_latest (patient_id, tps_id)
select p.patient_id,
	(select tps2.tps_id from temp_partner_status2 tps2
	where tps2.patient_id = p.patient_id 
	order by tps2.status_datetime desc, tps2.tps_id desc limit 1)
from (select distinct patient_id from temp_partner_status where patient_id is not null) p;

update temp_patient t 
inner join temp_partner_status_latest l on l.patient_id = t.patient_id
inner join temp_partner_status tps on tps.tps_id = l.tps_id
set t.partner_hiv_status = tps.status;

update temp_patient t
set t.biometrics_code =
      (select i.identifier from temp_patient_identifiers i
        where i.patient_id = t.patient_id and i.id_kind = 'bio'
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- the latest identifier row (highest patient_identifier_id) with that code, found per patient first (P10);
-- only the patient's own non-voided biometrics identifiers (temp_patient_identifiers, kind 'bio')
drop temporary table if exists temp_biometrics_identifier;
create temporary table temp_biometrics_identifier (patient_id int, patient_identifier_id int, index (patient_id));
insert into temp_biometrics_identifier (patient_id, patient_identifier_id)
select t.patient_id, max(i.patient_identifier_id)
from temp_patient t
inner join temp_patient_identifiers i on i.patient_id = t.patient_id
  and i.id_kind = 'bio'
  and i.identifier = t.biometrics_code
group by t.patient_id;

update temp_patient 
inner join temp_biometrics_identifier bi on bi.patient_id = temp_patient.patient_id
inner join patient_identifier pid on pid.patient_identifier_id = bi.patient_identifier_id
left outer join temp_user_names un on un.user_id = pid.creator
set biometrics_collected = 1,
    latest_biometrics_collection_date = pid.date_created,
    biometrics_collector = un.user_name;
   
update temp_patient set  biometrics_collected = 0, biometrics_collector = null where biometrics_collected is null;


-- the latest program enrollment ended by a transfer (by date_enrolled, then patient_program_id)
-- (joining an ordered derived table picks that row only on MySQL 5.6, not on 5.7 or later)
-- Found per patient first: a subquery in the join condition itself is run for every pair of rows.
-- The enrollments ended by a transfer are read once, and each patient's latest picked from that copy.
drop temporary table if exists temp_transfer_programs;
create temporary table temp_transfer_programs (patient_id int, date_enrolled datetime, patient_program_id int,
    index (patient_id, date_enrolled, patient_program_id));
insert into temp_transfer_programs (patient_id, date_enrolled, patient_program_id)
select p.patient_id, p.date_enrolled, p.patient_program_id
from patient_program p
where p.outcome_concept_id = @transfer_to_zl
  and p.voided = 0;

drop temporary table if exists temp_latest_transfer_program;
create temporary table temp_latest_transfer_program (patient_id int primary key, patient_program_id int);
insert into temp_latest_transfer_program (patient_id)
select distinct patient_id from temp_transfer_programs;
update temp_latest_transfer_program x set x.patient_program_id =
    (select p.patient_program_id from temp_transfer_programs p
    where p.patient_id = x.patient_id
    order by p.date_enrolled desc, p.patient_program_id desc limit 1);

update temp_patient t
inner join temp_latest_transfer_program x on x.patient_id = t.patient_id
inner join patient_program latest_transfer_program
on latest_transfer_program.patient_program_id = x.patient_program_id
left outer join location tl on tl.location_id = latest_transfer_program.location_id
SET
    t.transfer_from_location = tl.name,
    t.transfer_from_date = latest_transfer_program.date_completed;

### Final Query
SELECT 
t.zl_emr_id,
t.hivemr_v1_id,
t.hiv_dossier_id,
t.given_name,
t.family_name,
t.nickname,
t.gender,
t.birthdate,
t.age,
t.birthplace_commune,
t.birthplace_sc,
t.birthplace_locality,
t.birthplace_province,
t.patient_registration_date,
t.user_entered,
t.initial_enrollment_location,
t.latest_enrollment_location,
t.marital_status,
t.occupation,
tehd.agent,
t.mothers_first_name,
t.telephone_number,
t.health_center,
t.site,
t.address,
t.department,
t.commune,
t.section_communal,
t.locality,
t.street_landmark,
t.dead,
t.death_date,
t.cause_of_death,
t.cause_of_death_non_coded,
t.patient_msm,
t.patient_sw,
t.patient_pris,
t.patient_trans,
t.patient_idu,
t.parent_firstname,
t.parent_lastname,
t.parent_relationship,
t.partner_hiv_status,
tse.socio_people_in_house,
tse.socio_rooms_in_house,
tse.socio_roof_type,
tse.socio_floor_type,
tse.socio_has_latrine,
tse.socio_has_radio,
tse.socio_years_of_education,
tse.socio_transport_method,
tse.socio_transport_time,
tse.socio_transport_walking_time,
ts.socio_smoker,
ts.socio_smoker_years,
ts.socio_smoker_cigarette_per_day,
ts.socio_alcohol,
ts.socio_alcohol_type,
ts.socio_alcohol_drinks_per_day,
ts.socio_alcohol_days_per_week,
tsw.last_weight,
tsw.last_weight_date,
tsh.last_height,
tsh.last_height_date,
DATE(tsv.last_visit_date),
DATE(tsd.next_visit_date),
IF(tsd.days_late_to_visit > 0, days_late_to_visit, 0) days_late_to_visit, 
thd.hiv_diagnosis_date,
t.art_dispensing_start_date,
t.first_art_dispensing_regimen,
t.art_order_start_date,
t.initial_art_regimen_order,
t.art_start_date,
t.months_on_art,
t.initial_art_regimen,
t.art_regimen,
tehd.last_pickup_date,
tehd.last_pickup_months_dispensed,
tehd.last_pickup_treatment_line,
tehd.next_pickup_date,
IF(tehd.days_late_to_pickup > 0, tehd.days_late_to_pickup, 0) days_late_to_pickup,
t.biometrics_collected,
t.latest_biometrics_collection_date,
t.biometrics_collector,
t.biometrics_code,
t.transfer_from_location,
t.transfer_from_date
FROM temp_patient t 
LEFT JOIN temp_socio_economics tse ON t.patient_id = tse.patient_id
LEFT JOIN temp_socio_hiv_intake ts ON t.patient_id = ts.patient_id
LEFT JOIN temp_hiv_vitals_weight tsw ON t.patient_id = tsw.person_id
LEFT JOIN temp_hiv_vitals_height tsh ON t.patient_id = tsh.person_id
LEFT JOIN temp_hiv_last_visits tsv ON t.patient_id = tsv.patient_id
LEFT JOIN temp_hiv_next_visit_date tsd ON t.patient_id = tsd.person_id
LEFT JOIN temp_hiv_diagnosis_date thd ON t.patient_id = thd.person_id
LEFT JOIN temp_hiv_dispensing tehd ON tehd.person_id = t.patient_id
;
