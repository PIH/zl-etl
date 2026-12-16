SET sqL_safe_updates = 0;
set @partition = '${partitionNum}';

SET @initial_pmtct_encounter = ENCOUNTER_TYPE('584124b9-1f10-4757-ba09-91fc9075af92');
SET @followup_pmtct_encounter =  ENCOUNTER_TYPE('95e03e7d-9aeb-4a99-bd7a-94e8591ec2c5');
set @hiv_program = (select program_id from program WHERE uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc');

-- drop and create temp pmct visit table
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_visit;
CREATE TEMPORARY TABLE temp_pmtct_visit (
 visit_id                INT,
 visit_location          VARCHAR(255),
 encounter_id            INT,          
 patient_id              INT,    
 hiv_program_id        INT(11),
 emr_id                  VARCHAR(25),  
 visit_date              DATE,         
 health_facility         VARCHAR(100), 
 date_entered            DATETIME,     
 user_entered            VARCHAR(50),  
 hiv_test_date           DATE,         
 expected_delivery_date  DATE,         
 tb_screening_date       DATE,         
 has_provided_contact    BIT,          
 breastfeeding_status    VARCHAR(255), 
 last_breastfeeding_date DATETIME,     
 next_visit_date         DATETIME,     
 delivery                BOOLEAN,      
 delivery_datetime       DATETIME,  
 index_asc               INT,          
 index_desc              INT,   	
 index_program_asc       INT,          
 index_program_desc      INT           
);

INSERT INTO temp_pmtct_visit (visit_id, encounter_id, patient_id, date_entered, user_entered)
SELECT e.visit_id, e.encounter_id, e.patient_id, e.date_created, IFNULL(u.username, u.system_id)
FROM encounter e
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE e.encounter_type IN (@initial_pmtct_encounter, @followup_pmtct_encounter) AND e.voided = 0;

create index temp_pmtct_visit_ei on temp_pmtct_visit(encounter_id);
create index temp_pmtct_visit_vi on temp_pmtct_visit(visit_id);

-- emr id, looked up once per patient (P6)
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_visit_emrid;
CREATE TEMPORARY TABLE temp_pmtct_visit_emrid (patient_id INT PRIMARY KEY, emr_id VARCHAR(25));
INSERT INTO temp_pmtct_visit_emrid (patient_id) SELECT DISTINCT patient_id FROM temp_pmtct_visit;
-- picked as zlemr() does
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_visit_ids;
CREATE TEMPORARY TABLE temp_pmtct_visit_ids (patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME, patient_identifier_id INT,
  INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_pmtct_visit_emrid t ON t.patient_id = i.patient_id
WHERE (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
AND i.voided = 0;
UPDATE temp_pmtct_visit_emrid t
SET emr_id = (SELECT i.identifier FROM temp_pmtct_visit_ids i WHERE i.patient_id = t.patient_id
             ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

UPDATE temp_pmtct_visit t
INNER JOIN temp_pmtct_visit_emrid i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments,o.date_created, o.obs_datetime  
from obs o
inner join temp_pmtct_visit t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_concept_id on temp_obs(concept_id);
create index temp_obs_ei on temp_obs(encounter_id);
create index temp_obs_oi on temp_obs(obs_id);

-- latest entered obs (highest obs_id) per encounter and question, and per encounter and answer, so the
-- UPDATEs below match one obs (a temporary table can't be read twice in one query)
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest;
create temporary table temp_obs_latest (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs group by encounter_id, concept_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs_latest_answer;
create temporary table temp_obs_latest_answer (encounter_id int, value_coded int, obs_id int, index (encounter_id, value_coded))
select encounter_id, value_coded, max(obs_id) as obs_id from temp_obs where value_coded is not null group by encounter_id, value_coded;

-- visit date (P6)
UPDATE temp_pmtct_visit t
INNER JOIN visit v ON v.visit_id = t.visit_id AND v.voided = 0
SET t.visit_date = DATE(v.date_started);

-- facility where healthcare is received (P6)
UPDATE temp_pmtct_visit t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN location l ON l.location_id = e.location_id
SET t.health_facility = l.name;

-- expected delivery date
set @c_pih_5596 = concept_from_mapping('PIH','5596');
UPDATE  temp_pmtct_visit t SET expected_delivery_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @c_pih_5596);

-- Hiv test date
set @c_pih_hiv_test_date = concept_from_mapping('PIH','HIV TEST DATE');
UPDATE  temp_pmtct_visit t SET hiv_test_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @c_pih_hiv_test_date);

-- contacts
SET @relationship = CONCEPT_FROM_MAPPING('PIH', '13265');
SET @first_name = CONCEPT_FROM_MAPPING('PIH', 'FIRST NAME');
SET @last_name = CONCEPT_FROM_MAPPING('PIH', 'LAST NAME');
SET @phone = CONCEPT_FROM_MAPPING('PIH', 'TELEPHONE NUMBER OF CONTACT');
UPDATE temp_pmtct_visit t SET has_provided_contact = (SELECT 1 FROM temp_obs o WHERE voided = 0 AND o.encounter_id = t.encounter_id AND 
o.concept_id IN (@relationship, @first_name, @last_name, @phone) GROUP BY o.encounter_id); 

-- tb screening date
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_tb_visits;
CREATE TEMPORARY TABLE temp_pmtct_tb_visits
(
patient_id INT(11),
encounter_id INT(11),
obs_date DATETIME,
cough_result_concept INT(11),
fever_result_concept INT(11),
weight_loss_result_concept INT(11),
tb_contact_result_concept INT(11),
lymph_pain_result_concept INT(11),
bloody_cough_result_concept INT(11),
dyspnea_result_concept INT(11),
chest_pain_result_concept INT(11),
tb_screening_date DATETIME
);

INSERT INTO temp_pmtct_tb_visits (patient_id, encounter_id)
SELECT patient_id, encounter_id FROM temp_pmtct_visit;
create index temp_pmtct_tb_visits_ei on temp_pmtct_tb_visits(encounter_id);

SET @present = CONCEPT_FROM_MAPPING('PIH','11563');
SET @fever_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11565');
SET @weight_loss_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11566');
SET @cough_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11567');
SET @tb_contact_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11568');
SET @lymph_pain_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11569');
SET @bloody_cough_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '970');
SET @dyspnea_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '5960');
SET @chest_pain_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '136');

-- latest entered of these obs
UPDATE temp_pmtct_tb_visits t
INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM temp_obs_latest_answer WHERE value_coded IN 
(
@fever_result_concept_id,
@weight_loss_result_concept_id,
@cough_result_concept_id,
@tb_contact_result_concept_id,
@lymph_pain_result_concept_id,
@bloody_cough_result_concept_id,
@dyspnea_result_concept_id,
@chest_pain_result_concept_id
) GROUP BY encounter_id) l ON l.encounter_id = t.encounter_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET t.obs_date = o.obs_datetime;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @fever_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET fever_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @weight_loss_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET weight_loss_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @cough_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET cough_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @tb_contact_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET tb_contact_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @lymph_pain_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET lymph_pain_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @bloody_cough_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET bloody_cough_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @dyspnea_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET dyspnea_result_concept =o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @chest_pain_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET chest_pain_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t SET tb_screening_date = IF(cough_result_concept = @present, t.obs_date,
  IF(fever_result_concept = @present, t.obs_date,
    IF(weight_loss_result_concept = @present, t.obs_date,
      IF(tb_contact_result_concept = @present, t.obs_date,
        IF(lymph_pain_result_concept = @present, t.obs_date,
          IF(bloody_cough_result_concept = @present, t.obs_date,
            IF(dyspnea_result_concept = @present, t.obs_date,
              IF(chest_pain_result_concept = @present, t.obs_date,
                NULL)))))))); 

UPDATE temp_pmtct_visit t SET tb_screening_date = (SELECT tb_screening_date FROM temp_pmtct_tb_visits tp WHERE tp.encounter_id = t.encounter_id);

-- next visit date
set @next_visit_concept_id = concept_from_mapping('PIH','5096');
UPDATE temp_pmtct_visit t
INNER JOIN temp_obs_latest l ON l.encounter_id = t.encounter_id AND l.concept_id = @next_visit_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET next_visit_date = o.value_datetime;

-- breastfeeding data
set @c_pih_13642 = concept_from_mapping('PIH','13642');
UPDATE 	temp_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_13642
inner join temp_obs o on o.obs_id = l.obs_id
set breastfeeding_status = concept_name(o.value_coded, @locale);

set @c_pih_6889 = concept_from_mapping('PIH','6889');
UPDATE 	temp_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_6889
inner join temp_obs o on o.obs_id = l.obs_id
set last_breastfeeding_date = o.value_datetime;

set @yes = concept_from_mapping('PIH','1065');
set @no = concept_from_mapping('PIH','1066');
set @c_pih_14990 = concept_from_mapping('PIH','14990');
UPDATE 	temp_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_14990
inner join temp_obs o on o.obs_id = l.obs_id
set delivery = 
	CASE  o.value_coded
		when @yes then 1
		when @no then 0
	END;
	

set @c_pih_5599 = concept_from_mapping('PIH','5599');
UPDATE 	temp_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_5599
inner join temp_obs o on o.obs_id = l.obs_id
set delivery_datetime = o.value_datetime;

-- the HIV enrollment open on the encounter date (latest enrolled), from one pass over patient_program (P6)
drop temporary table if exists temp_pmtct_visit_pp;
create temporary table temp_pmtct_visit_pp (encounter_id int, patient_program_id int, date_enrolled datetime,
  index (encounter_id, date_enrolled, patient_program_id));
insert into temp_pmtct_visit_pp (encounter_id, patient_program_id, date_enrolled)
select t.encounter_id, pp.patient_program_id, pp.date_enrolled
from temp_pmtct_visit t
inner join encounter e on e.encounter_id = t.encounter_id
inner join patient_program pp on pp.patient_id = t.patient_id and pp.program_id = @hiv_program
where date(pp.date_enrolled) <= date(e.encounter_datetime)
and (date(pp.date_completed) >= date(e.encounter_datetime) or pp.date_completed is null);

update temp_pmtct_visit t
set hiv_program_id = (select p.patient_program_id from temp_pmtct_visit_pp p where p.encounter_id = t.encounter_id
                      order by p.date_enrolled desc, p.patient_program_id desc limit 1);


/*
-- index asc
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_visit_index_asc;
CREATE TEMPORARY TABLE temp_pmtct_visit_index_asc
(
    SELECT
            visit_date,
            visit_id,
            encounter_id,
            patient_id,
			index_asc
    FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_asc,
            visit_date,
            visit_id,
            encounter_id,
            patient_id,
            @u:= patient_id
      FROM temp_pmtct_visit,
            (SELECT @r:= 1) AS r,
            (SELECT @u:= 0) AS u
      ORDER BY patient_id, visit_date ASC, visit_id ASC, encounter_id ASC
        ) index_ascending );

-- index desc
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_visit_index_desc;
CREATE TEMPORARY TABLE temp_pmtct_visit_index_desc
(
    SELECT
            visit_date,
            visit_id,
            encounter_id,
            patient_id,
			index_desc
    FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_desc,
            visit_date,
            visit_id,
            encounter_id,
            patient_id,
            @u:= patient_id
      FROM temp_pmtct_visit,
            (SELECT @r:= 1) AS r,
            (SELECT @u:= 0) AS u
      ORDER BY patient_id, visit_date DESC, visit_id DESC, encounter_id DESC
        ) index_descending );
 
UPDATE temp_pmtct_visit t SET t.index_asc = (SELECT index_asc FROM temp_pmtct_visit_index_asc a WHERE t.visit_id = a.visit_id AND t.encounter_id = a.encounter_id);
UPDATE temp_pmtct_visit t SET t.index_desc = (SELECT index_desc FROM temp_pmtct_visit_index_desc b WHERE t.visit_id = b.visit_id AND t.encounter_id = b.encounter_id);
*/

update temp_pmtct_visit t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name;

SELECT
visit_id,
visit_location,
concat(@partition,'-',encounter_id),
concat(@partition, '-', hiv_program_id),
emr_id,
visit_date,
health_facility,
date_entered,
user_entered,
hiv_test_date,
expected_delivery_date,
tb_screening_date,
has_provided_contact,
breastfeeding_status,
last_breastfeeding_date,
next_visit_date,
delivery,
delivery_datetime,
index_asc,
index_desc,	
index_program_asc,
index_program_desc
FROM temp_pmtct_visit ORDER BY patient_id, visit_date, visit_id;
