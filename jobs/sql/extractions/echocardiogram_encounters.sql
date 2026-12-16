-- set @startDate = '2020-06-28';
-- set @endDate = '2022-08-28';
set @partition = '${partitionNum}';

SET @locale = ifnull(@locale, GLOBAL_PROPERTY_VALUE('default_locale', 'en'));

select encounter_type_id into @echo_note from encounter_type where uuid = 'fdee591e-78ba-11e9-8f9e-2a86e4085a59'; 

DROP TEMPORARY TABLE IF EXISTS temp_echo;
CREATE TEMPORARY TABLE temp_echo
(
    patient_id                      int(11),
    dossierId                       varchar(50),
    emrid                           varchar(50),
    age 							double,
    gender 							varchar(10),
    loc_registered                  varchar(255),
    encounter_datetime              datetime,
    encounter_location              varchar(255),
    site                        varchar(255),
    provider                        varchar(255),
    encounter_id                    int(11),
    visit_id	                    int(11),
    location_id                     int(11),
    visit_location                  varchar(255),
    systolic_bp						double,
    diastolic_bp					double,
    heart_failure					bit,
    heart_rate						double,
    murmur							varchar(255),
    NYHA_class						varchar(255),
    left_ventricle_systolic_function varchar(255),
    right_ventricle_dimension		varchar(255),
    mitral_valve					varchar(255),
    pericardium						varchar(255),	
    inferior_vena_cava				varchar(255),
    left_ventricle_dimension		varchar(255),	
    pulmonary_artery_systolic_pressure	double,
    disease_category				varchar(255),
    disease_category_other_comment	varchar(255),
    peripartum_cardiomyopathy_diagnosis bit,
    ischemic_cardiomyopathy_diagnosis bit,
    study_results_changed_treatment_plan bit,
    study_results_changed_treatment_plan_comment text,
    date_created    				datetime,
    index_asc 						int,
    index_desc 						int
    );

-- insert encounters into temp table
insert into temp_echo (
  patient_id,
  encounter_id,
  visit_id,
  encounter_datetime,
  date_created,
  location_id
  )
select
  patient_id,
  encounter_id,
  visit_id,
  encounter_datetime,
  date_created,
  location_id
from encounter e
where e.encounter_type in (@echo_note)
AND ((date(e.encounter_datetime) >=@startDate) or @startDate is null)
AND ((date(e.encounter_datetime) <=@endDate)  or @endDate is null)
and voided = 0
;
create index temp_echo_ei on temp_echo(encounter_id);
create index temp_echo_pi on temp_echo(patient_id);

-- encounter and demo info
-- identifiers once per patient
set @primary_id_type_uuid = metadata_uuid('org.openmrs.module.emrapi', 'emr.primaryIdentifierType');
drop temporary table if exists temp_echo_patient;
create temporary table temp_echo_patient (patient_id int primary key, emrid varchar(50), dossierid varchar(50));
insert into temp_echo_patient(patient_id) select distinct patient_id from temp_echo;
-- candidate primary and dossier identifiers, picked per patient in patient_identifier()'s and dosid()'s orders
drop temporary table if exists temp_echo_pids;
create temporary table temp_echo_pids
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id,
	i.identifier_type in (select patient_identifier_type_id from patient_identifier_type where name = @primary_id_type_uuid or uuid = @primary_id_type_uuid) as is_primary,
	i.identifier_type in (select patient_identifier_type_id from patient_identifier_type where uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566') as is_dosid
from patient_identifier i
where i.voided = 0
and i.identifier_type in (select patient_identifier_type_id from patient_identifier_type
	where name = @primary_id_type_uuid or uuid in (@primary_id_type_uuid, 'e66645eb-03a8-4991-b4ce-e87318e37566'))
and i.patient_id in (select patient_id from temp_echo_patient);
create index temp_echo_pids_pi on temp_echo_pids(patient_id);

update temp_echo_patient t
set t.emrid = (select i.identifier from temp_echo_pids i where i.patient_id = t.patient_id and i.is_primary
	order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_echo_patient t
set t.dossierid = (select i.identifier from temp_echo_pids i where i.patient_id = t.patient_id and i.is_dosid
	order by i.preferred desc, i.date_created asc, i.patient_identifier_id asc limit 1);

update temp_echo t
inner join temp_echo_patient p on p.patient_id = t.patient_id
set t.emrid = p.emrid,
    t.dossierid = p.dossierid;

update temp_echo t
inner join person p on p.person_id = t.patient_id
set t.age = TIMESTAMPDIFF(YEAR, p.birthdate, t.encounter_datetime),
    t.gender = if(p.voided = 0, p.gender, null);

-- loc_registered: location of the first (lowest encounter_id) registration encounter
set @reg_enc_type = (select encounter_type_id from encounter_type where uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6');
drop temporary table if exists temp_echo_reg_encounter;
create temporary table temp_echo_reg_encounter (patient_id int primary key, encounter_id int);
insert into temp_echo_reg_encounter(patient_id, encounter_id)
select e.patient_id, min(e.encounter_id) from encounter e
where e.encounter_type = @reg_enc_type and e.voided = 0
and e.patient_id in (select patient_id from temp_echo_patient)
group by e.patient_id;

update temp_echo t
inner join temp_echo_reg_encounter r on r.patient_id = t.patient_id
inner join encounter e on e.encounter_id = r.encounter_id
inner join location l on l.location_id = e.location_id
set t.loc_registered = l.name;

create index temp_echo_li on temp_echo(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_echo t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- provider: the first non-voided encounter provider (by encounter_provider_id) that has a non-voided name
drop temporary table if exists temp_echo_provider;
create temporary table temp_echo_provider (encounter_id int primary key, encounter_provider_id int, provider_name varchar(255));
insert into temp_echo_provider(encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join temp_echo t on t.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

-- provider's name: lowest non-voided person_name_id per provider person
drop temporary table if exists temp_echo_provider_name;
create temporary table temp_echo_provider_name (person_id int primary key, person_name_id int);
insert into temp_echo_provider_name
select pn.person_id, min(pn.person_name_id) from person_name pn
where pn.voided = 0 and pn.person_id in (select pv.person_id from temp_echo_provider t
    inner join encounter_provider ep on ep.encounter_provider_id = t.encounter_provider_id
    inner join provider pv on pv.provider_id = ep.provider_id)
group by pn.person_id;

update temp_echo_provider t
inner join encounter_provider ep on ep.encounter_provider_id = t.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join temp_echo_provider_name n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set t.provider_name = concat(pn.given_name, ' ', pn.family_name);

update temp_echo t
inner join temp_echo_provider p on p.encounter_id = t.encounter_id
set t.provider = p.provider_name;

-- obs of the echo encounters, copied once
drop temporary table if exists temp_obs;
create temporary table temp_obs
select o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text, o.date_created
from obs o
inner join temp_echo t on t.encounter_id = o.encounter_id
where o.voided = 0;
create index temp_obs_ec on temp_obs(encounter_id, concept_id);
create index temp_obs_oi on temp_obs(obs_id);

set @c_pih_5085 = concept_from_mapping('PIH','5085');
set @c_pih_5086 = concept_from_mapping('PIH','5086');
set @c_pih_5087 = concept_from_mapping('PIH','5087');
set @c_pih_562 = concept_from_mapping('PIH','562');
set @c_pih_3139 = concept_from_mapping('PIH','3139');
set @c_pih_11994 = concept_from_mapping('PIH','11994');
set @c_pih_11997 = concept_from_mapping('PIH','11997');
set @c_pih_11998 = concept_from_mapping('PIH','11998');
set @c_pih_3993 = concept_from_mapping('PIH','3993');
set @c_pih_11999 = concept_from_mapping('PIH','11999');
set @c_pih_13595 = concept_from_mapping('PIH','13595');
set @c_pih_3991 = concept_from_mapping('PIH','3991');
set @c_pih_10529 = concept_from_mapping('PIH','10529');
set @c_pih_11973 = concept_from_mapping('PIH','11973');
set @c_pih_3064 = concept_from_mapping('PIH','3064');
set @c_pih_3129 = concept_from_mapping('PIH','3129');
set @c_ciel_139529 = concept_from_mapping('CIEL','139529');
set @c_pih_3407 = concept_from_mapping('PIH','3407');
set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');

-- vital signs
update temp_echo set systolic_bp = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_5085);
update temp_echo set diastolic_bp = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_5086);
update temp_echo set heart_rate = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_5087);
update temp_echo set murmur = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_562, @locale);
update temp_echo set NYHA_class = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_3139, @locale);

-- Echocardiogram Consultation
update temp_echo set left_ventricle_systolic_function = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11994, @locale);
update temp_echo set right_ventricle_dimension = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11997, @locale);
update temp_echo set mitral_valve = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11998, @locale);
update temp_echo set pericardium = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_3993, @locale);
update temp_echo set inferior_vena_cava = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11999, @locale);
update temp_echo set left_ventricle_dimension = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_13595, @locale);
update temp_echo set pulmonary_artery_systolic_pressure = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_3991);

-- diagnosis
update temp_echo set disease_category = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_10529, @locale);
update temp_echo set disease_category_other_comment = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_11973);

update temp_echo set peripartum_cardiomyopathy_diagnosis =  IF(obs_single_value_coded_from_temp_using_concept_id(encounter_id, @c_pih_3064, @c_pih_3129) is not null, 1, 0);
update temp_echo set ischemic_cardiomyopathy_diagnosis = IF(obs_single_value_coded_from_temp_using_concept_id(encounter_id, @c_pih_3064, @c_ciel_139529) is not null, 1, 0);

-- study_results_changed_treatment_plan
-- the latest entered obs (highest obs_id) if there is more than one
set @c_pih_13594 = concept_from_mapping('PIH','13594');
drop temporary table if exists temp_echo_plan_changed;
create temporary table temp_echo_plan_changed (encounter_id int primary key, obs_id int);
insert into temp_echo_plan_changed(encounter_id, obs_id)
select encounter_id, max(obs_id) from temp_obs
where concept_id = @c_pih_13594
group by encounter_id;

update temp_echo t
left join temp_echo_plan_changed l on l.encounter_id = t.encounter_id
left join temp_obs o on o.obs_id = l.obs_id
set study_results_changed_treatment_plan = case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end;

-- study_results_changed_treatment_plan_comment 
update temp_echo set study_results_changed_treatment_plan_comment  = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_3407);



-- indexes: position among the patient's echo encounters by encounter_datetime, date_created, encounter_id
-- (as encounter_index_asc / encounter_index_desc, which count all non-voided encounters of type 'Echocardiogram')
drop temporary table if exists temp_echo_order;
create temporary table temp_echo_order (index (patient_id, encounter_datetime, date_created, encounter_id))
select e.patient_id, e.encounter_datetime, e.date_created, e.encounter_id
from encounter e
inner join encounter_type et on et.encounter_type_id = e.encounter_type
where e.voided = 0
and et.name = 'Echocardiogram'
and e.patient_id in (select patient_id from temp_echo_patient);

update temp_echo t set index_asc =
    (select count(*) from temp_echo_order c
     where c.patient_id = t.patient_id
       and (c.encounter_datetime < t.encounter_datetime
            or (c.encounter_datetime = t.encounter_datetime and c.date_created < t.date_created)
            or (c.encounter_datetime = t.encounter_datetime and c.date_created = t.date_created and c.encounter_id <= t.encounter_id)));

update temp_echo t set index_desc =
    (select count(*) from temp_echo_order c
     where c.patient_id = t.patient_id
       and (c.encounter_datetime > t.encounter_datetime
            or (c.encounter_datetime = t.encounter_datetime and c.date_created > t.date_created)
            or (c.encounter_datetime = t.encounter_datetime and c.date_created = t.date_created and c.encounter_id >= t.encounter_id)));

-- heart failure
set @diagnosis = concept_from_mapping('CIEL',1284);
set @heart_failure = concept_from_mapping('CIEL', 139069);
set @left_heart_failure = concept_from_mapping('CIEL', 116364);
set @right_heart_failure = concept_from_mapping('CIEL', 127376);
set @isolated_right_failure = concept_from_mapping('PIH', 4000);
set @congestive_heart_failure_exacerbation = concept_from_mapping('CIEL', 162212);
set @rheumatic_heart_disease = concept_from_mapping('CIEL',113227);
set @ncd_category = concept_from_mapping('PIH', 'NCD category');

drop temporary table if exists temp_heart_failure_1 ;
create temporary table temp_heart_failure_1 as 
select person_id from obs where voided = 0 and concept_id = @diagnosis and value_coded in (
@heart_failure, 
@left_heart_failure,
@right_heart_failure,
@isolated_right_failure,
@congestive_heart_failure_exacerbation,
@rheumatic_heart_disease
) group by person_id ;


drop temporary table if exists temp_heart_failure_2 ;
create temporary table temp_heart_failure_2 as
select person_id from obs where voided = 0 and concept_id = @ncd_category and value_coded = @heart_failure group by person_id;

drop temporary table if exists temp_heart_failure_stage;
create temporary table temp_heart_failure_stage
AS
select person_id from temp_heart_failure_1
union all 
select person_id from temp_heart_failure_2;

drop temporary table if exists temp_heart_failure_final;
create temporary table temp_heart_failure_final
as
select distinct(person_id) from temp_heart_failure_stage;
create index temp_heart_failure_final_pi on temp_heart_failure_final(person_id);

update temp_echo t inner join temp_heart_failure_final th on t.patient_id = th.person_id
set heart_failure = 1;

create index temp_echo_vi on temp_echo(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_echo t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- select final output
select
patient_id,
dossierId,
emrid,
age,
gender,
loc_registered,
encounter_datetime,
encounter_location,
site,
provider,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',encounter_id),encounter_id) "encounter_id",
visit_id,
visit_location,
systolic_bp,
diastolic_bp,
heart_failure,
heart_rate,
murmur,
NYHA_class,
left_ventricle_systolic_function,
right_ventricle_dimension,
mitral_valve,
pericardium,
inferior_vena_cava,
left_ventricle_dimension,
pulmonary_artery_systolic_pressure,
disease_category,
disease_category_other_comment,
peripartum_cardiomyopathy_diagnosis,
ischemic_cardiomyopathy_diagnosis,
study_results_changed_treatment_plan,
study_results_changed_treatment_plan_comment,
date_created,
index_asc,
index_desc
from temp_echo;
