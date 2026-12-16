set @locale =   if(@startDate is null, 'en', global_property_value('default_locale', 'en'));
set @mch_encounter = (select encounter_type_id from encounter_type where uuid = '00e5ebb2-90ec-11e8-9eb6-529269fb1459');
set @obgyn_encounter = (select encounter_type_id from encounter_type where uuid = 'd83e98fd-dc7b-420f-aa3f-36f648b4483d');
set sql_safe_updates = 0;
set @yes = 1;
set @non = 0;

drop temporary table if exists temp_mch_diagnoses;
create temporary table temp_mch_diagnoses
(
	patient_id  int,
    emr_id varchar(25),
	encounter_id int,
	encounter_location  varchar(255),
	site varchar(255),
	location_id int(11),
	obs_id  int,
	obs_group_id int,
	obs_datetime datetime,
	visit_id int,
	visit_location varchar(255),
	encounter_type varchar(100),
	entered_by varchar(255),
	provider varchar(255),
	diagnosis_concept int,
	diagnosis_entered   text,
	diagnosis_coded_fr	varchar(255),
	icd10_code			varchar(255),
	dx_order			varchar(255),
	certainty			varchar(255),
	coded				varchar(255),
	retrospective		int(1),
	date_created		datetime,
	abortion bit,
    abortion_with_complication bit,
	abortion_with_sepsis bit,
	anemia bit,
	cervical_cancer bit,
	cervical_laceration bit,
	complete_abortion bit,
	diabetes bit,
	dystocia bit,
	eclampsia bit,
	hemorrhage bit,
	hypertension bit,
	incomplete_abortion bit,
	induced_abortion bit,
	intrapartum_hemorrhage bit,
	postpartum_hemorrhage bit,
	laceration_of_perineum bit,
	malaria bit,
	postnatal_complication bit,
	preeclampsia bit,
	puerperal_infection bit,
	spontaneous_abortion bit,
	sti bit,
	threatened_abortion bit
);

-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @c_pih_visit_diagnoses = concept_from_mapping('PIH','Visit Diagnoses');
SET @diagnosis = concept_from_mapping('PIH','DIAGNOSIS');
SET @diagnosis_non_coded = concept_from_mapping('PIH','Diagnosis or problem, non-coded');
insert into temp_mch_diagnoses (
patient_id,
encounter_id,
obs_id,
obs_group_id,
obs_datetime,
encounter_type,
date_created,
diagnosis_concept,
diagnosis_entered,
diagnosis_coded_fr,
coded,
retrospective
)
select 
o.person_id,
o.encounter_id,
o.obs_id,
o.obs_group_id,
o.obs_datetime,
et.name,
o.date_created,
o.value_coded,
if(o.value_coded is null, o.value_text, concept_name(o.value_coded,'en')),
concept_name(o.value_coded,'fr'),
if(o.value_coded is null, 0,1),
if(TIMESTAMPDIFF(MINUTE, o.obs_datetime, o.date_created) > 30, @yes, @non)
from obs o
inner join obs g on g.obs_id = o.obs_group_id and g.voided = 0 and g.concept_id = @c_pih_visit_diagnoses
inner join encounter e on e.encounter_id = o.encounter_id and e.voided = 0 and e.encounter_type in (@mch_encounter, @obgyn_encounter)
left outer join encounter_type et on et.encounter_type_id = e.encounter_type and et.retired = 0
where 
o.concept_id IN (@diagnosis, @diagnosis_non_coded)
and o.voided = 0
order by o.obs_id;

create index temp_mch_diagnoses_ei on temp_mch_diagnoses(encounter_id);
create index temp_mch_diagnoses_pi on temp_mch_diagnoses(patient_id);
create index temp_mch_diagnoses_ogi on temp_mch_diagnoses(obs_group_id);

-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_diagnoses_emrids;
create temporary table temp_mch_diagnoses_emrids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_mch_diagnoses) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_mch_diagnoses_emrids_k on temp_mch_diagnoses_emrids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_diagnoses_emrids_pick;
create temporary table temp_mch_diagnoses_emrids_pick (pick_key int primary key, pick_id int);
insert into temp_mch_diagnoses_emrids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_diagnoses_emrids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_diagnoses where patient_id is not null) t;

update temp_mch_diagnoses x
inner join temp_mch_diagnoses_emrids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.emr_id = b.identifier;

update temp_mch_diagnoses tm
inner join encounter e on e.voided = 0 and tm.encounter_id = e.encounter_id
set tm.visit_id = e.visit_id,
    tm.location_id = e.location_id;

create index temp_mch_diagnoses_li on temp_mch_diagnoses(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_mch_diagnoses t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;
drop temporary table if exists temp_mch_diagnoses_creators;
create temporary table temp_mch_diagnoses_creators (user_id int primary key, user_name text);
insert into temp_mch_diagnoses_creators (user_id)
select distinct e.creator from temp_mch_diagnoses t inner join encounter e on e.encounter_id = t.encounter_id;

-- entered_by: the encounter creator's name, as encounter_creator_name() / person_name_of_user() pick it
-- (preferred, then latest entered), once per user
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_diagnoses_users;
create temporary table temp_mch_diagnoses_users
select u.user_id as pick_key, b.person_name_id as pick_id, b.preferred, b.date_created
from person_name b
inner join users u on u.person_id = b.person_id
inner join (select distinct user_id as pick_key from temp_mch_diagnoses_creators) t on t.pick_key = u.user_id
where b.voided = 0;
create index temp_mch_diagnoses_users_k on temp_mch_diagnoses_users(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_diagnoses_users_pick;
create temporary table temp_mch_diagnoses_users_pick (pick_key int primary key, pick_id int);
insert into temp_mch_diagnoses_users_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_diagnoses_users c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct user_id as pick_key from temp_mch_diagnoses_creators where user_id is not null) t;

update temp_mch_diagnoses_creators x
inner join temp_mch_diagnoses_users_pick p on p.pick_key = x.user_id
inner join person_name b on b.person_name_id = p.pick_id
set x.user_name = concat(b.given_name, ' ', b.family_name);

update temp_mch_diagnoses t
inner join encounter e on e.encounter_id = t.encounter_id
inner join temp_mch_diagnoses_creators u on u.user_id = e.creator
set t.entered_by = u.user_name;

-- provider: as provider() picks it, the first non-voided encounter provider (by encounter_provider_id) that has a
-- non-voided name, named by that person's first non-voided name (lowest person_name_id); grouped once
drop temporary table if exists temp_mch_diagnoses_provider;
create temporary table temp_mch_diagnoses_provider (encounter_id int primary key, encounter_provider_id int, person_id int, person_name_id int);
insert into temp_mch_diagnoses_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select distinct encounter_id as encounter_id from temp_mch_diagnoses) t on t.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_mch_diagnoses_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
set p.person_id = pv.person_id;

drop temporary table if exists temp_mch_diagnoses_provider_name;
create temporary table temp_mch_diagnoses_provider_name (person_id int primary key, person_name_id int);
insert into temp_mch_diagnoses_provider_name (person_id, person_name_id)
select pn.person_id, min(pn.person_name_id)
from person_name pn
inner join (select distinct person_id from temp_mch_diagnoses_provider) p on p.person_id = pn.person_id
where pn.voided = 0
group by pn.person_id;

update temp_mch_diagnoses x
inner join temp_mch_diagnoses_provider p on p.encounter_id = x.encounter_id
inner join temp_mch_diagnoses_provider_name n on n.person_id = p.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set x.provider = concat(pn.given_name, ' ', pn.family_name);

-- order and certainty: the diagnosis groups' obs read once, the latest entered (highest obs_id) per group and
-- question (as diagnoses.sql does)
set @c_pih_7537 = concept_from_mapping('PIH','7537');
set @c_pih_1379 = concept_from_mapping('PIH','1379');
drop temporary table if exists temp_mch_dx_group_obs;
create temporary table temp_mch_dx_group_obs
select o.obs_group_id, o.concept_id, max(o.obs_id) as obs_id
from obs o
inner join (select distinct obs_group_id from temp_mch_diagnoses) t on t.obs_group_id = o.obs_group_id
where o.voided = 0
and o.concept_id in (@c_pih_7537, @c_pih_1379)
group by o.obs_group_id, o.concept_id;
create index temp_mch_dx_group_obs_gc on temp_mch_dx_group_obs(obs_group_id, concept_id);

update temp_mch_diagnoses t
inner join temp_mch_dx_group_obs l on l.obs_group_id = t.obs_group_id and l.concept_id = @c_pih_7537
inner join obs o on o.obs_id = l.obs_id
set t.dx_order = concept_name(o.value_coded, @locale);

update temp_mch_diagnoses t
inner join temp_mch_dx_group_obs l on l.obs_group_id = t.obs_group_id and l.concept_id = @c_pih_1379
inner join obs o on o.obs_id = l.obs_id
set t.certainty = concept_name(o.value_coded, @locale);

-- ICD-10 codes once per diagnosis concept
drop temporary table if exists temp_mch_dx_concept;
create temporary table temp_mch_dx_concept (diagnosis_concept int primary key, icd10_code varchar(255));
insert into temp_mch_dx_concept (diagnosis_concept)
select distinct diagnosis_concept from temp_mch_diagnoses where diagnosis_concept is not null;
-- as retrieveICD10(): candidate mappings copied once, then picked per concept in its order (SAME-AS first, then code)
drop temporary table if exists temp_mch_dx_icd10;
create temporary table temp_mch_dx_icd10
(
 concept_id int(11),
 same_as    int(1),
 code       varchar(255),
 term_id    int(11),
 index temp_mch_dx_icd10_c (concept_id)
);
insert into temp_mch_dx_icd10
select crm.concept_id, if(cmt.uuid = '35543629-7d8c-11e1-909d-c80aa9edcf4e', 0, 1), crt.code, crt.concept_reference_term_id
from concept_reference_map crm
inner join temp_mch_dx_concept dc on dc.diagnosis_concept = crm.concept_id
inner join concept_reference_term crt on crm.concept_reference_term_id = crt.concept_reference_term_id
inner join concept_reference_source crs on crt.concept_source_id = crs.concept_source_id and crs.retired = 0
inner join concept_map_type cmt on cmt.concept_map_type_id = crm.concept_map_type_id
where crt.retired = 0
and crs.name = 'ICD-10-WHO';
update temp_mch_dx_concept t set t.icd10_code = (select x.code from temp_mch_dx_icd10 x where x.concept_id = t.diagnosis_concept order by x.same_as, x.code, x.term_id limit 1);
update temp_mch_diagnoses t
inner join temp_mch_dx_concept c on c.diagnosis_concept = t.diagnosis_concept
set t.icd10_code = c.icd10_code;

-- Categories
-- Abortion

set @complete_abortion = concept_from_mapping('PIH', '8001');
set @unspecified_abortion = concept_from_mapping('PIH', '7697');
set @abortion_complicated_by_hemorrhage = concept_from_mapping('PIH', '9334');
set @abortion_with_sepsis = concept_from_mapping('PIH', '8018');

update temp_mch_diagnoses tm set abortion = if(diagnosis_concept in 
(@complete_abortion, 
@unspecified_abortion, 
@abortion_complicated_by_hemorrhage), 
@yes, @non);

-- Abortion with complication
update temp_mch_diagnoses tm set abortion_with_complication = if(diagnosis_concept = @abortion_complicated_by_hemorrhage, @yes, @non);

-- Abortion with sepsis
update temp_mch_diagnoses tm set abortion_with_sepsis = if(diagnosis_concept = @abortion_with_sepsis, @yes, @non);

-- Anemia
set @acute_posthemorrhagic_anemia = concept_from_mapping('PIH', '9325');
set @anemia_in_pregnancy = concept_from_mapping('PIH', '3703');
set @anemia_iron_deficiency = concept_from_mapping('PIH', '1226');
set @idiopathic_aplastic_anemia = concept_from_mapping('PIH', '9052');
set @mild_anemia = concept_from_mapping('PIH', '9087');
set @moderate_anemia = concept_from_mapping('PIH', '9088');
set @severe_anemia = concept_from_mapping('PIH', '9089');
set @anemia = concept_from_mapping('PIH', '3');
set @congenital_anemia_from_fetal_blood_loss = concept_from_mapping('PIH', '9431');

update temp_mch_diagnoses tm set anemia = if(diagnosis_concept in (
@acute_posthemorrhagic_anemia,
@anemia_in_pregnancy,
@anemia_iron_deficiency,
@idiopathic_aplastic_anemia,
@mild_anemia,
@moderate_anemia,
@severe_anemia,
@anemia,
@congenital_anemia_from_fetal_blood_loss
), @yes, @non);

-- Cervical Cancer
set @cervical_cancer = concept_from_mapping('CIEL', '116023');
update temp_mch_diagnoses tm set cervical_cancer = if(diagnosis_concept = @cervical_cancer, @yes, @non);

-- Cervical Laceration
set @cervical_laceration = concept_from_mapping('CIEL', '145804');
update temp_mch_diagnoses tm set cervical_laceration = if(diagnosis_concept = @cervical_laceration, @yes, @non);

-- Complete Abortion
set @complete_abortion = concept_from_mapping('CIEL', '120295');
update temp_mch_diagnoses tm set complete_abortion = if(diagnosis_concept = @complete_abortion, @yes, @non);

-- Diabetes
set @pregestational_diabetes = concept_from_mapping('PIH', '7961');
set @gestational_diabetes = concept_from_mapping('PIH', '6693');
set @type_1_diabetes = concept_from_mapping('PIH', '6691');
set @type_2_diabetes = concept_from_mapping('PIH', '6692');
set @type_2_diabetes_mellitus_peripheral_circulatory = concept_from_mapping('PIH', '8538');
set @insulin_dependent_type_2_diabetes = concept_from_mapping('PIH', '11943');
set @non_insulin_dependent_type_2_diabetes = concept_from_mapping('PIH', '11944');
set @type_2_diabetes_followup_without_hypoglycemic_agents = concept_from_mapping('PIH', '12227');
set @type_2_diabetes_on_oral_agents = concept_from_mapping('PIH', '12228');
set @type_2_diabetes_requiring_insulin = concept_from_mapping('PIH', '12251');
set @diabetes_ketoacidosis = concept_from_mapping('PIH', '8574');
set @diabetic_foot = concept_from_mapping('PIH', '11441');
set @diabetic_arthropathy = concept_from_mapping('PIH', '9562');
set @uncontrolled_diabetes_mellitus = concept_from_mapping('PIH', '12632');
set @diabetes = concept_from_mapping('PIH', '3720');
set @diabetes_insipidus = concept_from_mapping('PIH', '225');

update temp_mch_diagnoses tm set diabetes = if(diagnosis_concept in (
@pregestational_diabetes, 
@gestational_diabetes,
@type_1_diabetes,
@type_2_diabetes,
@type_2_diabetes_mellitus_peripheral_circulatory, 
@insulin_dependent_type_2_diabetes,
@non_insulin_dependent_type_2_diabetes,
@type_2_diabetes_followup_without_hypoglycemic_agents,
@type_2_diabetes_on_oral_agents,
@type_2_diabetes_requiring_insulin,
@diabetes_ketoacidosis,
@diabetic_foot,
@diabetic_arthropathy,
@uncontrolled_diabetes_mellitus,
@diabetes,
@diabetes_insipidus
), @yes, @non);

-- Dystocia
set @labor_dystocia = concept_from_mapping('PIH', '8031');
set @shoulder_girdle_dystocia = concept_from_mapping('PIH', '8017');

update temp_mch_diagnoses tm set dystocia = if(diagnosis_concept in (
@shoulder_girdle_dystocia, 
@labor_dystocia
), @yes, @non);

-- Eclampsia
set @eclampsia = concept_from_mapping('PIH', '7696');
update temp_mch_diagnoses tm set eclampsia = if(diagnosis_concept = @eclampsia, @yes, @non);

-- Hemorrhage
set @antepartum_hemorrhage = concept_from_mapping('PIH', '228');
set @retained_placenta_without_hemorrhage = concept_from_mapping('PIH', '7235');
set @hemorrhage = concept_from_mapping('PIH', '7102');

update temp_mch_diagnoses tm set hemorrhage = if(diagnosis_concept in
(
@antepartum_hemorrhage,
@retained_placenta_without_hemorrhage,
@hemorrhage
), @yes, @non);

-- Hypertension
set @essential_hypertension = concept_from_mapping('PIH', '6847');
set @hypertension = concept_from_mapping('PIH', '903');
set @uncontrolled_hypertension = concept_from_mapping('PIH', '12629');
set @severe_uncontrolled_hypertension = concept_from_mapping('PIH', '12634');
set @secondary_hypertension = concept_from_mapping('PIH', '7166');
set @portal_hypertension = concept_from_mapping('PIH', '9058');

update temp_mch_diagnoses tm set hypertension = if(diagnosis_concept in
(
@essential_hypertension,
@hypertension,
@uncontrolled_hypertension,
@severe_uncontrolled_hypertension,
@secondary_hypertension,
@portal_hypertension
), @yes, @non);

-- Incomplete abortion
set @incomplete_spontaneous_abortion = concept_from_mapping('PIH', '9333');
set @incomplete_legally_induced_abortion = concept_from_mapping('PIH', '9727');
set @incomplete_abortion = concept_from_mapping('PIH', '905');
set @failed_medical_abortion = concept_from_mapping('PIH', '9335');
set @other_and_unspecified_failed_attempted_abortion = concept_from_mapping('PIH', '8319');
update temp_mch_diagnoses tm set incomplete_abortion = if(diagnosis_concept in
(
@incomplete_spontaneous_abortion,
@incomplete_legally_induced_abortion,
@incomplete_abortion,
@failed_medical_abortion,
@other_and_unspecified_failed_attempted_abortion
), @yes, @non);

-- Induced abortion
update temp_mch_diagnoses tm set induced_abortion = if(diagnosis_concept = @incomplete_legally_induced_abortion, @yes, @non);

-- Intrapartum hemorrhage
set @intrapartum_hemorrhage = concept_from_mapping('PIH', '13562');
update temp_mch_diagnoses tm set intrapartum_hemorrhage = if(diagnosis_concept = @intrapartum_hemorrhage, @yes, @non);

-- postpartum hemorrhage
set @postpartum_hemorrhage = concept_from_mapping('PIH', '49');
update temp_mch_diagnoses tm set postpartum_hemorrhage = if(diagnosis_concept = @postpartum_hemorrhage, @yes, @non);

-- Laceration of perineum
set @perineal_laceration_during_delivery = concept_from_mapping('PIH', '7230');
set @perineal_laceration = concept_from_mapping('PIH', '12372');
update temp_mch_diagnoses tm set laceration_of_perineum = if(diagnosis_concept in
(
@perineal_laceration_during_delivery,
@perineal_laceration
), @yes, @non);

-- Malaria
set @malaria_in_mother = concept_from_mapping('PIH', '7568');
set @cerebral_malaria = concept_from_mapping('CIEL', '11487');
set @severe_malaria = concept_from_mapping('PIH', '7134');
set @confirmed_malaria = concept_from_mapping('PIH', '7646');
set @malaria = concept_from_mapping('PIH', '123');
update temp_mch_diagnoses tm set malaria = if(diagnosis_concept in
(
@malaria_in_mother,
@cerebral_malaria,
@severe_malaria,
@confirmed_malaria,
@malaria
), @yes, @non);

-- Postnatal complication
set @postnatal_complication = concept_from_mapping('PIH', '7252');
update temp_mch_diagnoses tm set postnatal_complication = if(diagnosis_concept = @postnatal_complication, @yes, @non);

-- Preeclampsia
set @moderate_preeclampsia = concept_from_mapping('PIH', '8354');
set @severe_preeclampsia = concept_from_mapping('PIH', '9344');
set @preeclampsia = concept_from_mapping('PIH', '47');
update temp_mch_diagnoses tm set preeclampsia = if(diagnosis_concept in
(
@moderate_preeclampsia,
@severe_preeclampsia,
@preeclampsia
), @yes, @non);

--  Puerperal infection
set @puerperal_sepsis = concept_from_mapping('PIH', '130');
set @puerperal_infection = concept_from_mapping('PIH', '7252');
update temp_mch_diagnoses tm set puerperal_infection = if(diagnosis_concept in
(
@puerperal_sepsis,
@puerperal_infection
), @yes, @non);

-- Spontaneous Abortion
set @incomplete_spontaneous_abortion = concept_from_mapping('PIH', '9333');
set @spontaneous_abortion = concept_from_mapping('PIH', '7238');
update temp_mch_diagnoses tm set spontaneous_abortion = if(diagnosis_concept in
(
@incomplete_spontaneous_abortion,
@spontaneous_abortion
), @yes, @non);

-- Threatened Abortion
set @threatened_abortion = concept_from_mapping('PIH', '7993');
update temp_mch_diagnoses tm set threatened_abortion = if(diagnosis_concept
= @threatened_abortion, @yes, @non);

-- STI
set @sexually_transmitted_infection = concept_from_mapping('PIH', '174');
set @chlamydia = concept_from_mapping('PIH', '14363');
set @bacterial_vaginosis = concept_from_mapping('PIH', '2155');
set @gonorrhea = concept_from_mapping('PIH', '893');
set @sexually_transmitted_chlamydial = concept_from_mapping('PIH', '7247');
set @trichomoniasis = concept_from_mapping('PIH', '7120');
set @herpesvirus_infection = concept_from_mapping('PIH', '11194');
set @Herpes_simplex = concept_from_mapping('PIH', '3728');
update temp_mch_diagnoses tm set sti = if(diagnosis_concept in (
@sexually_transmitted_infection,
@chlamydia,
@bacterial_vaginosis,
@gonorrhea,
@sexually_transmitted_chlamydial,
@trichomoniasis,
@herpesvirus_infection,
@Herpes_simplex
), @yes, @non);

create index temp_mch_diagnoses_vi on temp_mch_diagnoses(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_mch_diagnoses t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- final query
select
	   emr_id,
       encounter_id,
       encounter_location,
       site,
       obs_id,
       obs_datetime,
       visit_id,
       visit_location,
       encounter_type,
       entered_by,
       provider,
       diagnosis_concept,
       diagnosis_entered,
       diagnosis_coded_fr,
       icd10_code,
       dx_order,
       certainty,
       coded,
       retrospective,
       date_created,
       abortion,
       abortion_with_complication,
       abortion_with_sepsis,
       anemia,
       cervical_cancer,
       cervical_laceration,
       complete_abortion,
       diabetes,
       dystocia,
       eclampsia,
       hemorrhage,
       hypertension,
       incomplete_abortion,
       induced_abortion,
       intrapartum_hemorrhage,
       postpartum_hemorrhage,
       laceration_of_perineum,
       malaria,
       postnatal_complication,
       preeclampsia,
       puerperal_infection,
       spontaneous_abortion,
       sti,
       threatened_abortion
 from temp_mch_diagnoses order by patient_id, encounter_id;