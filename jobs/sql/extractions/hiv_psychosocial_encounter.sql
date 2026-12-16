SELECT encounter_type_id  INTO @hiv_psy_enc
FROM encounter_type et WHERE uuid='83081f7d-ffd7-4d43-9571-a86e1bc19d7f';


DROP temporary table if exists temp_hiv_encs;
create temporary table temp_hiv_encs
(
patient_id                         int,
emr_id                             varchar(255),
encounter_id                       int,
visit_id                           int,
location_id                        int,
encounter_location                 varchar(255),
site                           varchar(255),
visit_location                     varchar(255),
encounter_datetime                 datetime,     
datetime_created                   datetime,     
creator                            int,                  
user_entered                       varchar(255), 
provider                           varchar(255), 
return_to_care_follow_up           boolean DEFAULT FALSE, 
undetected_vl_follow_up            boolean DEFAULT FALSE, 
inadherence_to_treatment_follow_up boolean DEFAULT FALSE, 
other_follow_up                    boolean DEFAULT FALSE, 
other_follow_up_text               text, 
home_visit_monitoring              boolean DEFAULT FALSE, 
support_group_monitoring           boolean DEFAULT FALSE, 
food_support_monitoring            boolean DEFAULT FALSE, 
financial_support_monitoring       boolean DEFAULT FALSE, 
income_generator_monitoring        boolean DEFAULT FALSE, 
school_support_monitoring          boolean DEFAULT FALSE, 
other_monitoring                   boolean DEFAULT FALSE, 
other_monitoring_text              text, 
reasons_evaluation                 text,         
consequences_inadherence           text,         
willing_reenroll                   boolean,      
action_reinforce_adherence         boolean,      
index_asc                          INT,          
index_desc                         INT           
);

insert into temp_hiv_encs(patient_id, encounter_id, visit_id, location_id, encounter_datetime,
datetime_created, creator)
select patient_id, encounter_id, visit_id, e.location_id, encounter_datetime, date_created, creator
from encounter e
where e.voided = 0
AND encounter_type IN (@hiv_psy_enc)
ORDER BY encounter_datetime desc;

create index temp_hiv_encs_ei on temp_hiv_encs(encounter_id);


-- user entered: person_name_of_user() inlined; the users' names copied once, picked per user
DROP TEMPORARY TABLE IF EXISTS temp_users;
CREATE TEMPORARY TABLE temp_users (creator int primary key, creator_name varchar(255));
INSERT INTO temp_users (creator)
SELECT DISTINCT creator FROM temp_hiv_encs;

DROP TEMPORARY TABLE IF EXISTS temp_user_names;
CREATE TEMPORARY TABLE temp_user_names
(user_id        int,
 preferred      tinyint,
 date_created   datetime,
 person_name_id int,
 user_name      varchar(255),
 INDEX temp_user_names_u (user_id, preferred, date_created, person_name_id));
INSERT INTO temp_user_names (user_id, preferred, date_created, person_name_id, user_name)
SELECT u.user_id, pn.preferred, pn.date_created, pn.person_name_id, CONCAT(pn.given_name, ' ', pn.family_name)
FROM temp_users tu
INNER JOIN users u ON u.user_id = tu.creator
INNER JOIN person_name pn ON pn.person_id = u.person_id
WHERE pn.voided = 0;

UPDATE temp_users tu
SET tu.creator_name =
      (SELECT n.user_name FROM temp_user_names n
        WHERE n.user_id = tu.creator
        ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1);

UPDATE temp_hiv_encs t
INNER JOIN temp_users u ON u.creator = t.creator
SET t.user_entered = u.creator_name;

-- provider: the encounter's first provider (lowest encounter_provider_id) that has a name, as provider() does
DROP TEMPORARY TABLE IF EXISTS temp_enc_provider;
CREATE TEMPORARY TABLE temp_enc_provider (encounter_id int primary key, encounter_provider_id int, person_id int, person_name_id int);
INSERT INTO temp_enc_provider (encounter_id, encounter_provider_id)
SELECT ep.encounter_id, min(ep.encounter_provider_id)
FROM encounter_provider ep
INNER JOIN temp_hiv_encs t ON t.encounter_id = ep.encounter_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE ep.voided = 0
AND EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;

UPDATE temp_enc_provider p
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = p.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
SET p.person_id = pv.person_id;

DROP TEMPORARY TABLE IF EXISTS temp_provider_names;
CREATE TEMPORARY TABLE temp_provider_names (person_id int primary key, person_name_id int);
INSERT INTO temp_provider_names (person_id, person_name_id)
SELECT pn.person_id, min(pn.person_name_id)
FROM person_name pn
INNER JOIN (SELECT DISTINCT person_id FROM temp_enc_provider) p ON p.person_id = pn.person_id
WHERE pn.voided = 0
GROUP BY pn.person_id;

UPDATE temp_enc_provider p
INNER JOIN temp_provider_names n ON n.person_id = p.person_id
SET p.person_name_id = n.person_name_id;

UPDATE temp_hiv_encs t
INNER JOIN temp_enc_provider p ON p.encounter_id = t.encounter_id
INNER JOIN person_name pn ON pn.person_name_id = p.person_name_id
SET t.provider = CONCAT(pn.given_name, ' ', pn.family_name);

-- emr id: once per patient
DROP TEMPORARY TABLE IF EXISTS temp_emrids;
CREATE TEMPORARY TABLE temp_emrids (patient_id int primary key, emr_id varchar(50));
INSERT INTO temp_emrids (patient_id)
SELECT DISTINCT patient_id FROM temp_hiv_encs;

-- patient_identifier() inlined: the patients' ZL EMR IDs copied once, picked per patient
DROP TEMPORARY TABLE IF EXISTS temp_psy_identifiers;
CREATE TEMPORARY TABLE temp_psy_identifiers
(patient_id            int,
 preferred             tinyint,
 date_created          datetime,
 patient_identifier_id int,
 identifier            varchar(50),
 INDEX temp_psy_identifiers_p (patient_id, preferred, date_created, patient_identifier_id));
INSERT INTO temp_psy_identifiers (patient_id, preferred, date_created, patient_identifier_id, identifier)
SELECT i.patient_id, i.preferred, i.date_created, i.patient_identifier_id, i.identifier
FROM patient_identifier i
INNER JOIN patient_identifier_type it ON it.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_emrids e ON e.patient_id = i.patient_id
WHERE (it.name = 'a541af1e-105c-40bf-b345-ba1fd6a59b85' OR it.uuid = 'a541af1e-105c-40bf-b345-ba1fd6a59b85')
  AND i.voided = 0;

UPDATE temp_emrids e
SET e.emr_id =
      (SELECT i.identifier FROM temp_psy_identifiers i
        WHERE i.patient_id = e.patient_id
        ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

UPDATE temp_hiv_encs t
INNER JOIN temp_emrids e ON e.patient_id = t.patient_id
SET t.emr_id = e.emr_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, 
o.value_text,o.value_datetime, o.comments, o.date_created, o.obs_datetime
from obs o
inner join temp_hiv_encs t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_ei on temp_obs(encounter_id, concept_id);
create index temp_obs_pi on temp_obs(person_id, concept_id);

set @c_pih_20105 = concept_from_mapping('PIH','20105');
set @c_pih_13161 = concept_from_mapping('PIH','13161');
set @c_pih_11547 = concept_from_mapping('PIH','11547');
set @c_pih_12416 = concept_from_mapping('PIH','12416');
set @c_pih_5622 = concept_from_mapping('PIH','5622');
set @c_pih_20103 = concept_from_mapping('PIH','20103');
set @c_pih_13181 = concept_from_mapping('PIH','13181');
set @c_pih_2442 = concept_from_mapping('PIH','2442');
set @c_pih_1847 = concept_from_mapping('PIH','1847');
set @c_pih_1398 = concept_from_mapping('PIH','1398');
set @c_pih_13218 = concept_from_mapping('PIH','13218');
set @c_pih_2863 = concept_from_mapping('PIH','2863');
set @c_pih_2923 = concept_from_mapping('PIH','2923');
set @c_pih_20089 = concept_from_mapping('PIH','20089');
set @c_pih_20101 = concept_from_mapping('PIH','20101');
set @c_pih_20102 = concept_from_mapping('PIH','20102');
set @c_pih_14627 = concept_from_mapping('PIH','14627');
set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');

-- Follow Up ----- 
-- each flag is 1 when this encounter records the answer (NULL otherwise, as before)

UPDATE temp_hiv_encs t
SET return_to_care_follow_up = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20105 AND o.value_coded = @c_pih_13161), 1, NULL);

UPDATE temp_hiv_encs t
SET undetected_vl_follow_up = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20105 AND o.value_coded = @c_pih_11547), 1, NULL);

UPDATE temp_hiv_encs t
SET inadherence_to_treatment_follow_up = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20105 AND o.value_coded = @c_pih_12416), 1, NULL);

UPDATE temp_hiv_encs t
SET other_follow_up = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20105 AND o.value_coded = @c_pih_5622), 1, NULL);

-- obs_comments_from_temp_using_concept_id() inlined
UPDATE temp_hiv_encs t
SET other_follow_up_text =
      (SELECT o.comments FROM temp_obs o
        WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20105 AND o.value_coded = @c_pih_5622
        ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);


-- Monitoring ----- 

UPDATE temp_hiv_encs t
SET home_visit_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_13181), 1, NULL);

UPDATE temp_hiv_encs t
SET support_group_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_2442), 1, NULL);

UPDATE temp_hiv_encs t
SET food_support_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_1847), 1, NULL);

UPDATE temp_hiv_encs t
SET financial_support_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_1398), 1, NULL);

UPDATE temp_hiv_encs t
SET income_generator_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_13218), 1, NULL);

UPDATE temp_hiv_encs t
SET school_support_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_2863), 1, NULL);

UPDATE temp_hiv_encs t
SET other_monitoring = IF(EXISTS (SELECT 1 FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20103 AND o.value_coded = @c_pih_2923), 1, NULL);

-- obs_value_text_from_temp_using_concept_id() inlined
UPDATE temp_hiv_encs t
SET other_monitoring_text =
      (SELECT o.value_text FROM temp_obs o
        WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_2923
        ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_hiv_encs t
SET reasons_evaluation =
      (SELECT o.value_text FROM temp_obs o
        WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20089
        ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_hiv_encs t
SET consequences_inadherence =
      (SELECT o.value_text FROM temp_obs o
        WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20101
        ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

-- the latest entered obs of the question, yes = 1, no = 0 (value_coded_as_boolean(obs_id_from_temp(...)) inlined)
UPDATE temp_hiv_encs t
SET willing_reenroll =
    (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END
     FROM temp_obs o
     WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_20102
     ORDER BY o.date_created desc, o.obs_id desc LIMIT 1);

UPDATE temp_hiv_encs t
SET action_reinforce_adherence =
    (SELECT CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END
     FROM temp_obs o
     WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_14627
     ORDER BY o.date_created desc, o.obs_id desc LIMIT 1);

create index temp_hiv_encs_li on temp_hiv_encs(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_hiv_encs t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

create index temp_hiv_encs_vi on temp_hiv_encs(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_hiv_encs t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
encounter_id,
visit_id,
encounter_location,
site,
visit_location,
encounter_datetime,
datetime_created,
user_entered,
provider,
return_to_care_follow_up,
undetected_vl_follow_up,
inadherence_to_treatment_follow_up,
other_follow_up,
other_follow_up_text,
home_visit_monitoring,
support_group_monitoring,
food_support_monitoring,
financial_support_monitoring,
income_generator_monitoring,
school_support_monitoring,
other_monitoring,
other_monitoring_text,
reasons_evaluation,         
consequences_inadherence,         
willing_reenroll,      
action_reinforce_adherence, 
index_asc,
index_desc 
FROM temp_hiv_encs;
