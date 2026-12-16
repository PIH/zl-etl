set @partition = '${partitionNum}';
select et.encounter_type_id into @chemo_form from encounter_type et where uuid = '828964fa-17eb-446e-aba4-e940b0f4be5b';

drop temporary table if exists chemo_regimens;
create temporary table chemo_regimens
(emr_id varchar(25),
obs_id int(11),
encounter_id int(11),
patient_id int(11),
encounter_datetime datetime,
chemo_regimen_id int(11),
chemo_regimen_name varchar(255),
other_regimen text
);

set @chemo_regimen_id = concept_from_mapping('PIH','10506');

insert into chemo_regimens(obs_id, encounter_id, patient_id,chemo_regimen_id, encounter_datetime)
select o.obs_id, o.encounter_id,person_id, value_coded, e.encounter_datetime from obs o
inner join encounter e on e.encounter_id = o.encounter_id and e.encounter_type  = @chemo_form
where o.voided = 0
and o.concept_id = @chemo_regimen_id
;

create index chemo_regimens_oi on chemo_regimens(obs_id);

-- emr_id
drop temporary table if exists temp_emrids;
create temporary table temp_emrids
(
    patient_id int(11),
    emr_id     varchar(50)
);

insert into temp_emrids(patient_id)
select DISTINCT patient_id
from chemo_regimens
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

update chemo_regimens t
inner join temp_emrids i on i.patient_id = t.patient_id
set t.emr_id = i.emr_id;

-- regimens
update chemo_regimens 
set chemo_regimen_name = concept_name(chemo_regimen_id, 'en');

-- other_regimen: as obs_comments(encounter_id, 'PIH','10506','PIH','5622'), the comment of the encounter's latest
-- (date_created, obs_id) "other" regimen obs
set @c_pih_5622 = concept_from_mapping('PIH','5622');
drop temporary table if exists temp_other_regimen;
create temporary table temp_other_regimen
select o.encounter_id, o.date_created, o.obs_id, o.comments
from (select distinct encounter_id from chemo_regimens where chemo_regimen_name = 'Other') t
inner join obs o on o.encounter_id = t.encounter_id
where o.voided = 0
and o.concept_id = @chemo_regimen_id
and o.value_coded = @c_pih_5622;
create index temp_other_regimen_ei on temp_other_regimen(encounter_id, date_created, obs_id);

update chemo_regimens t
set other_regimen = (select r.comments from temp_other_regimen r where r.encounter_id = t.encounter_id
                     order by r.date_created desc, r.obs_id desc limit 1)
where chemo_regimen_name = 'Other';

select 
emr_id,
concat(@partition, '-', obs_id),
concat(@partition, '-', encounter_id),
encounter_datetime,
chemo_regimen_name,
other_regimen
from chemo_regimens;
