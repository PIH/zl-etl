#set @startDate='2023-05-01';
#set @endDate='2023-05-20';
 
SET @locale = GLOBAL_PROPERTY_VALUE('default_locale', 'en');
SET sql_safe_updates = 0;
set @partition = '${partitionNum}';

SELECT concept_id INTO @not_performed FROM concept WHERE uuid = '5dc35a2a-228c-41d0-ae19-5b1e23618eda';
SET @result_date = concept_from_mapping('PIH','10783');
SET @primary_id_uuid = metadata_uuid('org.openmrs.module.emrapi', 'emr.primaryIdentifierType');
SELECT encounter_type_id INTO @registration_enc_type FROM encounter_type WHERE uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6';
DROP TEMPORARY TABLE IF EXISTS temp_labresults;
CREATE TEMPORARY TABLE temp_labresults
( 
  patient_id                      INT(11),
  emr_id                          VARCHAR(50),
  encounter_id                    INT(11),
  encounter_type                  VARCHAR(255),
  obs_id                          INT(11),
  visit_id                        INT(11),
  visit_location                  VARCHAR(255),
  test_concept_id                 INT(11),      
  value_coded_concept_id          INT(11),      
  value_text                      TEXT,         
  value_numeric                   DOUBLE,       
  order_id                        INT(11),      
  loc_registered                  VARCHAR(255), 
  encounter_location_id           INT(11),
  encounter_location              VARCHAR(255),
  site                        VARCHAR(255),
  unknown_patient                 VARCHAR(50),  
  gender                          VARCHAR(50),  
  age_at_encounter                INT(11),      
  order_number                    VARCHAR(50), 
  orderable                       VARCHAR(255), 
  test                            VARCHAR(255), 
  lab_id                          VARCHAR(255),   
  LOINC                           VARCHAR(255),   
  result                          TEXT,         
  specimen_collection_date        DATETIME,     
  specimen_collection_entry_date  DATETIME,     
  user_entered                    TEXT,
  units                           VARCHAR(255), 
  reason_not_performed_concept_id INT(11),      
  reason_not_performed            VARCHAR(255), 
  results_date_obs_id             INT(11),      
  results_date                    DATETIME,     
  results_entry_date              DATETIME,
  index_asc                       INT,
  index_desc                      INT
);

-- The following porcedure populates table temp_lab_concepts with all of the concept_ids of reportable labs
call populate_lab_concepts();

-- insert labs with results
INSERT into temp_labresults
	(obs_id,
	patient_id,
	encounter_id,
	test_concept_id,
	order_id,
	value_coded_concept_id,
	value_numeric,
	value_text)	
select 
	o.obs_id, 
	o.person_id, 
	o.encounter_id , 
	o.concept_id, 
	o.order_id, 
	o.value_coded, 
	o.value_numeric, 
	o.value_text
from obs o 
inner join temp_lab_concepts c on c.concept_id = o.concept_id
where o.voided = 0
and (value_coded is not null or value_numeric is not null or value_text is not null)
and (@startDate is null or DATE(o.obs_datetime) >= DATE(@startDate))
and (@endDate is null or DATE(o.obs_datetime) <= DATE(@endDate));

-- insert labs not performed
INSERT into temp_labresults
	(obs_id,
	patient_id,
	encounter_id,
	order_id,
	reason_not_performed_concept_id)
select 
	o.obs_id, 
	o.person_id, 
	o.encounter_id, 
	o.order_id,
	o.value_coded 
from obs o 
where o.voided = 0
and concept_id = @not_performed
and (@startDate is null or DATE(o.obs_datetime) >= DATE(@startDate))
and (@endDate is null or DATE(o.obs_datetime) <= DATE(@endDate));

create index temp_labresults_pi on temp_labresults(patient_id);
create index temp_labresults_ei on temp_labresults(encounter_id);
create index temp_labresults_oi on temp_labresults(order_id);

-- patient level columns
DROP TEMPORARY TABLE IF EXISTS temp_lab_patient;
CREATE TEMPORARY TABLE temp_lab_patient
(
 patient_id      INT(11),      
 emr_id          VARCHAR(50),  
 unknown_patient VARCHAR(50),  
 gender          VARCHAR(50),  
 loc_registered  VARCHAR(255) 
 );
 
insert into temp_lab_patient(patient_id)
select distinct patient_id from temp_labresults;

create index temp_lab_patient_pi on temp_lab_patient(patient_id);

-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_lab_emr_ids;
create temporary table temp_lab_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_lab_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = @primary_id_uuid or pit.uuid = @primary_id_uuid)
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_lab_patient);

update temp_lab_patient t set t.emr_id = (select i.identifier from temp_lab_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- unknown patients as unknown_patient(): a non-voided 'Unknown patient' attribute
drop temporary table if exists temp_lab_unknown;
create temporary table temp_lab_unknown (person_id int primary key)
select distinct a.person_id
from person_attribute a
inner join person_attribute_type pat on pat.person_attribute_type_id = a.person_attribute_type_id
where pat.name = 'Unknown patient'
  and a.voided = 0
  and a.person_id in (select patient_id from temp_lab_patient);

update temp_lab_patient t
inner join temp_lab_unknown u on u.person_id = t.patient_id
set t.unknown_patient = u.person_id;

-- gender (as gender(): non-voided person only)
update temp_lab_patient t
inner join person p on p.person_id = t.patient_id and p.voided = 0
set t.gender = p.gender;

-- location registered (as loc_registered(): location of the patient's first registration encounter by id)
drop temporary table if exists temp_lab_registration;
create temporary table temp_lab_registration (patient_id int primary key, encounter_id int)
select e.patient_id, min(e.encounter_id) as encounter_id
from encounter e
inner join temp_lab_patient p on p.patient_id = e.patient_id
where e.encounter_type = @registration_enc_type
and e.voided = 0
group by e.patient_id;

update temp_lab_patient t
inner join temp_lab_registration r on r.patient_id = t.patient_id
inner join encounter e on e.encounter_id = r.encounter_id
inner join location l on l.location_id = e.location_id
set t.loc_registered = l.name;

update temp_labresults t
inner join temp_lab_patient p on t.patient_id = p.patient_id
set t.emr_id =  p.emr_id,
	t.unknown_patient =  p.unknown_patient,
	t.gender =  p.gender,
	t.loc_registered =  p.loc_registered;

-- encounter level columns
DROP TEMPORARY TABLE IF EXISTS temp_lab_encounter;
CREATE TEMPORARY TABLE temp_lab_encounter
(
 patient_id               INT(11),
 visit_id                 INT(11),
 encounter_id             INT(11),
 encounter_type_id        INT(11),
 encounter_type           VARCHAR(255),
 encounter_location_id    INT(11),
 encounter_location       VARCHAR(255),
 site                 VARCHAR(255),
 date_created             DATETIME,
 creator                  INT(11),
 user_entered             TEXT,
 age_at_encounter         DOUBLE,       
 specimen_collection_date DATETIME      
 );
 
insert into temp_lab_encounter(encounter_id)
select distinct encounter_id from temp_labresults;

create index temp_lab_patient_ei on temp_lab_encounter(encounter_id);
  
update temp_lab_encounter t
inner join encounter e on e.encounter_id = t.encounter_id
set t.patient_id = e.patient_id ,
 	t.encounter_location_id = e.location_id,
 	t.encounter_type_id = e.encounter_type, 
	t.specimen_collection_date = e.encounter_datetime, 
	t.date_created = e.date_created,
	t.creator = e.creator,
	t.visit_id = e.visit_id;

update temp_lab_encounter t
inner join encounter_type et on et.encounter_type_id = t.encounter_type_id
set t.encounter_type = et.name;

create index temp_lab_encounter_li on temp_lab_encounter(encounter_location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_lab_encounter t
inner join locations ls on ls.location_id = t.encounter_location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- user entered, once per user
drop temporary table if exists temp_lab_users;
create temporary table temp_lab_users (creator int primary key, user_entered text);
insert into temp_lab_users (creator)
select distinct creator from temp_lab_encounter where creator is not null;
-- user names as person_name_of_user(): the user's non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_lab_user_names;
create temporary table temp_lab_user_names
(person_name_id int primary key, user_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_lab_user_names_pick (user_id, preferred, date_created, person_name_id))
select pn.person_name_id, u.user_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id
where pn.voided = 0
  and u.user_id in (select creator from temp_lab_users);

update temp_lab_users t set t.user_entered = (select concat(n.given_name, ' ', n.family_name) from temp_lab_user_names n where n.user_id = t.creator order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

update temp_lab_encounter t
inner join temp_lab_users u on u.creator = t.creator
set t.user_entered = u.user_entered;

-- age at encounter (as age_at_enc())
update temp_lab_encounter t
inner join encounter e on e.encounter_id = t.encounter_id
inner join person p on p.person_id = e.patient_id and p.person_id = t.patient_id
set t.age_at_encounter = ROUND(TIMESTAMPDIFF(YEAR, p.birthdate, e.encounter_datetime));

update temp_labresults t
inner join temp_lab_encounter e on e.encounter_id = t.encounter_id
set t.encounter_location_id = e.encounter_location_id,
	t.encounter_type = e.encounter_type,
	t.encounter_location =  e.encounter_location,
	t.site = e.site,
	t.specimen_collection_date = e.specimen_collection_date,
	t.specimen_collection_entry_date =  e.date_created,
	t.age_at_encounter = e.age_at_encounter,
	t.user_entered = e.user_entered,
	t.visit_id = e.visit_id;

-- order level columns
DROP TEMPORARY TABLE IF EXISTS temp_lab_orders;
CREATE TEMPORARY TABLE temp_lab_orders
(
 order_id             INT(11),      
 order_number         VARCHAR(50),  
 orderable_concept_id INT(11),      
 orderable            VARCHAR(255), 
 lab_id               VARCHAR(255)  
 );

insert into temp_lab_orders (order_id) 
select DISTINCT order_id from temp_labresults where order_id is not null;

create index temp_lab_orders_oi on temp_lab_orders(order_id);

update temp_lab_orders t
inner join orders o on o.order_id = t.order_id
set t.order_number = o.order_number,
	t.orderable_concept_id = o.concept_id,
	t.lab_id = o.accession_number; 

update temp_lab_orders t set orderable = concept_name(orderable_concept_id, @locale);

update temp_labresults t 
inner join temp_lab_orders o on o.order_id = t.order_id
set t.order_number = o.order_number,
	t.orderable = o.orderable,
	t.lab_id = o.lab_id;

-- update test-level columns
update temp_labresults t 
set test = concept_name(test_concept_id, @locale);

update temp_labresults t
set result = 
	case 
		when value_coded_concept_id is not null then concept_name(value_coded_concept_id, @locale)
		when value_numeric is not null then value_numeric
		else value_text
	end;

-- LOINC codes, as retrieveConceptMapping(): the test's SAME-AS LOINC terms, once per test concept
drop temporary table if exists temp_lab_loinc;
create temporary table temp_lab_loinc (concept_id int primary key, loinc varchar(255))
select crm.concept_id, group_concat(distinct crt.code order by crt.code separator ' | ') as loinc
from concept_reference_map crm
inner join concept_reference_term crt on crt.concept_reference_term_id = crm.concept_reference_term_id and crt.retired = 0
inner join concept_reference_source crs on crs.concept_source_id = crt.concept_source_id and crs.retired = 0 and crs.name = 'LOINC'
inner join concept_map_type cmt on cmt.concept_map_type_id = crm.concept_map_type_id
  and cmt.uuid = '35543629-7d8c-11e1-909d-c80aa9edcf4e' -- 'SAME-AS'
where crm.concept_id in (select test_concept_id from temp_labresults)
group by crm.concept_id;

update temp_labresults t
inner join temp_lab_loinc l on l.concept_id = t.test_concept_id
set t.LOINC = l.loinc;

UPDATE temp_labresults t
INNER JOIN concept_numeric cu ON cu.concept_id = t.test_concept_id
SET t.units = cu.units;

UPDATE temp_labresults t
set reason_not_performed = concept_name(reason_not_performed_concept_id, @locale);

-- each encounter's latest entered result date obs (highest obs_id), so the UPDATE matches one row (P10)
drop temporary table if exists temp_lab_result_date;
create temporary table temp_lab_result_date (encounter_id int, obs_id int, index (encounter_id))
select o.encounter_id, max(o.obs_id) as obs_id
from obs o
inner join temp_lab_encounter e on e.encounter_id = o.encounter_id
where o.voided = 0 and o.concept_id = @result_date
group by o.encounter_id;

update temp_labresults t
inner join temp_lab_result_date l on l.encounter_id = t.encounter_id
inner join obs o on o.obs_id = l.obs_id
set results_date = o.value_datetime,
	results_entry_date = o.date_created;

create index temp_labresults_vi on temp_labresults(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_labresults t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- index_asc/index_desc: each patient's results numbered by specimen collection date, then obs_id (P11 form)
drop temporary table if exists temp_labresults_order;
create temporary table temp_labresults_order (index (patient_id, specimen_collection_date, obs_id))
select patient_id, specimen_collection_date, obs_id from temp_labresults;

update temp_labresults t set t.index_asc =
    (select count(*) from temp_labresults_order c
     where c.patient_id = t.patient_id
       and (c.specimen_collection_date < t.specimen_collection_date
            or (c.specimen_collection_date = t.specimen_collection_date and c.obs_id < t.obs_id))) + 1;

update temp_labresults t set t.index_desc =
    (select count(*) from temp_labresults_order c
     where c.patient_id = t.patient_id
       and (c.specimen_collection_date > t.specimen_collection_date
            or (c.specimen_collection_date = t.specimen_collection_date and c.obs_id > t.obs_id))) + 1;

-- select final output
SELECT
	if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',t.obs_id),t.obs_id) "obs_id",
	if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',t.patient_id),t.patient_id) "patient_id",
	t.emr_id,
    if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',t.visit_id),t.visit_id) "visit_id",
    t.visit_location,
    if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',t.encounter_id),t.encounter_id) "encounter_id",
    t.encounter_type,
    t.encounter_location,
    t.site,
    t.loc_registered,
    t.unknown_patient,
    t.gender,
    t.age_at_encounter,
	if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',t.order_number),t.order_number) "order_number",    
    t.orderable,
    test,
    t.lab_id,							   
    t.LOINC,							   
    DATE(t.specimen_collection_date) "specimen_collection_date",
    t.specimen_collection_entry_date,
    t.user_entered,
    DATE(t.results_date) "results_date",
    t.results_entry_date,
	t.result,
	t.units,
	t.reason_not_performed,
	t.index_asc,
	t.index_desc
FROM temp_labresults t;
