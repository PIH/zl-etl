SELECT encounter_type_id  INTO @enc_type FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SELECT program_id  INTO @mh_prog_id FROM program p WHERE uuid='0e69c3ab-1ccb-430b-b0db-b9760319230f';
SELECT encounter_type_id INTO @mh_enctype FROM encounter_type et WHERE et.uuid ='a8584ab8-cc2a-11e5-9956-625662870761';
SET @partition = '${partitionNum}';
set @c_pih_10636 = concept_from_mapping('PIH','10636');
set @c_pih_10647 = concept_from_mapping('PIH','10647');
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

DROP TABLE IF EXISTS all_mh_patients;
CREATE TEMPORARY TABLE all_mh_patients
(
    patient_program_id      int,
    patient_id              int,
    encounter_id            int,
    emr_id                  varchar(50),
    dob                     date,
    gender                  varchar(50),
    health_center           varchar(255),
    site                    varchar(255),
    town                    varchar(500),
    referral                varchar(500),
    program_enrollment_date date,
    last_visit_enc_id       int,
    interventions           varchar(1000),
    index_asc               int,
    index_desc              int
);

DROP TABLE IF EXISTS temp_encounter;
CREATE TEMPORARY TABLE temp_encounter AS
SELECT patient_id, encounter_id, encounter_datetime, encounter_type
FROM encounter e
WHERE e.encounter_type =@mh_enctype
  AND e.voided =0;

CREATE INDEX te_eid ON temp_encounter(encounter_id);
CREATE INDEX te_pi ON temp_encounter(patient_id, encounter_type, encounter_datetime, encounter_id);

DROP TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS
SELECT o.person_id, o.obs_id , o.obs_datetime , o.encounter_id, o.value_coded, o.concept_id, o.voided
FROM obs o INNER JOIN temp_encounter te ON te.encounter_id=o.encounter_id
WHERE o.voided =0;

CREATE INDEX to_eci ON temp_obs(encounter_id, concept_id);

INSERT INTO all_mh_patients(patient_program_id, patient_id, program_enrollment_date)
SELECT pp.patient_program_id, pp.patient_id, pp.date_enrolled
FROM patient_program pp 
WHERE pp.program_id = @mh_prog_id
AND pp.voided = 0;

CREATE INDEX amp_pid ON all_mh_patients(patient_id);

UPDATE all_mh_patients t
INNER JOIN person p ON p.person_id = t.patient_id
SET t.gender = if(p.voided = 0, p.gender, null),
	t.dob = p.birthdate;

-- emr_id and town once per patient (a patient can have several enrollments)
DROP TEMPORARY TABLE IF EXISTS temp_mh_patient_ids;
CREATE TEMPORARY TABLE temp_mh_patient_ids (patient_id int primary key, emr_id varchar(50), town varchar(500));
INSERT INTO temp_mh_patient_ids(patient_id) SELECT DISTINCT patient_id FROM all_mh_patients;

-- candidate identifiers, picked per patient in patient_identifier()'s order
DROP TEMPORARY TABLE IF EXISTS temp_mh_pids;
CREATE TEMPORARY TABLE temp_mh_pids
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
WHERE i.voided = 0
AND i.identifier_type IN (SELECT patient_identifier_type_id FROM patient_identifier_type WHERE name = 'ZL EMR ID' OR uuid = 'ZL EMR ID')
AND i.patient_id IN (SELECT patient_id FROM temp_mh_patient_ids);
CREATE INDEX temp_mh_pids_pi ON temp_mh_pids(patient_id);

-- candidate addresses, picked per patient: preferred, then latest
DROP TEMPORARY TABLE IF EXISTS temp_mh_address_cand;
CREATE TEMPORARY TABLE temp_mh_address_cand
SELECT pa.person_id, pa.city_village, pa.preferred, pa.date_created, pa.person_address_id
FROM person_address pa
WHERE pa.voided = 0
AND pa.person_id IN (SELECT patient_id FROM temp_mh_patient_ids);
CREATE INDEX temp_mh_address_cand_pi ON temp_mh_address_cand(person_id);

UPDATE temp_mh_patient_ids tgt
SET emr_id = (SELECT i.identifier FROM temp_mh_pids i WHERE i.patient_id = tgt.patient_id
    ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1),
	town=(
	SELECT IFNULL(city_village,'')
	FROM temp_mh_address_cand pa WHERE pa.person_id=tgt.patient_id
	order by preferred desc, date_created desc, pa.person_address_id desc limit 1
);

UPDATE all_mh_patients t
INNER JOIN temp_mh_patient_ids i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id,
	t.town = i.town;

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- The latest attribute (highest person_attribute_id) if there is more than one.
-- The health center values are copied first, so the location join only compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_mh_health_center;
create temporary table temp_mh_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id from person_attribute
    where voided = 0
    and person_attribute_type_id = @healthCenterAttr
    group by person_id) lpa -- the latest attribute (P10)
inner join person_attribute pa on pa.person_attribute_id = lpa.person_attribute_id;

update all_mh_patients t
inner join temp_mh_health_center h on h.person_id = t.patient_id
inner join location l on l.location_id = h.value
set t.health_center = l.name,
    t.site = l.name;

UPDATE all_mh_patients tgt
SET tgt.last_visit_enc_id = latest_enc_from_temp(patient_id, @mh_enctype, null);

-- interventions
UPDATE all_mh_patients tgt
SET interventions =  obs_value_coded_list_from_temp_using_concept_id(last_visit_enc_id, @c_pih_10636, 'en');

-- referral
UPDATE all_mh_patients tgt
SET referral =  obs_value_coded_list_from_temp_using_concept_id(last_visit_enc_id, @c_pih_10647, 'en');

SELECT
CONCAT(@partition,'-',patient_program_id) as patient_program_id,
CONCAT(@partition,'-',patient_id) as patient_id,
emr_id,
CONCAT(@partition,'-',emr_id) as emr_id_deprecated,
dob,
gender,
health_center,
site,
town,
referral,
program_enrollment_date,
interventions,
index_asc,
index_desc
FROM all_mh_patients;
