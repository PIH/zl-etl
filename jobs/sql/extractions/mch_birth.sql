SET sql_safe_updates = 0;
set @partition = '${partitionNum}';
SET @delivery_encounter_type = (SELECT encounter_type_id FROM encounter_type WHERE uuid = "00e5ebb2-90ec-11e8-9eb6-529269fb1459");

DROP TEMPORARY TABLE IF EXISTS temp_mch_birth;
CREATE TEMPORARY TABLE temp_mch_birth(
patient_id                   INT,         
emr_id                       VARCHAR(50), 
encounter_id                 INT,         
encounter_datetime           DATETIME,    
date_entered                 DATETIME,
user_entered                 VARCHAR(50),
visit_id                     int(11),
visit_location               varchar(255),
site                     varchar(255),
delivery_datetime            DATETIME,    
birth_obs_group_id           INT(11),     
birth_number                 INT,         
multiples                    INT,         
birth_apgar                  INT,         
birth_outcome                VARCHAR(255), 
birth_weight                 DOUBLE,      
birth_neonatal_resuscitation VARCHAR(255),  
birth_macerated_fetus        VARCHAR(255),
Type_of_delivery                varchar(255),
c_section_maternal_reasons      varchar(255),
other_c_section_maternal_reasons    text,
c_section_fetal_reasons         varchar(255),
other_c_section_fetal_reason        text,
c_section_obstetrical_reasons   varchar(255),
other_c_section_obstetrical_reason  text
);

-- encounter level columms
DROP TEMPORARY TABLE IF EXISTS temp_mch_birth_encounter;
CREATE TEMPORARY TABLE temp_mch_birth_encounter
(
patient_id         INT,         
emr_id             VARCHAR(50), 
encounter_id       INT,         
encounter_datetime DATETIME,    
date_entered       DATETIME,    
user_entered       VARCHAR(50), 
delivery_datetime  DATETIME     
);

INSERT INTO temp_mch_birth_encounter(patient_id, encounter_id, encounter_datetime, date_entered, user_entered)
SELECT e.patient_id, e.encounter_id, e.encounter_datetime, e.date_created, ifnull(u.username, u.system_id)
FROM encounter e
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE e.voided = 0 AND e.encounter_type = @delivery_encounter_type;

create index temp_mch_birth_encounter_ei on temp_mch_birth_encounter(encounter_id);
create index temp_mch_birth_encounter_pi on temp_mch_birth_encounter(patient_id);

-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_birth_emrids;
create temporary table temp_mch_birth_emrids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_mch_birth_encounter) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_mch_birth_emrids_k on temp_mch_birth_emrids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_birth_emrids_pick;
create temporary table temp_mch_birth_emrids_pick (pick_key int primary key, pick_id int);
insert into temp_mch_birth_emrids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_birth_emrids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_birth_encounter where patient_id is not null) t;

update temp_mch_birth_encounter x
inner join temp_mch_birth_emrids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.emr_id = b.identifier;

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, 
o.value_text,o.value_datetime, o.comments, o.date_created, o.obs_datetime
from obs o
inner join temp_mch_birth_encounter t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_obs_oi on temp_obs(obs_id);
create index temp_obs_obs_ogi on temp_obs(obs_group_id, concept_id);
create index temp_obs_obs_ei on temp_obs(encounter_id, concept_id);

set @c_pih_5599 = concept_from_mapping('PIH','5599');
update temp_mch_birth_encounter t
set delivery_datetime = obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_5599);

-- birth-level columns
set @c_pih_13555 = concept_from_mapping('PIH','13555');
insert into temp_mch_birth(
	patient_id,
	emr_id,
	encounter_id,
	encounter_datetime,
	date_entered,
	user_entered,
	delivery_datetime,
	birth_obs_group_id)
select 
	e.patient_id,
	e.emr_id,
	e.encounter_id,
	e.encounter_datetime,
	e.date_entered,
	e.user_entered,
	e.delivery_datetime,
	o.obs_id 
from temp_obs o 
inner join temp_mch_birth_encounter e on e.encounter_id = o.encounter_id 
where o.concept_id = @c_pih_13555;

create index temp_mch_birth_ei on temp_mch_birth(encounter_id);
create index temp_mch_birth_ogi on temp_mch_birth(birth_obs_group_id);

DROP TEMPORARY TABLE IF EXISTS temp_mch_birth_dup;
CREATE TEMPORARY TABLE temp_mch_birth_dup
select * from temp_mch_birth;

create index temp_mch_birth_dup_ei on temp_mch_birth_dup(encounter_id);
create index temp_mch_birth_dup_c1 on temp_mch_birth_dup(encounter_id,birth_obs_group_id);

UPDATE temp_mch_birth t SET multiples = (SELECT COUNT(birth_obs_group_id) FROM temp_mch_birth_dup t2 WHERE t2.encounter_id = t.encounter_id);
UPDATE temp_mch_birth t SET birth_number = t.multiples - (select count(*) from temp_mch_birth_dup t2 where t2.encounter_id = t.encounter_id and t2.birth_obs_group_id > t.birth_obs_group_id);

-- group members read from the indexed temp_obs, concepts in variables; a coded list as
-- obs_from_group_id_value_coded_list_from_temp() builds it, a number as obs_from_group_id_value_numeric() picks it
set @c_ciel_161033 = concept_from_mapping('CIEL','161033');
set @c_ciel_5916 = concept_from_mapping('CIEL','5916');
set @c_ciel_1504 = concept_from_mapping('CIEL','1504');
set @c_ciel_162131 = concept_from_mapping('CIEL','162131');
set @c_ciel_135437 = concept_from_mapping('CIEL','135437');
set @c_pih_11663 = concept_from_mapping('PIH','11663');
UPDATE temp_mch_birth SET birth_outcome = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_ciel_161033);
UPDATE temp_mch_birth SET birth_weight = (select o.value_numeric from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_ciel_5916
     order by o.obs_datetime desc, o.obs_id desc limit 1);
UPDATE temp_mch_birth SET birth_apgar = (select o.value_numeric from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_ciel_1504
     order by o.obs_datetime desc, o.obs_id desc limit 1);
UPDATE temp_mch_birth SET birth_neonatal_resuscitation = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_ciel_162131);
UPDATE temp_mch_birth SET birth_macerated_fetus = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_ciel_135437);

update temp_mch_birth set Type_of_delivery = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_pih_11663);
-- note in older versions of the form, Type of Delivery is saved outside of a obs group
-- so the following will populate Type_of_delivery in these cases:
set @type_of_delivery = concept_from_mapping('PIH','11663');
update temp_mch_birth t
inner join 
  (select o.encounter_id, group_concat(concept_name(o.value_coded,@locale) order by o.obs_id separator '|') "type_of_delivery"
   from temp_obs o
   where o.voided =0
   and o.concept_id =@type_of_delivery
   and o.obs_group_id is null
   group by o.encounter_id) et on et.encounter_id = t.encounter_id 
 set t.Type_of_delivery = et.type_of_delivery
 where t.Type_of_delivery is null;

set @c_pih_13571 = concept_from_mapping('PIH','13571');
update temp_mch_birth t set c_section_maternal_reasons = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_pih_13571);

-- TO DO: the following could use obs_from_group_id_comment_from_temp function but that function needs to be rewritten
-- to pass in an answer in addition to the question.  this will involve changing wherever that function is used
set @c_pih_5622 = concept_from_mapping('PIH','5622');
update temp_mch_birth t 
inner join (select obs_group_id, max(obs_id) obs_id from temp_obs
	where concept_id = @c_pih_13571
	and value_coded = @c_pih_5622
	group by obs_group_id) l on l.obs_group_id = t.birth_obs_group_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set  other_c_section_maternal_reasons = o.comments;

set @c_pih_13572 = concept_from_mapping('PIH','13572');
update temp_mch_birth t set c_section_fetal_reasons = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_pih_13572);
set @c_pih_5622 = concept_from_mapping('PIH','5622');
update temp_mch_birth t 
inner join (select obs_group_id, max(obs_id) obs_id from temp_obs
	where concept_id = @c_pih_13572
	and value_coded = @c_pih_5622
	group by obs_group_id) l on l.obs_group_id = t.birth_obs_group_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set  other_c_section_fetal_reason = o.comments;

set @c_pih_13573 = concept_from_mapping('PIH','13573');
update temp_mch_birth t set c_section_obstetrical_reasons   = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
     from temp_obs o where o.obs_group_id = birth_obs_group_id and o.concept_id = @c_pih_13573);
set @c_pih_5622 = concept_from_mapping('PIH','5622');
update temp_mch_birth t 
inner join (select obs_group_id, max(obs_id) obs_id from temp_obs
	where concept_id = @c_pih_13573
	and value_coded = @c_pih_5622
	group by obs_group_id) l on l.obs_group_id = t.birth_obs_group_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set  other_c_section_obstetrical_reason = o.comments;

-- Sets visit_id from the encounter.
update temp_mch_birth t
inner join encounter e on e.encounter_id = t.encounter_id
set t.visit_id = e.visit_id;

create index temp_mch_birth_vi on temp_mch_birth(visit_id);

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_mch_birth t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_mch_birth t
inner join visit v on v.visit_id = t.visit_id
inner join locations l on l.location_id = v.location_id
set t.visit_location = l.location_name,
    t.site = l.location_name;

SELECT
emr_id,
concat(@partition,'-',encounter_id),
date(encounter_datetime),
date_entered,
user_entered,
site,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
visit_location,
delivery_datetime,
birth_number,
multiples,
birth_apgar,
birth_outcome,
birth_weight,
birth_neonatal_resuscitation,
birth_macerated_fetus,
Type_of_delivery,
c_section_maternal_reasons,
other_c_section_maternal_reasons,
c_section_fetal_reasons,
other_c_section_fetal_reason,
c_section_obstetrical_reasons,
other_c_section_obstetrical_reason
FROM temp_mch_birth ORDER BY patient_id, encounter_id, birth_number;
