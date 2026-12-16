set @partition = '${partitionNum}';
select et.encounter_type_id into @chemo_form from encounter_type et where uuid = '828964fa-17eb-446e-aba4-e940b0f4be5b';

drop temporary table if exists chemo_encounters;
create temporary table chemo_encounters
(patient_id                int(11),
emr_id                     varchar(50),
encounter_id               int(11),
visit_id                   int(11),
visit_location             varchar(255),
encounter_datetime         datetime,
creator                    int(11),
user_entered               text,
date_created               datetime,
provider_name              varchar(255),
location_id                int(11),
encounter_location         varchar(255),
site                   varchar(255),
cycle_number               double,       
planned_chemo_sessions     double,       
treatment_plan             varchar(255), 
visit_information_comments text,
index_asc                  INT,          
index_desc                 INT       
);

insert into chemo_encounters (patient_id , visit_id, encounter_id ,encounter_datetime , creator , date_created, location_id)
select e.patient_id , e.visit_id, e.encounter_id , e.encounter_datetime , e.creator , e.date_created, e.location_id  from encounter e 
where e.voided = 0
and e.encounter_type  = @chemo_form
;

create index chemo_encounter_ei on chemo_encounters(encounter_id);

-- emr_id
drop temporary table if exists temp_emrids;
create temporary table temp_emrids
(
    patient_id int(11),
    emr_id     varchar(50)
);

insert into temp_emrids(patient_id)
select DISTINCT patient_id
from chemo_encounters
;
create index temp_emrids_patient_id on temp_emrids (patient_id);

-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
drop temporary table if exists temp_emrids_candidates;
create temporary table temp_emrids_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_emrids t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type and pit.name = 'ZL EMR ID';
update temp_emrids t set emr_id = (select c.identifier from temp_emrids_candidates c where c.patient_id = t.patient_id
                           order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);

update chemo_encounters t
inner join temp_emrids i on i.patient_id = t.patient_id
set t.emr_id = i.emr_id;

-- user entered
drop temporary table if exists temp_users;
create temporary table temp_users
(
    user_id int(11),
    user_name     text
);

insert into temp_users (user_id) 
select distinct creator from chemo_encounters;

create index temp_users_ui on temp_users (user_id);

-- as person_name_of_user(): preferred, then latest date_created, then highest id, of the user's non-voided names
drop temporary table if exists temp_users_names;
create temporary table temp_users_names (index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
from temp_users t
inner join users u on u.user_id = t.user_id
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0;
update temp_users t set user_name = (select concat(n.given_name, ' ', n.family_name) from temp_users_names n where n.user_id = t.user_id
                           order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

update chemo_encounters t
inner join temp_users u on u.user_id = t.creator
set user_entered = u.user_name;

-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update chemo_encounters t
inner join locations u on u.location_id = t.location_id
set t.encounter_location = u.location_name,
    t.site = u.site;

create index chemo_encounters_vi on chemo_encounters(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update chemo_encounters t
inner join visit v on v.visit_id = t.visit_id
inner join locations u on u.location_id = v.location_id
set t.visit_location = u.location_name,
    t.site = u.location_name;

-- provider: as provider(): the first non-voided encounter_provider (by id) whose provider has a
-- non-voided name, named by that person's first non-voided name
drop temporary table if exists temp_providers;
create temporary table temp_providers (encounter_id int primary key, encounter_provider_id int, provider_name varchar(255));
insert into temp_providers(encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from chemo_encounters t
inner join encounter_provider ep on ep.encounter_id = t.encounter_id and ep.voided = 0
inner join provider pv on pv.provider_id = ep.provider_id
where exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;
update temp_providers p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider) group by person_id) f on f.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = f.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

update chemo_encounters t
inner join temp_providers u on u.encounter_id = t.encounter_id
set t.provider_name = u.provider_name;

-- clinical observations

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, 
o.value_text,o.value_datetime, o.comments, o.date_created
from obs o
inner join chemo_encounters t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_io on temp_obs(obs_id);
create index temp_obs_ei on temp_obs(encounter_id);
create index temp_obs_ci1 on temp_obs(encounter_id,concept_id);

set @c_pih_3648 = concept_from_mapping('PIH','3648');
set @c_pih_10538 = concept_from_mapping('PIH','10538');
set @c_pih_10525 = concept_from_mapping('PIH','10525');
set @c_pih_10534 = concept_from_mapping('PIH','10534');

update chemo_encounters ce
set cycle_number = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_3648);

update chemo_encounters ce
set planned_chemo_sessions = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_10538);

update chemo_encounters ce
set treatment_plan = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_10525, @locale);

update chemo_encounters ce
set visit_information_comments = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_10534);

select
e.emr_id,
concat(@partition, '-', e.encounter_id),
concat(@partition, '-', e.visit_id),
e.visit_location,
e.encounter_datetime,
e.provider_name,
e.user_entered,
e.date_created,
e.encounter_location,
e.site,
e.cycle_number,
e.planned_chemo_sessions,
e.treatment_plan,
e.visit_information_comments,
e.index_asc,
e.index_desc
from chemo_encounters e
;
