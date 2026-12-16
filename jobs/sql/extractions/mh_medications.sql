-- set @startDate='2025-02-01';
-- set @endDate='2025-03-05';

SELECT encounter_type_id INTO @mh_enctype FROM encounter_type et WHERE et.uuid ='a8584ab8-cc2a-11e5-9956-625662870761';
SET @partition = '${partitionNum}';

DROP TABLE IF EXISTS all_mh_medications;
CREATE TEMPORARY TABLE all_mh_medications (
patient_id int,
emr_id varchar(50),
encounter_id int,
obs_group_id int,
encounter_datetime datetime,
encounter_location_name varchar(50),
site varchar(255),
visit_id int,
visit_location varchar(50),
creator int,
encounter_creator varchar(50),
provider varchar(50),
medication_name varchar(500),
dosage int,
dosage_unit varchar(50)
);

set @c_pih_10742 = concept_from_mapping('PIH','10742');
set @c_pih_10634 = concept_from_mapping('PIH','10634');
set @c_pih_10744 = concept_from_mapping('PIH','10744');
set @c_pih_9073 = concept_from_mapping('PIH','9073');

DROP TABLE IF EXISTS temp_encounter;
CREATE TEMPORARY TABLE temp_encounter AS
SELECT patient_id, encounter_id, encounter_datetime, encounter_type, visit_id, location_id, creator
FROM encounter e
WHERE e.encounter_type =@mh_enctype
AND e.voided =0
and (DATE(encounter_datetime) >=  date(@startDate) or @startDate is null)
and (DATE(encounter_datetime) <=  date(@endDate) or @endDate is null);;

create index temp_encounter_e on temp_encounter(encounter_id);

DROP TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS 
SELECT o.person_id, o.obs_id , o.obs_group_id , o.obs_datetime ,o.date_created , o.encounter_id, o.value_coded, o.concept_id, o.value_numeric , o.voided 
FROM obs o INNER JOIN temp_encounter te ON te.encounter_id=o.encounter_id 
WHERE o.voided =0;

create index temp_obs_c1 on temp_obs(encounter_id, concept_id);
create index temp_obs_c2 on temp_obs(obs_group_id, concept_id);
create index temp_obs_c3 on temp_obs(obs_id);

INSERT INTO all_mh_medications(patient_id,encounter_id,obs_group_id,encounter_datetime,encounter_location_name,visit_id,creator)
SELECT
DISTINCT
e.patient_id,
e.encounter_id,
o.obs_id AS obs_group_id,
e.encounter_datetime ,
l.name encounter_location_name,
e.visit_id,
e.creator
FROM temp_encounter e INNER JOIN temp_obs o ON e.encounter_id=o.encounter_id
AND o.concept_id=@c_pih_10742
LEFT OUTER JOIN location l ON l.location_id = e.location_id;

create index all_mh_medications_ei on all_mh_medications(encounter_id);
create index all_mh_medications_ogi on all_mh_medications(obs_group_id);

-- emr_id once per patient
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_emrids;
CREATE TEMPORARY TABLE temp_mh_med_emrids (patient_id int primary key, emr_id varchar(50));
INSERT INTO temp_mh_med_emrids(patient_id) SELECT DISTINCT patient_id FROM all_mh_medications;
-- candidate identifiers, picked per patient in patient_identifier()'s order
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_pids;
CREATE TEMPORARY TABLE temp_mh_med_pids
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
WHERE i.voided = 0
AND i.identifier_type IN (SELECT patient_identifier_type_id FROM patient_identifier_type WHERE name = 'ZL EMR ID' OR uuid = 'ZL EMR ID')
AND i.patient_id IN (SELECT patient_id FROM temp_mh_med_emrids);
CREATE INDEX temp_mh_med_pids_pi ON temp_mh_med_pids(patient_id);
UPDATE temp_mh_med_emrids t SET t.emr_id = (SELECT i.identifier FROM temp_mh_med_pids i WHERE i.patient_id = t.patient_id
    ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

UPDATE all_mh_medications t
INNER JOIN temp_mh_med_emrids i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id;

-- encounter_creator once per user
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_users;
CREATE TEMPORARY TABLE temp_mh_med_users (creator int primary key, creator_name text);
INSERT INTO temp_mh_med_users(creator) SELECT DISTINCT creator FROM all_mh_medications WHERE creator IS NOT NULL;
-- candidate names of these users, picked per user in person_name_of_user()'s order
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_user_names;
CREATE TEMPORARY TABLE temp_mh_med_user_names
SELECT u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
FROM users u
INNER JOIN person_name pn ON pn.person_id = u.person_id
WHERE pn.voided = 0
AND u.user_id IN (SELECT creator FROM temp_mh_med_users);
CREATE INDEX temp_mh_med_user_names_ui ON temp_mh_med_user_names(user_id);
UPDATE temp_mh_med_users t SET t.creator_name = (SELECT CONCAT(n.given_name, ' ', n.family_name) FROM temp_mh_med_user_names n WHERE n.user_id = t.creator
    ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1);

UPDATE all_mh_medications t
INNER JOIN temp_mh_med_users u ON u.creator = t.creator
SET t.encounter_creator = u.creator_name;

-- provider: the first non-voided encounter provider (by encounter_provider_id) that has a non-voided name
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_provider;
CREATE TEMPORARY TABLE temp_mh_med_provider (encounter_id int primary key, encounter_provider_id int, provider_name text);
INSERT INTO temp_mh_med_provider(encounter_id, encounter_provider_id)
SELECT ep.encounter_id, min(ep.encounter_provider_id)
FROM encounter_provider ep
INNER JOIN temp_encounter e ON e.encounter_id = ep.encounter_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE ep.voided = 0
AND EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;

-- provider's name: lowest non-voided person_name_id per provider person
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_provider_name;
CREATE TEMPORARY TABLE temp_mh_med_provider_name (person_id INT PRIMARY KEY, person_name_id INT);
INSERT INTO temp_mh_med_provider_name
SELECT pn.person_id, MIN(pn.person_name_id) FROM person_name pn
WHERE pn.voided = 0 AND pn.person_id IN (SELECT pv.person_id FROM temp_mh_med_provider t
    INNER JOIN encounter_provider ep ON ep.encounter_provider_id = t.encounter_provider_id
    INNER JOIN provider pv ON pv.provider_id = ep.provider_id)
GROUP BY pn.person_id;

UPDATE temp_mh_med_provider t
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = t.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
INNER JOIN temp_mh_med_provider_name n ON n.person_id = pv.person_id
INNER JOIN person_name pn ON pn.person_name_id = n.person_name_id
SET t.provider_name = CONCAT(pn.given_name, ' ', pn.family_name);

UPDATE all_mh_medications t
INNER JOIN temp_mh_med_provider p ON p.encounter_id = t.encounter_id
SET t.provider = p.provider_name;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
UPDATE all_mh_medications t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE all_mh_medications t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET t.visit_location = l.location_name,
    t.site = l.location_name;


UPDATE all_mh_medications t
INNER JOIN (SELECT obs_group_id, group_concat(distinct concept_name(value_coded, 'en') order by concept_name(value_coded, 'en') separator ' | ') AS names
    FROM temp_obs WHERE concept_id = @c_pih_10634 GROUP BY obs_group_id) x ON x.obs_group_id = t.obs_group_id
SET t.medication_name = x.names;

UPDATE all_mh_medications t
INNER JOIN (SELECT obs_group_id, group_concat(distinct concept_name(value_coded, 'en') order by concept_name(value_coded, 'en') separator ' | ') AS names
    FROM temp_obs WHERE concept_id = @c_pih_10744 GROUP BY obs_group_id) x ON x.obs_group_id = t.obs_group_id
SET t.dosage_unit = x.names;

-- the latest entered dose obs of the group
DROP TEMPORARY TABLE IF EXISTS temp_mh_med_dose;
CREATE TEMPORARY TABLE temp_mh_med_dose (obs_group_id int primary key, obs_id int);
INSERT INTO temp_mh_med_dose(obs_group_id, obs_id)
SELECT obs_group_id, max(obs_id) FROM temp_obs WHERE concept_id = @c_pih_9073 AND obs_group_id IS NOT NULL GROUP BY obs_group_id;

UPDATE all_mh_medications t
INNER JOIN temp_mh_med_dose x ON x.obs_group_id = t.obs_group_id
INNER JOIN temp_obs o ON o.obs_id = x.obs_id
SET t.dosage = o.value_numeric;


SELECT
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',encounter_id),encounter_id) "encounter_id",
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',patient_id),patient_id) "patient_id",
emr_id,
encounter_datetime,
encounter_location_name,
site,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
visit_location,
encounter_creator,
provider,
medication_name,
dosage,
dosage_unit
FROM all_mh_medications;
