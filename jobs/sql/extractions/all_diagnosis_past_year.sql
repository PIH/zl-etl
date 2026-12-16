SET @locale = 'en';
SET @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_diagnoses;
CREATE TEMPORARY TABLE temp_diagnoses
(
 patient_id               int(11),       
 dossierId                varchar(50),    
 patient_primary_id       varchar(50),    
 loc_registered           varchar(255),   
 unknown_patient          varchar(50),    
 gender                   varchar(50),    
 department               varchar(255),   
 commune                  varchar(255),   
 section                  varchar(255),   
 locality                 varchar(255),   
 street_landmark          varchar(255),   
 birthdate                datetime,       
 birthdate_estimated      boolean,        
 section_communale_CDC_ID varchar(11),   
 encounter_id             int(11),
 age_at_encounter         int(3),
 encounter_location       varchar(255),
 site                 varchar(255),
 encounter_type           varchar(255),
 entered_by               varchar(1000),
 provider                 varchar(1000),
 visit_id                 int(11),
 visit_location           varchar(255),
 obs_id                   int(11),
 obs_group_id             int(11),       
 obs_datetime             datetime,       
 diagnosis_entered        text,           
 dx_order                 varchar(255),   
 certainty                varchar(255),   
 coded                    varchar(255),   
 diagnosis_concept        int(11),        
 diagnosis_coded_fr       varchar(255),   
 date_created             datetime,      
 icd10_code               varchar(255),   
 notifiable               int(1),         
 urgent                   int(1),         
 santeFamn                int(1),         
 psychological            int(1),         
 pediatric                int(1),         
 outpatient               int(1),         
 ncd                      int(1),         
 non_diagnosis            int(1),         
 ed                       int(1),         
 age_restricted           int(1),         
 oncology                 int(1),
 retrospective            boolean
 );

set @c_pih_3064 = concept_from_mapping('PIH','3064');
-- insert diagnoses obs groups for coded dxs
insert into temp_diagnoses (
patient_id,
encounter_id,
obs_id,
obs_group_id,
obs_datetime,
date_created, 
diagnosis_concept,
coded
)
select 
o.person_id,
o.encounter_id,
obs_id,
o.obs_group_id,
o.obs_datetime,
o.date_created,
o.value_coded, 
1 
from obs o 
where concept_id = @c_pih_3064
AND o.voided = 0
AND (date(o.obs_datetime) >=DATE_SUB(DATE_ADD(LAST_DAY(NOW() ), INTERVAL 1 DAY), INTERVAL 13 MONTH))
AND (date(o.obs_datetime) <=date(NOW()))
;
-- non coded dxs, with their diagnosis group so they get dx_order and certainty below
set @c_pih_diagnosis_or_problem_non_coded = concept_from_mapping('PIH','Diagnosis or problem, non-coded');
insert into temp_diagnoses (
patient_id,
encounter_id,
obs_id,
obs_group_id,
obs_datetime,
date_created,
diagnosis_entered,
coded
)
select 
o.person_id,
o.encounter_id,
o.obs_id,
o.obs_group_id,
o.obs_datetime,
o.date_created,
o.value_text,
0
from obs o 
where concept_id = @c_pih_diagnosis_or_problem_non_coded
AND o.voided = 0
AND (date(o.obs_datetime) >=DATE_SUB(DATE_ADD(LAST_DAY(NOW() ), INTERVAL 1 DAY), INTERVAL 13 MONTH))
AND (date(o.obs_datetime) <=date(NOW()))
;

create index temp_diagnoses_e on temp_diagnoses(encounter_id);
create index temp_diagnoses_p on temp_diagnoses(patient_id);
create index temp_diagnoses_o on temp_diagnoses(obs_id);
create index temp_diagnoses_og on temp_diagnoses(obs_group_id);
create index temp_diagnoses_dc on temp_diagnoses(diagnosis_concept);

 -- diagnosis info
DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.value_coded_name_id ,o.comments 
from obs o
inner join temp_diagnoses t on t.obs_group_id = o.obs_group_id
where o.voided = 0;

create index temp_obs_concept_id on temp_obs(concept_id);
create index temp_obs_ogi on temp_obs(obs_group_id);
create index temp_obs_ci1 on temp_obs(obs_group_id, concept_id);
create index temp_obs_oi on temp_obs(obs_id);

-- each question's latest entered obs in the diagnosis group (highest obs_id), so the UPDATEs below match one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_obs_group_latest;
create temporary table temp_obs_group_latest (obs_group_id int, concept_id int, obs_id int, index (obs_group_id, concept_id))
select obs_group_id, concept_id, max(obs_id) as obs_id from temp_obs
where obs_group_id is not null
group by obs_group_id, concept_id;

 -- details for coded diagnoses
update temp_diagnoses t set t.diagnosis_entered = concept_name(diagnosis_concept,'en') where coded = 1;
update temp_diagnoses t set t.diagnosis_coded_fr = concept_name(diagnosis_concept,'fr') where coded = 1;

set @c_pih_7537 = concept_from_mapping('PIH','7537');
update temp_diagnoses t
inner join temp_obs_group_latest l on l.obs_group_id = t.obs_group_id and l.concept_id = @c_pih_7537
inner join temp_obs o on o.obs_id = l.obs_id
set t.dx_order = concept_name(o.value_coded, @locale);

set @c_pih_1379 = concept_from_mapping('PIH','1379');
update temp_diagnoses t
inner join temp_obs_group_latest l on l.obs_group_id = t.obs_group_id and l.concept_id = @c_pih_1379
inner join temp_obs o on o.obs_id = l.obs_id
set t.certainty = concept_name(o.value_coded, @locale);

-- diagnosis concept-level info
DROP TEMPORARY TABLE IF EXISTS temp_dx_concept;
CREATE TEMPORARY TABLE temp_dx_concept
(
 diagnosis_concept int(11),       
 icd10_code        varchar(255), 
 notifiable        int(1),       
 urgent            int(1),       
 santeFamn         int(1),       
 psychological     int(1),       
 pediatric         int(1),       
 outpatient        int(1),       
 ncd               int(1),       
 non_diagnosis     int(1),        
 ed                int(1),        
 age_restricted    int(1),       
 oncology          int(1)        
);
   
insert into temp_dx_concept(diagnosis_concept)
select distinct diagnosis_concept from temp_diagnoses where coded = 1;

create index temp_dx_patient_dc on temp_dx_concept(diagnosis_concept);


-- ICD-10 code as retrieveICD10(): candidate mappings copied once, then picked per concept in its order
drop temporary table if exists temp_dx_icd10;
create temporary table temp_dx_icd10
(
 concept_id int(11),
 same_as    int(1),
 code       varchar(255),
 term_id    int(11),
 index temp_dx_icd10_c (concept_id)
);
insert into temp_dx_icd10
select crm.concept_id, if(cmt.uuid = '35543629-7d8c-11e1-909d-c80aa9edcf4e', 0, 1), crt.code, crt.concept_reference_term_id
from concept_reference_map crm
inner join (select diagnosis_concept from temp_dx_concept) dc on dc.diagnosis_concept = crm.concept_id
inner join concept_reference_term crt on crm.concept_reference_term_id = crt.concept_reference_term_id
inner join concept_reference_source crs on crt.concept_source_id = crs.concept_source_id and crs.retired = 0
inner join concept_map_type cmt on cmt.concept_map_type_id = crm.concept_map_type_id
where crt.retired = 0
and crs.name = 'ICD-10-WHO';

update temp_dx_concept t set t.icd10_code = (select x.code from temp_dx_icd10 x where x.concept_id = t.diagnosis_concept order by x.same_as, x.code, x.term_id limit 1);
    
select concept_id into @non_diagnoses from concept where uuid = 'a2d2124b-fc2e-4aa2-ac87-792d4205dd8d';    
set @c_pih_8612 = concept_from_mapping('PIH','8612');
set @c_pih_7957 = concept_from_mapping('PIH','7957');
set @c_pih_7679 = concept_from_mapping('PIH','7679');
set @c_pih_7942 = concept_from_mapping('PIH','7942');
set @c_pih_7933 = concept_from_mapping('PIH','7933');
set @c_pih_7936 = concept_from_mapping('PIH','7936');
set @c_pih_7935 = concept_from_mapping('PIH','7935');
set @c_pih_7934 = concept_from_mapping('PIH','7934');
set @c_pih_7677 = concept_from_mapping('PIH','7677');
set @c_pih_8934 = concept_from_mapping('PIH','8934');
update temp_dx_concept t set t.notifiable = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_8612)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_8612 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.santeFamn = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7957)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7957 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.urgent = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7679)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7679 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.psychological = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7942)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7942 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.pediatric = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7933)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7933 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.outpatient = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7936)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7936 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.ncd = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7935)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7935 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.non_diagnosis = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @non_diagnoses)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @non_diagnoses and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.ed = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7934)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7934 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.age_restricted = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_7677)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_7677 and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.oncology = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @c_pih_8934)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @c_pih_8934 and cs2.concept_id = t.diagnosis_concept), 1, null);

update temp_diagnoses d
inner join temp_dx_concept dc on dc.diagnosis_concept = d.diagnosis_concept
set d.icd10_code = dc.icd10_code,
	d.notifiable = dc.notifiable,
	d.urgent = dc.urgent,
	d.santeFamn = dc.santeFamn,
	d.psychological = dc.psychological,
	d.pediatric = dc.pediatric,
	d.outpatient = dc.outpatient,
	d.ncd = dc.ncd,
	d.non_diagnosis = dc.non_diagnosis,
	d.ed = dc.ed,
	d.age_restricted = dc.age_restricted,
	d.oncology = dc.oncology;


-- patient level info
DROP TEMPORARY TABLE IF EXISTS temp_dx_patient;
CREATE TEMPORARY TABLE temp_dx_patient
(
patient_id               int(11),      
dossierId                varchar(50),  
patient_primary_id       varchar(50),  
loc_registered           varchar(255), 
unknown_patient          varchar(50),  
gender                   varchar(50),  
department               varchar(255), 
commune                  varchar(255), 
section                  varchar(255),  
locality                 varchar(255), 
street_landmark          varchar(255), 
birthdate                datetime,     
birthdate_estimated      boolean,      
section_communale_CDC_ID varchar(11)    
    );
   
insert into temp_dx_patient(patient_id)
select distinct patient_id from temp_diagnoses;

create index temp_dx_patient_pi on temp_dx_patient(patient_id);

set @primary_emr_id_type = metadata_uuid('org.openmrs.module.emrapi', 'emr.primaryIdentifierType');
set @primary_emr_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where name = @primary_emr_id_type or uuid = @primary_emr_id_type order by patient_identifier_type_id limit 1);
set @dossier_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566' order by patient_identifier_type_id limit 1);
-- candidate identifiers of the job's patients, picked per patient below in patient_identifier()'s /
-- dosid()'s own order (P6: one read of patient_identifier, then picks from an indexed temp table)
drop temporary table if exists temp_dx_ids;
create temporary table temp_dx_ids
(
 patient_identifier_id int(11) primary key,
 patient_id            int(11),
 identifier_type       int(11),
 identifier            varchar(50),
 preferred             tinyint(1),
 date_created          datetime,
 index temp_dx_ids_pt (patient_id, identifier_type)
);
insert into temp_dx_ids
select i.patient_identifier_id, i.patient_id, i.identifier_type, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join (select patient_id from temp_dx_patient) pts on pts.patient_id = i.patient_id
where i.voided = 0
and i.identifier_type in (@primary_emr_id_type_id, @dossier_id_type_id);

update temp_dx_patient t set t.patient_primary_id = (select i.identifier from temp_dx_ids i where i.patient_id = t.patient_id and i.identifier_type = @primary_emr_id_type_id
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_dx_patient t set t.dossierid = (select i.identifier from temp_dx_ids i where i.patient_id = t.patient_id and i.identifier_type = @dossier_id_type_id
     order by i.preferred desc, i.date_created asc, i.patient_identifier_id asc limit 1);

-- location of each patient's first registration encounter (as loc_registered()), in one grouped pass
set @et_registration = encounter_type('873f968a-73a8-4f9c-ac78-9f4778b751b6');
update temp_dx_patient t
inner join (select e.patient_id, min(e.encounter_id) as encounter_id
            from encounter e
            where e.encounter_type = @et_registration
            and e.voided = 0
            group by e.patient_id) r on r.patient_id = t.patient_id
inner join encounter e on e.encounter_id = r.encounter_id
inner join location l on l.location_id = e.location_id
set t.loc_registered = l.name;

-- unknown patient flag as unknown_patient(): the patient's id when a non-voided Unknown patient attribute exists
set @unknown_patient_attr = (select person_attribute_type_id from person_attribute_type where name = 'Unknown patient');
update temp_dx_patient t
inner join (select distinct person_id from person_attribute
            where person_attribute_type_id = @unknown_patient_attr and voided = 0) u on u.person_id = t.patient_id
set t.unknown_patient = u.person_id;

update temp_dx_patient t
inner join person p on p.person_id = t.patient_id and p.voided = 0
set t.gender = p.gender;

update temp_dx_patient t
inner join person p on p.person_id  = t.patient_id
set t.birthdate = p.birthdate,
	t.birthdate_estimated = p.birthdate_estimated;

-- each patient's address, picked once per patient (P4)
drop temporary table if exists temp_dx_address;
create temporary table temp_dx_address (patient_id int, person_address_id int, index (patient_id));
insert into temp_dx_address (patient_id, person_address_id)
select t.patient_id,
	(select a2.person_address_id from person_address a2
	where a2.person_id = t.patient_id
	and a2.voided = 0
	order by preferred desc, date_created desc, a2.person_address_id desc limit 1)
from temp_dx_patient t;

update temp_dx_patient t
inner join temp_dx_address da on da.patient_id = t.patient_id
inner join person_address a on a.person_address_id = da.person_address_id
set 	t.department = a.state_province,
	t.commune = a.city_village,
	t.section = a.address3,
	t.locality = a.address1,
	t.street_landmark = a.address2;

-- section communale CDC id as cdc_id(): the address hierarchy section of the patient's picked address
-- (same pick as cdc_id(); the lowest entry id if the names match more than one section)
update temp_dx_patient t
inner join (select da.patient_id, min(ahe_section.address_hierarchy_entry_id) as section_id
            from temp_dx_address da
            inner join person_address pa on pa.person_address_id = da.person_address_id
            inner join address_hierarchy_entry ahe_country on ahe_country.name = pa.country
            inner join address_hierarchy_entry ahe_dept on ahe_dept.level_id = ahe_country.level_id + 1 and ahe_dept.parent_id = ahe_country.address_hierarchy_entry_id and ahe_dept.name = pa.state_province
            inner join address_hierarchy_entry ahe_commune on ahe_commune.level_id = ahe_dept.level_id + 1 and ahe_commune.parent_id = ahe_dept.address_hierarchy_entry_id and ahe_commune.name = pa.city_village
            inner join address_hierarchy_entry ahe_section on ahe_section.level_id = ahe_commune.level_id + 1 and ahe_section.parent_id = ahe_commune.address_hierarchy_entry_id and ahe_section.name = pa.address3
            group by da.patient_id) s on s.patient_id = t.patient_id
inner join address_hierarchy_entry ahe on ahe.address_hierarchy_entry_id = s.section_id
set t.section_communale_CDC_ID = ahe.user_generated_id;

update temp_diagnoses t
inner join temp_dx_patient p on t.patient_id = p.patient_id
set t.dossierId = p.dossierId,
	t.patient_primary_id = p.patient_primary_id,
	t.loc_registered = p.loc_registered,
	t.unknown_patient = p.unknown_patient,
	t.gender = p.gender,
	t.department = p.department,
	t.commune = p.commune,
	t.section = p.section,
	t.locality = p.locality,
	t.street_landmark = p.street_landmark,
	t.birthdate = p.birthdate,
	t.birthdate_estimated = p.birthdate_estimated,
	t.section_communale_CDC_ID = p.section_communale_CDC_ID;

-- encounter level information
DROP TEMPORARY TABLE IF EXISTS temp_dx_encounter;
CREATE TEMPORARY TABLE temp_dx_encounter
(
 patient_id          int(11),
 encounter_id        int(11),
 encounter_location_id int(11),
 encounter_location  varchar(255),
 site            varchar(255),
 encounter_type_id   int(11),
 encounter_type      varchar(255),
 age_at_encounter    int(3),
 entered_by_user_id  int(11),
 entered_by          varchar(255),
 provider            varchar(255),
 date_created        datetime,
 visit_id            int(11),
 birthdate           datetime,
 birthdate_estimated boolean
);

insert into temp_dx_encounter(encounter_id)
select distinct encounter_id from temp_diagnoses;

create index temp_dx_encounter_ei on temp_dx_encounter(encounter_id);   

update temp_dx_encounter t
inner join encounter e on e.encounter_id  = t.encounter_id
set t.entered_by_user_id = e.creator,
	t.visit_id = e.visit_id,
	t.encounter_type_id = e.encounter_type,
	t.patient_id = e.patient_id,
	t.encounter_location_id = e.location_id,
	t.date_created = e.date_created 
;

create index temp_dx_encounter_li on temp_dx_encounter(encounter_location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_dx_encounter t
inner join locations ls on ls.location_id = t.encounter_location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;
-- user entered: once per user
drop temporary table if exists temp_dx_users;
create temporary table temp_dx_users (user_id int primary key, user_name varchar(255));
insert into temp_dx_users (user_id)
select distinct entered_by_user_id from temp_dx_encounter where entered_by_user_id is not null;
-- user names as person_name_of_user(): candidate names copied once, then picked per user in its order
drop temporary table if exists temp_dx_user_names;
create temporary table temp_dx_user_names
(
 user_id        int(11),
 person_name_id int(11),
 preferred      tinyint(1),
 date_created   datetime,
 given_name     varchar(50),
 family_name    varchar(50),
 index temp_dx_user_names_u (user_id)
);
insert into temp_dx_user_names
select u.user_id, pn.person_name_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0
where u.user_id in (select user_id from temp_dx_users);

update temp_dx_users t
set t.user_name = (select concat(n.given_name, ' ', n.family_name) from temp_dx_user_names n
                   where n.user_id = t.user_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

create index temp_dx_encounter_ui on temp_dx_encounter(entered_by_user_id);
update temp_dx_encounter t
inner join temp_dx_users u on u.user_id = t.entered_by_user_id
set t.entered_by = u.user_name;

update temp_dx_encounter t
inner join encounter_type et on et.encounter_type_id = t.encounter_type_id
set t.encounter_type = et.name;

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
drop temporary table if exists temp_dx_provider;
create temporary table temp_dx_provider (encounter_id int primary key, encounter_provider_id int, provider_name varchar(255));
insert into temp_dx_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join temp_dx_encounter t on t.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_dx_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) as person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider)
            group by person_id) n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

update temp_dx_encounter t
inner join temp_dx_provider p on p.encounter_id = t.encounter_id
set t.provider = p.provider_name;

-- age at encounter, as age_at_enc()
update temp_dx_encounter t
inner join encounter e on e.encounter_id = t.encounter_id
inner join person p on p.person_id = e.patient_id
set t.age_at_encounter = TIMESTAMPDIFF(YEAR, p.birthdate, e.encounter_datetime);

update temp_diagnoses t
inner join temp_dx_encounter e on e.encounter_id = t.encounter_id
set t.age_at_encounter = e.age_at_encounter,
	t.date_created = e.date_created,
	t.encounter_id = e.encounter_id,
	t.encounter_location = e.encounter_location,
	t.site = e.site,
	t.encounter_type = e.encounter_type,
	t.entered_by = e.entered_by,
	t.provider = e.provider,
	t.visit_id = e.visit_id;

update temp_diagnoses t
-- entered more than 30 minutes after the obs datetime (full datetime, so later-day entries count)
set t.retrospective = IF(TIMESTAMPDIFF(SECOND, obs_datetime, date_created) > 1800,1,0) ;

create index temp_diagnoses_vi on temp_diagnoses(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_diagnoses t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- select final output
select
CONCAT(@partition, '-', d.patient_id) as patient_id,
d.dossierId,
d.patient_primary_id,
d.loc_registered,
d.unknown_patient,
d.gender,
d.age_at_encounter,
d.department,
d.commune,
d.section,
d.locality,
d.street_landmark,
CONCAT(@partition, '-', d.encounter_id) as encounter_id,
d.encounter_location,
d.site,
CONCAT(@partition, '-', d.obs_id) as obs_id,
d.obs_datetime,
d.entered_by,
d.provider,
d.diagnosis_entered,
d.dx_order,
d.certainty,
d.coded,
d.diagnosis_concept,
d.diagnosis_coded_fr,
d.icd10_code,
d.notifiable,
d.urgent,
d.santeFamn,
d.psychological,
d.pediatric,
d.outpatient,
d.ncd,
d.non_diagnosis,
d.ed,
d.age_restricted,
d.oncology,
d.date_created,
d.retrospective,
CONCAT(@partition, '-', d.visit_id) as visit_id,
d.visit_location,
d.birthdate,
d.birthdate_estimated,
d.encounter_type,
d.section_communale_CDC_ID
from temp_diagnoses d
;
