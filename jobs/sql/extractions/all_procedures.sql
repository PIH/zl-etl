set sql_safe_updates = 0;
set @yes = 1;
set @non = 0;

drop temporary table if exists temp_procedure;
 
create temporary table temp_procedure ( 
patient_id int,
encounter_id int,
obs_id int,
visit_id int,
location_id int,
visit_location varchar(255),
creator int,
concept_id int,
value_coded int,
value_text text,
encounter_datetime datetime,
encounter_location varchar(150),
site varchar(255),
encounter_type  varchar(150),
obs_datetime  datetime,
entered_by varchar(150),
provider varchar(150),
procedures text,
procedure_coded int,
date_created datetime,
retrospective bit,
oophorectomy bit,
biopsy bit,
hysterectomy bit, 
caesarean_section bit,
colposcopy bit,
cryotherapy bit,
instrumental_deliveries bit,
leep bit,
myomectomy bit,
cervical_biopsy bit,
endometrial_biopsy bit,
breast_biopsy bit,
uterine_biopsy bit,
uterine_currettage bit,
caesarean_hysterectomy bit,
total_abdominal_hysterectomy bit,
iud_fp bit,
ccv_contraception bit
);

set @procedure1 = concept_from_mapping('PIH', '10751');
set @procedure2 = concept_from_mapping('PIH', '10484');
set @non_coded_procedure = concept_from_mapping('PIH', '12923');


insert into temp_procedure
(
patient_id, 
encounter_id,
obs_id,
obs_datetime,
concept_id,
value_coded,
value_text,
date_created,
creator
)
select 
person_id, 
encounter_id,
obs_id,
obs_datetime,
concept_id,
value_coded,
value_text,
date_created,
creator
from obs where voided = 0 and concept_id in (@procedure1, @procedure2, @non_coded_procedure);

create index temp_procedure_ei on temp_procedure(encounter_id);

-- provider (as provider()): the encounter's first non-voided encounter_provider (lowest id) whose provider
-- has a non-voided name, named by that person's lowest non-voided person_name_id
drop temporary table if exists temp_procedure_provider;
create temporary table temp_procedure_provider (encounter_id int primary key, encounter_provider_id int, person_id int, provider_name varchar(255));
insert into temp_procedure_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and ep.encounter_id in (select encounter_id from temp_procedure)
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_procedure_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
set p.person_id = pv.person_id;
create index temp_procedure_provider_pi on temp_procedure_provider(person_id);

drop temporary table if exists temp_procedure_provider_name;
create temporary table temp_procedure_provider_name (person_id int primary key, person_name_id int)
select pn.person_id, min(pn.person_name_id) as person_name_id
from person_name pn
where pn.voided = 0
and pn.person_id in (select person_id from temp_procedure_provider)
group by pn.person_id;

update temp_procedure_provider p
inner join temp_procedure_provider_name n on n.person_id = p.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

-- encounter type: as encounter_type_name(), non-retired types only
update temp_procedure tp join encounter e on e.voided = 0 and e.encounter_id = tp.encounter_id
left outer join encounter_type et on et.encounter_type_id = e.encounter_type and et.retired = 0
left outer join temp_procedure_provider pr on pr.encounter_id = e.encounter_id
set tp.visit_id =  e.visit_id,
    tp.location_id = e.location_id,
    tp.encounter_type = et.name,
    tp.provider = pr.provider_name,
    tp.encounter_datetime = e.encounter_datetime;

create index temp_procedure_li on temp_procedure(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_procedure tp
inner join locations ls on ls.location_id = tp.location_id
set tp.encounter_location = ls.location_name,
    tp.site = ls.site;

-- non-coded: the row's own obs text
update temp_procedure tp set procedures = 
if(concept_id in (@procedure1, @procedure2), concept_name(tp.value_coded, 'en'), tp.value_text),
procedure_coded = if(concept_id in (@procedure1, @procedure2), 1, 0);

-- entered by, once per user
drop temporary table if exists temp_procedure_users;
create temporary table temp_procedure_users (creator int primary key, entered_by varchar(150));
insert into temp_procedure_users (creator)
select distinct creator from temp_procedure where creator is not null;
-- user names as person_name_of_user(): the user's non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_procedure_user_names;
create temporary table temp_procedure_user_names
(person_name_id int primary key, user_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_procedure_user_names_pick (user_id, preferred, date_created, person_name_id))
select pn.person_name_id, u.user_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id
where pn.voided = 0
  and u.user_id in (select creator from temp_procedure_users);

update temp_procedure_users t set t.entered_by = (select concat(n.given_name, ' ', n.family_name) from temp_procedure_user_names n where n.user_id = t.creator order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

create index temp_procedure_ci on temp_procedure(creator);
update temp_procedure tp
inner join temp_procedure_users u on u.creator = tp.creator
set tp.entered_by = u.entered_by;

#oophorectomy
set @bilateral_salpingo_oophorectomy = concept_from_mapping('PIH',	'10796');
set @oophorectomy = concept_from_mapping('PIH', '8721');
set @salpingo_oophorectomy = concept_from_mapping('PIH', '8796');

update temp_procedure tp set oophorectomy = if(value_coded in (@bilateral_salpingo_oophorectomy, @oophorectomy, @salpingo_oophorectomy), @yes, @non);

#Biopsy
set @biopsy_of_cervix = concept_from_mapping('PIH', '8644');
set @biopsy_of_endometrium = concept_from_mapping('PIH', '8777');
set @cone_biopsy_of_cervix = concept_from_mapping('PIH', '9767');
set @cnb_of_both_breasts = concept_from_mapping('PIH', '10792');
set @cnb_of_breast  = concept_from_mapping('PIH', '8807');
set @cnb_of_cervix  = concept_from_mapping('PIH', '10800');
set @cnb_of_left_breast  = concept_from_mapping('PIH', '10837');
set @cnb_of_right_breast  = concept_from_mapping('PIH', '10798');
set @excisional_biopsy_of_both_breasts  = concept_from_mapping('PIH', '10803');
set @excisional_biopsy_of_breast  = concept_from_mapping('PIH', '9817');
set @incisional_biopsy_of_both_breasts   = concept_from_mapping('PIH', '10833');
set @incisional_biopsy_of_breast  = concept_from_mapping('PIH', '8753');
set @incisional_biopsy_of_left_breast  = concept_from_mapping('PIH', '10809');
set @incisional_biopsy_of_right_breast  = concept_from_mapping('PIH', '10791');
set @incisional_biopsy_of_uterine_cervix  = concept_from_mapping('PIH', '10790');
set @incisional_biopsy_of_uterus = concept_from_mapping('PIH', '10817');

update temp_procedure tp set biopsy = if(value_coded in 
(
@biopsy_of_cervix, 
@biopsy_of_endometrium, 
@cone_biopsy_of_cervix, 
@cnb_of_both_breasts,
@cnb_of_breast,
@cnb_of_cervix,
@cnb_of_left_breast,
@cnb_of_right_breast,
@excisional_biopsy_of_both_breasts,
@excisional_biopsy_of_breast,
@incisional_biopsy_of_both_breasts,
@incisional_biopsy_of_breast,
@incisional_biopsy_of_left_breast,
@incisional_biopsy_of_right_breast,
@incisional_biopsy_of_uterine_cervix,
@incisional_biopsy_of_uterus
), 
@yes, @non);

update temp_procedure tp set cervical_biopsy = if(value_coded in 
(
@biopsy_of_cervix, 
@cone_biopsy_of_cervix,
@cnb_of_cervix
), 
@yes, @non);

update temp_procedure tp set breast_biopsy = if(value_coded in
(
@cnb_of_both_breasts,
@cnb_of_breast,
@cnb_of_left_breast,
@cnb_of_right_breast,
@excisional_biopsy_of_both_breasts,
@excisional_biopsy_of_breast,
@incisional_biopsy_of_both_breasts,
@incisional_biopsy_of_breast,
@incisional_biopsy_of_left_breast,
@incisional_biopsy_of_right_breast
), 
@yes, @non);

update temp_procedure tp set uterine_biopsy = if(value_coded in 
(
@incisional_biopsy_of_uterine_cervix,
@incisional_biopsy_of_uterus
), 
@yes, @non);

update temp_procedure tp set endometrial_biopsy = if(value_coded = @biopsy_of_endometrium, 
@yes, @non);


#Hysterectomy 
set @total_abdominal_hysterectomy = concept_from_mapping('PIH',	'8784');
update temp_procedure tp set hysterectomy = if(value_coded = @total_abdominal_hysterectomy, @yes, @non);

set @caesarean_hysterectomy = concept_from_mapping('PIH', '8764');
update temp_procedure tp set caesarean_hysterectomy = if(value_coded = @caesarean_hysterectomy, @yes, @non);
 
set @total_abdominal_hysterectomy = concept_from_mapping('PIH', '8784');
update temp_procedure tp set total_abdominal_hysterectomy = if(value_coded = @total_abdominal_hysterectomy, @yes, @non);

# Uterine curettage
# Dilatation and curettage for incomplete spontaneous abortion
set @dilation_currettage_incomplete = concept_from_mapping('PIH', '8760');
#Dilation and curettage for removal of missed abortion
set @dilation_currettage_missed = concept_from_mapping('PIH', '8775');
update temp_procedure tp set uterine_currettage = if(value_coded in 
(@dilation_currettage_incomplete, 
@dilation_currettage_missed), 
@yes, @non);

# IUD - FP
set @insertion_of_iud = concept_from_mapping('PIH', '8870');
update temp_procedure tp set iud_fp = if(value_coded = @insertion_of_iud, @yes, @non);

# CCV - contraception
set @tubal_ligation = concept_from_mapping('PIH', '1719');
update temp_procedure tp set ccv_contraception = if(value_coded = @tubal_ligation, @yes, @non);

# Caesarean Section
set @caesarean_section = concept_from_mapping('PIH', 'CESAREAN SECTION');	
set @caesarean_section_with_tubal_ligation = concept_from_mapping('PIH', '8892');
update temp_procedure tp set caesarean_section = if(value_coded in (
@caesarean_section,
@caesarean_section_with_tubal_ligation), @yes, @non);

# Colposcopy
set @colposcopy = concept_from_mapping('PIH', '8952');
set @colposcopy_of_cervix_with_acetic_acid = concept_from_mapping('PIH', '9759');

update temp_procedure tp set colposcopy = if(value_coded in
(
@colposcopy,
@colposcopy_of_cervix_with_acetic_acid
), @yes, @non);

#Cryotherapy
set @cryotherapy_of_lesion_of_cervix = concept_from_mapping('PIH', '9764');
update temp_procedure tp set cryotherapy = if(value_coded = @cryotherapy_of_lesion_of_cervix, @yes, @non);

# Instrumental Deliveries
set @vacuum_delivery = concept_from_mapping('PIH', '10752');
set @forceps_delivery = concept_from_mapping('PIH', '10755');
update temp_procedure tp set instrumental_deliveries = if(value_coded in 
(
@vacuum_delivery,
@forceps_delivery
), @yes, @non);

#LEEP
set @leep = concept_from_mapping('PIH',	'9761');
update temp_procedure tp set leep = if(value_coded = @leep, @yes, @non);

# Myomectomy
set @uterine_myomectomy = concept_from_mapping('PIH', '8695');
update temp_procedure tp set myomectomy = if(value_coded = @uterine_myomectomy, @yes, @non);

update temp_procedure tp set retrospective =
IF(TIMESTAMPDIFF(MINUTE, encounter_datetime, date_created) > 30, @yes, @non);

create index temp_procedure_vi on temp_procedure(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_procedure t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- emr id, once per patient
drop temporary table if exists temp_procedure_patients;
create temporary table temp_procedure_patients (patient_id int primary key, emr_id varchar(50));
insert into temp_procedure_patients (patient_id)
select distinct patient_id from temp_procedure where patient_id is not null;
-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_procedure_emr_ids;
create temporary table temp_procedure_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_procedure_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_procedure_patients);

update temp_procedure_patients t set t.emr_id = (select i.identifier from temp_procedure_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

select
pp.emr_id emr_id,
encounter_id,
obs_id,
visit_id,
visit_location,
creator,
encounter_datetime,
obs_datetime,
encounter_location,
site,
encounter_type,
entered_by,
provider,
procedures,
procedure_coded,
date_created,
retrospective,
oophorectomy,
biopsy,
cervical_biopsy,
endometrial_biopsy,
breast_biopsy,
uterine_biopsy,
uterine_currettage,
hysterectomy,
caesarean_hysterectomy,
total_abdominal_hysterectomy, 
caesarean_section,
colposcopy,
cryotherapy,
instrumental_deliveries,
leep,
myomectomy,
iud_fp,
ccv_contraception
from temp_procedure tp
left outer join temp_procedure_patients pp on pp.patient_id = tp.patient_id 
