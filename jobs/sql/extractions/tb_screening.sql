SET sql_safe_updates = 0;
set @partition = '${partitionNum}';

SELECT encounter_type_id INTO @HIV_adult_intake FROM encounter_type WHERE uuid = 'c31d306a-40c4-11e7-a919-92ebcb67fe33';
SELECT encounter_type_id INTO @HIV_adult_followup FROM encounter_type WHERE uuid = 'c31d3312-40c4-11e7-a919-92ebcb67fe33';
SELECT encounter_type_id INTO @HIV_ped_intake FROM encounter_type WHERE uuid = 'c31d3416-40c4-11e7-a919-92ebcb67fe33';
SELECT encounter_type_id INTO @HIV_ped_followup FROM encounter_type WHERE uuid = 'c31d34f2-40c4-11e7-a919-92ebcb67fe33';
SET @present = CONCEPT_FROM_MAPPING('PIH','11563');
SET @absent = CONCEPT_FROM_MAPPING('PIH','11564');
set @positive = concept_from_mapping('PIH','703');
set @negative = concept_from_mapping('PIH','664');
set @tbScreeningResult = CONCEPT_FROM_MAPPING('CIEL', '160108');

DROP TEMPORARY TABLE IF EXISTS temp_TB_screening;
CREATE TEMPORARY TABLE temp_TB_screening
(
patient_id INT(11),
emr_id VARCHAR(255),
dossier_id VARCHAR(50),
encounter_id INT(11),
screening_location VARCHAR(255),
cough_result_concept INT(11),
fever_result_concept INT(11),
weight_loss_result_concept INT(11),
tb_contact_result_concept INT(11),
lymph_pain_result_concept INT(11),
bloody_cough_result_concept INT(11),
dyspnea_result_concept INT(11),
chest_pain_result_concept INT(11),
tb_screening VARCHAR(30),
tb_screening_bool VARCHAR(25),
tb_screening_date DATETIME,
index_ascending INT(11),
index_descending INT(11),
date_entered DATETIME,
user_entered VARCHAR(50)
);

-- load temp table with all intake/followup forms with any TB screening answer given
INSERT INTO temp_TB_screening (patient_id, encounter_id, tb_screening_date, date_entered, user_entered)
SELECT e.patient_id, e.encounter_id,e.encounter_datetime, e.date_created, ifnull(u.username, u.system_id) FROM encounter e
LEFT JOIN users u ON u.user_id = e.creator
WHERE e.voided =0 
AND e.encounter_type IN (@HIV_adult_intake,@HIV_adult_followup,@HIV_ped_intake,@HIV_ped_followup)
AND EXISTS
  (SELECT 1 FROM obs o WHERE o.encounter_id = e.encounter_id 
   AND o.voided = 0 AND o.concept_id IN (@absent,@present))
;  

CREATE INDEX temp_TB_screening_patient_id ON temp_TB_screening (patient_id);
CREATE INDEX temp_TB_screening_tb_screening_date ON temp_TB_screening (tb_screening_date);
CREATE INDEX temp_TB_screening_encounter_id ON temp_TB_screening (encounter_id);

-- as encounter_parent_location_name(): the encounter location, its parent or its grandparent
UPDATE temp_TB_screening t
inner join encounter e on e.encounter_id = t.encounter_id
inner join location l on l.location_id = e.location_id
left outer join location lp on lp.location_id = l.parent_location
left outer join location lp2 on lp2.location_id = lp.parent_location
set t.screening_location = if(l.parent_location is null, l.name, if(lp.parent_location is null, lp.name, lp2.name));

-- emr and dossier ids, once per patient
drop temporary table if exists temp_tb_screening_patients;
create temporary table temp_tb_screening_patients (patient_id int primary key, emr_id varchar(255), dossier_id varchar(50))
select distinct patient_id from temp_TB_screening;
-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_tb_screening_emr_ids;
create temporary table temp_tb_screening_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_tb_screening_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_tb_screening_patients);
update temp_tb_screening_patients t set t.emr_id = (select i.identifier from temp_tb_screening_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
-- dossier numbers as dosId(): non-voided, preferred then earliest created then lowest id
drop temporary table if exists temp_tb_screening_dos_ids;
create temporary table temp_tb_screening_dos_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_tb_screening_dos_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where pit.uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566'
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_tb_screening_patients);
update temp_tb_screening_patients t set t.dossier_id = (select i.identifier from temp_tb_screening_dos_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created asc, i.patient_identifier_id asc limit 1);

update temp_TB_screening t
inner join temp_tb_screening_patients p on p.patient_id = t.patient_id
set t.emr_id = p.emr_id,
    t.dossier_id = p.dossier_id;

-- loading a temp table with the only obs we are concerned with:
-- symptoms present/absent or an explicit tb screening result
DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments, o.date_created  
from obs o
 inner join temp_TB_screening t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id in (
	@tbScreeningResult,
	@present,
	@absent);

create index temp_obs_ci1 on temp_obs(encounter_id,value_coded);
create index temp_obs_ci2 on temp_obs(encounter_id,concept_id);
create index temp_obs_oi on temp_obs(obs_id);

-- latest entered obs (highest obs_id) per encounter and symptom answer, and per encounter and question
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest_answer;
create temporary table temp_obs_latest_answer
select encounter_id, value_coded, max(obs_id) as obs_id from temp_obs group by encounter_id, value_coded;
create index temp_obs_latest_answer_ev on temp_obs_latest_answer(encounter_id,value_coded);

DROP TEMPORARY TABLE IF EXISTS temp_obs_latest;
create temporary table temp_obs_latest
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs group by encounter_id, concept_id;
create index temp_obs_latest_ec on temp_obs_latest(encounter_id,concept_id);

-- update answer of each of the screening questions by bringing in the symptom/answer (fever, weight loss etc...)
-- and update the temp table column based on whether the obs question was symptom question was present or absent
set @feverResult = CONCEPT_FROM_MAPPING('PIH', '11565');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @feverResult
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET fever_result_concept =o.concept_id;

set @weightLoss = CONCEPT_FROM_MAPPING('PIH', '11566');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @weightLoss
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET weight_loss_result_concept =o.concept_id;

set @coughResult = CONCEPT_FROM_MAPPING('PIH', '11567');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @coughResult
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET cough_result_concept =o.concept_id;

set @contactResult = CONCEPT_FROM_MAPPING('PIH', '11568');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @contactResult
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET tb_contact_result_concept =o.concept_id;

set @lymphPain = CONCEPT_FROM_MAPPING('PIH', '11569');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @lymphPain
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET lymph_pain_result_concept =o.concept_id;

set @bloodyCough = CONCEPT_FROM_MAPPING('PIH', '970');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @bloodyCough
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET bloody_cough_result_concept =o.concept_id;

set @dyspnea = CONCEPT_FROM_MAPPING('PIH', '5960');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @dyspnea
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET dyspnea_result_concept =o.concept_id;

set @chestPain = CONCEPT_FROM_MAPPING('PIH', '136');
UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest_answer l ON t.encounter_id = l.encounter_id AND l.value_coded = @chestPain
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET chest_pain_result_concept =o.concept_id;

UPDATE temp_TB_screening t
INNER JOIN temp_obs_latest l ON t.encounter_id = l.encounter_id AND l.concept_id = @tbScreeningResult
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET tb_screening = if(o.value_coded = @positive, '1',
					if(o.value_coded =  @negative,'0',null));

UPDATE temp_TB_screening t SET tb_screening_bool = IF(cough_result_concept = @present,'1',
  IF(fever_result_concept = @present,'1',
    IF(weight_loss_result_concept = @present,'1',
      IF(tb_contact_result_concept = @present,'1',
        IF(lymph_pain_result_concept = @present,'1',
          IF(bloody_cough_result_concept = @present,'1',
            IF(dyspnea_result_concept = @present,'1',
              IF(chest_pain_result_concept = @present,'1',
                '0')))))))); 

-- The ascending/descending indexes are calculated ordering on the screening date
-- new temp tables are used to build them and then joined into the main temp table. 
DROP TEMPORARY TABLE IF EXISTS temp_screening_order;
CREATE TEMPORARY TABLE temp_screening_order (INDEX (patient_id, tb_screening_date, encounter_id))
SELECT patient_id, tb_screening_date, encounter_id FROM temp_TB_screening;

-- index ascending
UPDATE temp_TB_screening t SET t.index_ascending =
    (SELECT COUNT(*) FROM temp_screening_order c
     WHERE c.patient_id = t.patient_id
       AND (c.tb_screening_date < t.tb_screening_date
            OR (c.tb_screening_date = t.tb_screening_date AND c.encounter_id < t.encounter_id))) + 1;

-- index descending
UPDATE temp_TB_screening t SET t.index_descending =
    (SELECT COUNT(*) FROM temp_screening_order c
     WHERE c.patient_id = t.patient_id
       AND (c.tb_screening_date > t.tb_screening_date
            OR (c.tb_screening_date = t.tb_screening_date AND c.encounter_id > t.encounter_id))) + 1;

SELECT
emr_id,
dossier_id,
concat(@partition,'-',encounter_id),
screening_location, 
IF(cough_result_concept = @present,'1',IF(cough_result_concept = @absent,'0',NULL)) "cough_result",
IF(fever_result_concept = @present,'1',IF(fever_result_concept = @absent,'0',NULL)) "fever_result",
IF(weight_loss_result_concept = @present,'1',IF(weight_loss_result_concept = @absent,'0',NULL)) "weight_loss",
IF(tb_contact_result_concept = @present,'1',IF(tb_contact_result_concept = @absent,'0',NULL)) "tb_contact",
IF(lymph_pain_result_concept = @present,'1',IF(lymph_pain_result_concept = @absent,'0',NULL)) "lymph_pain",
IF(bloody_cough_result_concept = @present,'1',IF(bloody_cough_result_concept = @absent,'0',NULL)) "bloody_cough",
IF(dyspnea_result_concept = @present,'1',IF(dyspnea_result_concept = @absent,'0',NULL)) "dyspnea_result",
IF(chest_pain_result_concept = @present,'1',IF(chest_pain_result_concept = @absent,'0',NULL)) "chest_pain",
COALESCE(tb_screening, tb_screening_bool) "tb_screening_result",
tb_screening_date,
index_ascending,
index_descending,
date_entered,
user_entered
FROM temp_TB_screening
ORDER BY patient_id ASC, tb_screening_date ASC, encounter_id ASC;
