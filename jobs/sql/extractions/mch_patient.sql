SET sql_safe_updates = 0;
SET @mch_patient_program_id = (SELECT program_id FROM program WHERE uuid = '41a2715e-8a14-11e8-9a94-a6cf71072f73');
SET @mch_encounter = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'd83e98fd-dc7b-420f-aa3f-36f648b4483d');
SET @delivery = (SELECT encounter_type_id FROM encounter_type WHERE uuid = '00e5ebb2-90ec-11e8-9eb6-529269fb1459');
SET @regEncId = (SELECT encounter_type_id  from encounter_type where uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6');
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

DROP TEMPORARY TABLE IF EXISTS temp_od_encounters;
CREATE TEMPORARY TABLE temp_od_encounters
(
    patient_id                      INT(11),
    first_encounter_date            DATETIME,
    last_encounter_date             DATETIME,
    first_encounter_id              INT(11),
    last_encounter_id               INT,
    mch_emr_id                      VARCHAR(15),
    initial_enrollment_location     VARCHAR(150),
    latest_enrollment_location      VARCHAR(150),
    initial_encounter_type_name     VARCHAR(150),
    encounter_type_name             VARCHAR(150),
    estimated_delivery_date         DATE,
    pregnant                        BIT,
    antenatal_visit                 BIT,
    program_treatment_type          VARCHAR(255)
);

INSERT INTO temp_od_encounters(patient_id, last_encounter_date)
SELECT patient_id,  MAX(encounter_datetime)
FROM encounter e WHERE e.voided = 0 AND e.encounter_type IN (@mch_encounter, @delivery) GROUP BY e.patient_id;

CREATE INDEX tode_pid ON temp_od_encounters(patient_id);
CREATE INDEX tode_leid ON temp_od_encounters(last_encounter_id);

-- of several encounters at the latest time, the highest encounter_id (P10)
UPDATE temp_od_encounters t JOIN (
    SELECT patient_id, encounter_datetime, MAX(encounter_id) AS encounter_id
    FROM encounter
    WHERE voided = 0 AND encounter_type IN (@mch_encounter, @delivery)
    GROUP BY patient_id, encounter_datetime
) e ON t.patient_id = e.patient_id AND last_encounter_date = e.encounter_datetime
    SET t.last_encounter_id = e.encounter_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments, o.date_created  
from obs o
inner join temp_od_encounters t on t.last_encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_ci1 on temp_obs(encounter_id,concept_id);
create index temp_obs_oi on temp_obs(obs_id);

-- each question's latest entered obs in the encounter (highest obs_id), so an UPDATE below matches one row (P10)
drop temporary table if exists temp_obs_latest;
create temporary table temp_obs_latest (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs
group by encounter_id, concept_id;

UPDATE temp_od_encounters t JOIN encounter e ON t.last_encounter_id = e.encounter_id AND e.voided = 0
    JOIN location l ON l.location_id = e.location_id
    SET t.latest_enrollment_location  = l.name;

UPDATE temp_od_encounters t
JOIN encounter e ON e.encounter_id = t.last_encounter_id AND e.voided = 0
JOIN encounter_type et ON et.encounter_type_id = e.encounter_type AND et.retired = 0
SET t.encounter_type_name = et.name;

set @c_pih_type_of_hum_visit = concept_from_mapping('PIH','Type of HUM visit');
set @c_pih_anc_visit = concept_from_mapping('PIH','ANC VISIT');
UPDATE temp_od_encounters te JOIN temp_obs o ON te.last_encounter_id = o.encounter_id AND concept_id = @c_pih_type_of_hum_visit
    AND value_coded = @c_pih_anc_visit AND o.voided = 0
    SET antenatal_visit = 1; -- yes

-- estimated_delivery_date
set @c_pih_estimated_date_of_confinement = concept_from_mapping('PIH','ESTIMATED DATE OF CONFINEMENT');
UPDATE temp_od_encounters te JOIN temp_obs_latest l ON te.last_encounter_id = l.encounter_id AND l.concept_id = @c_pih_estimated_date_of_confinement
    JOIN temp_obs o ON o.obs_id = l.obs_id AND o.voided = 0
    SET estimated_delivery_date = DATE(value_datetime);

-- this doesnot put into acount if the last visit date was more than
-- 9 months ago.
-- pregnant
UPDATE temp_od_encounters tv SET tv.pregnant = IF(tv.antenatal_visit IS NULL, NULL, 1);

-- first encounter
UPDATE temp_od_encounters t
JOIN (
    SELECT patient_id, MIN(encounter_datetime) AS min_dt
    FROM encounter
    WHERE voided = 0 AND encounter_type IN (@mch_encounter, @delivery)
    GROUP BY patient_id
) agg ON agg.patient_id = t.patient_id
SET t.first_encounter_date = agg.min_dt;

-- of several encounters at the first time, the lowest encounter_id (P10)
UPDATE temp_od_encounters t JOIN (
    SELECT patient_id, encounter_datetime, MIN(encounter_id) AS encounter_id
    FROM encounter
    WHERE voided = 0 AND encounter_type IN (@mch_encounter, @delivery)
    GROUP BY patient_id, encounter_datetime
) e ON t.patient_id = e.patient_id AND first_encounter_date = e.encounter_datetime
    SET t.first_encounter_id = e.encounter_id;

CREATE INDEX tode_feid ON temp_od_encounters(first_encounter_id);

UPDATE temp_od_encounters t
JOIN encounter e ON e.encounter_id = t.first_encounter_id AND e.voided = 0
JOIN location l ON l.location_id = e.location_id
SET t.initial_enrollment_location = l.name;

UPDATE temp_od_encounters t
JOIN encounter e ON e.encounter_id = t.first_encounter_id AND e.voided = 0
JOIN encounter_type et ON et.encounter_type_id = e.encounter_type AND et.retired = 0
SET t.initial_encounter_type_name = et.name;

## program
DROP TEMPORARY TABLE IF EXISTS temp_mch_prg;
CREATE TEMPORARY TABLE temp_mch_prg
(
    patient_id                      INT(11),
    first_encounter_date            DATETIME,
    last_encounter_date             DATETIME,
    first_encounter_id              INT(11),
    last_encounter_id               INT,
    mch_emr_id                      VARCHAR(15),
    initial_enrollment_location     VARCHAR(150),
    latest_enrollment_location      VARCHAR(150),
    initial_encounter_type_name     VARCHAR(150),
    encounter_type_name             VARCHAR(150),
    estimated_delivery_date         DATE,
    pregnant                        BIT,
    antenatal_visit                 BIT,
    program_treatment_type          VARCHAR(255)
);

# patient in the mch program who may not have obgyn filled
-- open enrollments; a patient with several gets one row, from the latest enrollment
DROP TEMPORARY TABLE IF EXISTS temp_mch_open_enrollments;
CREATE TEMPORARY TABLE temp_mch_open_enrollments
SELECT      pp.patient_id, pp.patient_program_id, pp.date_enrolled, pp.location_id
FROM        patient_program pp
INNER JOIN  patient p on pp.patient_id = p.patient_id
WHERE       pp.program_id = @mch_patient_program_id
AND         pp.date_completed IS NULL
AND         pp.patient_id NOT IN (SELECT patient_id FROM temp_od_encounters)
AND         pp.voided = 0
AND         p.voided = 0
;
CREATE INDEX tmoe_pid ON temp_mch_open_enrollments(patient_id, date_enrolled, patient_program_id);

INSERT INTO temp_mch_prg(patient_id)
SELECT DISTINCT patient_id FROM temp_mch_open_enrollments;

UPDATE temp_mch_prg t
SET t.initial_enrollment_location =
    (SELECT l.name FROM temp_mch_open_enrollments e
     LEFT JOIN location l ON l.location_id = e.location_id
     WHERE e.patient_id = t.patient_id
     ORDER BY e.date_enrolled DESC, e.patient_program_id DESC LIMIT 1);


# combine the above 2 temp tables
DROP TEMPORARY TABLE IF EXISTS temp_final_mch;
CREATE TEMPORARY TABLE temp_final_mch
AS
SELECT * FROM temp_mch_prg
UNION ALL
SELECT * FROM temp_od_encounters;

## patient
DROP TEMPORARY TABLE IF EXISTS temp_mch_patient;
CREATE TEMPORARY TABLE IF NOT EXISTS temp_mch_patient
(
    patient_id                  INT(11),
    patient_program_id          INT(11),
    last_encounter_id           INT(11),
    mch_emr_id                  VARCHAR(15),
    dossier_id                  VARCHAR(50),
    given_name                  VARCHAR(50),
    initial_encounter_type_name VARCHAR(150),
    encounter_type_name         VARCHAR(150),
    family_name                 VARCHAR(50),
    nick_name                   VARCHAR(50),
    gender                      VARCHAR(2),
    birthdate                   DATE,
    birthdate_estimated         BIT,
    registration_encounter_id	INT(11),
    marital_status              VARCHAR(50),
    locality                    VARCHAR(100),
    age                         DOUBLE,
    age_cat_1                   VARCHAR(10),
    age_cat_2                   VARCHAR(10),
    antenatal_visit             BIT,
    estimated_delivery_date     DATE,
    pregnant                    BIT,
    initial_enrollment_location VARCHAR(150),
    latest_enrollment_location  VARCHAR(255),
    first_encounter_date        DATETIME,
    latest_encounter_date       DATETIME,
    health_center               VARCHAR(255),
    site                        VARCHAR(255)
);

INSERT INTO temp_mch_patient(patient_id, mch_emr_id, last_encounter_id, initial_enrollment_location, latest_enrollment_location, initial_encounter_type_name, encounter_type_name,
                             first_encounter_date, latest_encounter_date, estimated_delivery_date, antenatal_visit, pregnant)
SELECT patient_id, mch_emr_id, last_encounter_id, initial_enrollment_location, latest_enrollment_location, initial_encounter_type_name, encounter_type_name,
       first_encounter_date, last_encounter_date, estimated_delivery_date, antenatal_visit, pregnant
FROM temp_final_mch;

CREATE INDEX tmp_pid ON temp_mch_patient(patient_id);

-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_patient_emrids;
create temporary table temp_mch_patient_emrids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_mch_patient) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_mch_patient_emrids_k on temp_mch_patient_emrids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_patient_emrids_pick;
create temporary table temp_mch_patient_emrids_pick (pick_key int primary key, pick_id int);
insert into temp_mch_patient_emrids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_patient_emrids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_patient where patient_id is not null) t;

update temp_mch_patient x
inner join temp_mch_patient_emrids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.mch_emr_id = b.identifier;

## Delete test patients
DELETE FROM temp_mch_patient WHERE
        patient_id IN (
        SELECT
            a.person_id
        FROM person_attribute a
                 INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
            AND a.value = 'true' AND t.name = 'Test Patient'
    );

-- each patient's current name, as the current_name_address view picks it (P4)
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_patient_name;
create temporary table temp_mch_patient_name
select b.person_id as pick_key, b.person_name_id as pick_id, b.preferred, b.date_created
from person_name b
inner join (select distinct patient_id as pick_key from temp_mch_patient) t on t.pick_key = b.person_id
where b.voided = 0;
create index temp_mch_patient_name_k on temp_mch_patient_name(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_patient_name_pick;
create temporary table temp_mch_patient_name_pick (pick_key int primary key, pick_id int);
insert into temp_mch_patient_name_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_patient_name c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_patient where patient_id is not null) t;

update temp_mch_patient x
inner join temp_mch_patient_name_pick p on p.pick_key = x.patient_id
inner join person_name b on b.person_name_id = p.pick_id
set x.family_name = b.family_name,
    x.given_name = b.given_name,
    x.nick_name = b.middle_name;

UPDATE temp_mch_patient tm JOIN person p ON p.person_id = tm.patient_id
    SET tm.gender = p.gender,
        tm.birthdate = p.birthdate,
        tm.birthdate_estimated = p.birthdate_estimated,
        tm.age = TIMESTAMPDIFF(YEAR,p.birthdate, NOW());

# civil status
drop temporary table if exists temp_reg_encounters;
create temporary table temp_reg_encounters
select distinct e.patient_id, e.encounter_id
from encounter e
inner join temp_mch_patient t on e.patient_id = t.patient_id 
where e.voided = 0
and e.encounter_type = @regEncId;

set @civilStatus =   CONCEPT_FROM_MAPPING('PIH', 'CIVIL STATUS');  
-- each patient's latest entered civil status obs (highest obs_id), one row per patient (P10)
drop temporary table if exists temp_cs_obs;
create temporary table temp_cs_obs 
select o.person_id, concept_name(o.value_coded, @locale) "marital_status"
from obs o 
inner join (select o2.person_id, max(o2.obs_id) as obs_id
            from obs o2
            inner join temp_reg_encounters t on o2.encounter_id =  t.encounter_id
            where o2.concept_id  = @civilStatus
            and o2.voided = 0
            group by o2.person_id) l on l.obs_id = o.obs_id;

create index tco_p on temp_cs_obs(person_id);

UPDATE temp_mch_patient tm 
INNER JOIN temp_cs_obs o ON o.person_id = tm.patient_id 
    SET tm.marital_status = o.marital_status;
   
# locality
-- the current address, as person_address_one() and the current_name_address view pick it:
-- non-voided, preferred first, then latest entered
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_patient_address;
create temporary table temp_mch_patient_address
select b.person_id as pick_key, b.person_address_id as pick_id, b.preferred, b.date_created
from person_address b
inner join (select distinct patient_id as pick_key from temp_mch_patient) t on t.pick_key = b.person_id
where b.voided = 0;
create index temp_mch_patient_address_k on temp_mch_patient_address(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_patient_address_pick;
create temporary table temp_mch_patient_address_pick (pick_key int primary key, pick_id int);
insert into temp_mch_patient_address_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_patient_address c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_patient where patient_id is not null) t;

update temp_mch_patient x
inner join temp_mch_patient_address_pick p on p.pick_key = x.patient_id
inner join person_address b on b.person_address_id = p.pick_id
set x.locality = b.address1;

## age category
UPDATE temp_mch_patient tm SET age_cat_1 =  CASE WHEN tm.age < 10 THEN "Group 1"
                                                 WHEN tm.age BETWEEN 10 AND 14 THEN "Group 2"
                                                 WHEN tm.age BETWEEN 15 AND 19 THEN "Group 3"
                                                 WHEN tm.age BETWEEN 20 AND 24 THEN "Group 4"
                                                 WHEN tm.age BETWEEN 25 AND 29 THEN "Group 5"
                                                 WHEN tm.age BETWEEN 30 AND 34 THEN "Group 6"
                                                 WHEN tm.age BETWEEN 35 AND 39 THEN "Group 7"
                                                 WHEN tm.age BETWEEN 40 AND 44 THEN "Group 8"
                                                 WHEN tm.age BETWEEN 45 AND 49 THEN "Group 9"
                                                 WHEN tm.age > 49 THEN "Group 10"
                                                 WHEN tm.age IS NULL THEN "Group 10"
    END;

# Dossier Number
-- Dossier number (e66645eb-03a8-4991-b4ce-e87318e37566) as dosId() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_patient_dosids;
create temporary table temp_mch_patient_dosids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_mch_patient) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'e66645eb-03a8-4991-b4ce-e87318e37566' or pit.uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566');
create index temp_mch_patient_dosids_k on temp_mch_patient_dosids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_patient_dosids_pick;
create temporary table temp_mch_patient_dosids_pick (pick_key int primary key, pick_id int);
insert into temp_mch_patient_dosids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_patient_dosids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created asc, c.pick_id asc limit 1)
from (select distinct patient_id as pick_key from temp_mch_patient where patient_id is not null) t;

update temp_mch_patient x
inner join temp_mch_patient_dosids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.dossier_id = b.identifier;

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- the latest entered Health Center attribute (highest person_attribute_id) (P10)
-- The health center values are copied first, so the location join only compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_mch_health_center;
create temporary table temp_mch_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id
      from person_attribute
      where voided = 0
      and person_attribute_type_id = @healthCenterAttr
      group by person_id) la
inner join person_attribute pa on pa.person_attribute_id = la.person_attribute_id;

update temp_mch_patient t
inner join temp_mch_health_center h on h.person_id = t.patient_id
inner join location l on l.location_id = h.value
set t.health_center = l.name,
    t.site = l.name;

### Final query
SELECT
    mch_emr_id                      emr_id,
    dossier_id                      dossier_id,
    health_center,
    site,
    initial_encounter_type_name     first_encounter_type,
    encounter_type_name             last_encounter_type,
    first_encounter_date,
    latest_encounter_date,
    initial_enrollment_location     initial_health_center,
    latest_enrollment_location      current_reporting_health_center,
    given_name                      first_name,
    family_name                     last_name,
    nick_name                       nickname,
    marital_status,
    gender,
    birthdate                       dob,
    IF(birthdate IS NULL, 1, NULL)  age_unknown,
    age,
    age_cat_1,
    locality,
    antenatal_visit,
    estimated_delivery_date,
    pregnant
FROM temp_mch_patient;
