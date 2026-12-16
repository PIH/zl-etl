
SELECT encounter_type_id into @EDTriageEnc from encounter_type where uuid = '74cef0a6-2801-11e6-b67b-9e71128cae77';

SET @partition = '${partitionNum}';

set @locale = global_property_value('default_locale', @locale);

drop temporary table if exists temp_ED_Triage;
create temporary table temp_ED_Triage
(
patient_id               int,
encounter_id             int,
creator                  int,
date_entered 			    date,
user_entered 			    varchar(100),
visit_id                 int,
location_id              int,
visit_location           varchar(255),
zlemr_id                 varchar(50),
dossier_id               varchar(50),  
loc_registered           varchar(255),   
unknown_patient          varchar(255),        
ED_Visit_Start_Datetime  datetime,     
Triage_datetime          datetime,       
encounter_location       text,
site                 varchar(255),
provider                 varchar(255),
Triage_queue_status      varchar(255), 
Triage_Color             varchar(255), 
Triage_Score             int,          
Chief_Complaint          text,         
Weight_KG                double, 
Mobility                 text,         
Respiratory_Rate         double,       
Blood_Oxygen_Saturation  double,       
Pulse                    double,       
Systolic_Blood_Pressure  double,       
Diastolic_Blood_Pressure double,       
Temperature_C            double, 
Response                 text,         
Trauma_Present           text,         
Neurological             text,         
Burn                     text,         
Glucose                  text,         
Trauma_type              text,         
Digestive                text,         
Pregnancy                text,         
Respiratory              text,         
Pain                     text,         
Other_Symptom            text,         
Clinical_Impression      text,         
Pregnancy_Test           text,         
Glucose_Value            double,       
Paracetamol_dose         double,       
Treatment_Administered   text,         
Wait_Minutes             double,       
index_asc                int,
index_desc               int        
);

insert into temp_ED_Triage (patient_id, encounter_id, visit_id, location_id, Triage_datetime, date_entered, creator)
select e.patient_id, e.encounter_id, e.visit_id, e.location_id, e.encounter_datetime, e.date_created, e.creator
from encounter e
where e.encounter_type = @EDTriageEnc and e.voided = 0
;
-- Why: about 35 UPDATEs below join obs to this table by encounter_id. Without this index, MySQL 8.4 reads the
-- obs first and scans this whole table for each one (lacolline: one UPDATE 0.5 s on 5.6, 30 s on 8.4).
create index temp_ED_Triage_ei on temp_ED_Triage(encounter_id);

-- user entered, as encounter_creator_name()
-- user names as person_name_of_user(): the user's non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_ed_user_names;
create temporary table temp_ed_user_names
(person_name_id int primary key, user_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_ed_user_names_pick (user_id, preferred, date_created, person_name_id))
select pn.person_name_id, u.user_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id
where pn.voided = 0
  and u.user_id in (select creator from temp_ED_Triage);
drop temporary table if exists temp_ed_users;
create temporary table temp_ed_users (creator int primary key, user_entered varchar(100))
select distinct creator from temp_ED_Triage;
update temp_ed_users t set t.user_entered = left((select concat(n.given_name, ' ', n.family_name) from temp_ed_user_names n where n.user_id = t.creator order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1), 100);
update temp_ED_Triage t
inner join temp_ed_users u on u.creator = t.creator
set t.user_entered = u.user_entered;

-- patient level info
DROP TEMPORARY TABLE IF EXISTS temp_ed_patient;
CREATE TEMPORARY TABLE temp_ed_patient
(
patient_id      int(11),      
zlemr_id        varchar(50),  
dossier_id      varchar(50),  
loc_registered  varchar(255),  
unknown_patient varchar(255)
);
   
insert into temp_ed_patient(patient_id)
select distinct patient_id from temp_ED_Triage;

create index temp_ed_patient_pi on temp_ed_patient(patient_id);

-- Dossier number
-- dossier numbers as dosId(): non-voided, preferred then earliest created then lowest id
drop temporary table if exists temp_ed_dos_ids;
create temporary table temp_ed_dos_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_ed_dos_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where pit.uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566'
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_ed_patient);
UPDATE temp_ed_patient t SET t.dossier_id = (select i.identifier from temp_ed_dos_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created asc, i.patient_identifier_id asc limit 1);

-- zlemr_id
-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_ed_emr_ids;
create temporary table temp_ed_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_ed_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_ed_patient);
UPDATE temp_ed_patient t SET t.zlemr_id = (select i.identifier from temp_ed_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- unknown patient
-- unknown patients as unknown_patient(): a non-voided 'Unknown patient' attribute
drop temporary table if exists temp_ed_unknown;
create temporary table temp_ed_unknown (person_id int primary key)
select distinct a.person_id
from person_attribute a
inner join person_attribute_type pat on pat.person_attribute_type_id = a.person_attribute_type_id
where pat.name = 'Unknown patient'
  and a.voided = 0
  and a.person_id in (select patient_id from temp_ed_patient);
UPDATE temp_ed_patient t
inner join temp_ed_unknown u on u.person_id = t.patient_id
SET t.unknown_patient = u.person_id;

-- location registered, as loc_registered(): location of the first (lowest id) non-voided registration encounter
SELECT encounter_type_id into @registration_enc_type from encounter_type where uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6';
drop temporary table if exists temp_ed_registration;
create temporary table temp_ed_registration (patient_id int primary key, encounter_id int)
select e.patient_id, min(e.encounter_id) as encounter_id
from encounter e
where e.encounter_type = @registration_enc_type
  and e.voided = 0
  and e.patient_id in (select patient_id from temp_ed_patient)
group by e.patient_id;

UPDATE temp_ed_patient t
inner join temp_ed_registration r on r.patient_id = t.patient_id
inner join encounter e on e.encounter_id = r.encounter_id
inner join location l on l.location_id = e.location_id
SET t.loc_registered = l.name;


update temp_ED_Triage t
inner join temp_ed_patient p on p.patient_id = t.patient_id
set t.dossier_id = p.dossier_id,
	t.zlemr_id = p.zlemr_id,
	t.unknown_patient = p.unknown_patient,
	t.loc_registered = p.loc_registered;


-- Provider
-- provider (as provider()): the encounter's first non-voided encounter_provider (lowest id) whose provider
-- has a non-voided name, named by that person's lowest non-voided person_name_id
drop temporary table if exists temp_ed_provider;
create temporary table temp_ed_provider (encounter_id int primary key, encounter_provider_id int, person_id int, provider_name varchar(255));
insert into temp_ed_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and ep.encounter_id in (select encounter_id from temp_ED_Triage)
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_ed_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
set p.person_id = pv.person_id;
create index temp_ed_provider_pi on temp_ed_provider(person_id);

drop temporary table if exists temp_ed_provider_name;
create temporary table temp_ed_provider_name (person_id int primary key, person_name_id int)
select pn.person_id, min(pn.person_name_id) as person_name_id
from person_name pn
where pn.voided = 0
and pn.person_id in (select person_id from temp_ed_provider)
group by pn.person_id;

update temp_ed_provider p
inner join temp_ed_provider_name n on n.person_id = p.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

update temp_ED_Triage t
inner join temp_ed_provider p on p.encounter_id = t.encounter_id
set t.provider = p.provider_name;

-- encounter location
create index temp_ED_Triage_li on temp_ED_Triage(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_ED_Triage t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- ED Visit Start Datetime
UPDATE temp_ED_Triage t
inner join visit v on t.visit_id = v.visit_id
set t.ED_Visit_Start_Datetime = v.date_started;

-- latest entered obs (highest obs_id) per triage encounter and question, so each update below matches one obs
drop temporary table if exists temp_ed_triage_latest_obs;
create temporary table temp_ed_triage_latest_obs (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
select o.encounter_id, o.concept_id, max(o.obs_id) as obs_id
from temp_ED_Triage t
inner join obs o on o.encounter_id = t.encounter_id and o.voided =0
group by o.encounter_id, o.concept_id;

set @queue_status = concept_from_mapping('PIH','Triage queue status');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@queue_status
inner join obs o on o.obs_id = l.obs_id
set t.Triage_queue_status = concept_name(o.value_coded,@locale);

set @triage_color = concept_from_mapping('PIH','Triage color classification');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@triage_color
inner join obs o on o.obs_id = l.obs_id
set t.Triage_Color = concept_name(o.value_coded,@locale);

set @triage_score = concept_from_mapping('PIH','Triage score');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@triage_score
inner join obs o on o.obs_id = l.obs_id
set t.Triage_Score = o.value_numeric;

set @chief_complaint = concept_from_mapping('CIEL','160531');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@chief_complaint
inner join obs o on o.obs_id = l.obs_id
set t.Chief_Complaint = o.value_text;

set @weight = concept_from_mapping('PIH','WEIGHT (KG)');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@weight
inner join obs o on o.obs_id = l.obs_id
set t.Weight_KG = o.value_numeric;

set @mobility = concept_from_mapping('PIH','Mobility');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@mobility
inner join obs o on o.obs_id = l.obs_id
set t.Mobility = concept_name(o.value_coded,@locale);

set @rr = concept_from_mapping('PIH','RESPIRATORY RATE');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id = @rr
inner join obs o on o.obs_id = l.obs_id
set t.Respiratory_Rate = o.value_numeric;

set @o2 = concept_from_mapping('PIH','BLOOD OXYGEN SATURATION');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@o2
inner join obs o on o.obs_id = l.obs_id
set t.Blood_Oxygen_Saturation = o.value_numeric;

set @pulse = concept_from_mapping('PIH','PULSE');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@pulse
inner join obs o on o.obs_id = l.obs_id
set t.Pulse = o.value_numeric;

set @sbp = concept_from_mapping('PIH','SYSTOLIC BLOOD PRESSURE');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id = @sbp
inner join obs o on o.obs_id = l.obs_id
set t.Systolic_Blood_Pressure = o.value_numeric;

set @dbp = concept_from_mapping('PIH','DIASTOLIC BLOOD PRESSURE');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@dbp
inner join obs o on o.obs_id = l.obs_id
set t.Diastolic_Blood_Pressure = o.value_numeric;

set @temp = concept_from_mapping('PIH','TEMPERATURE (C)');
set @c_pih_temperature_c = concept_from_mapping('PIH','TEMPERATURE (C)');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@c_pih_temperature_c
inner join obs o on o.obs_id = l.obs_id
set t.Temperature_C = o.value_numeric;

set @triage_diagnosis =concept_from_mapping('PIH','Triage diagnosis');
set @response = concept_from_mapping('PIH','Response triage symptom');

-- latest entered triage diagnosis (highest obs_id) per encounter and symptom set, so each update below matches one obs
drop temporary table if exists temp_ed_triage_dx_latest;
create temporary table temp_ed_triage_dx_latest (encounter_id int, concept_set int, obs_id int, index (encounter_id, concept_set))
select o.encounter_id, cs.concept_set, max(o.obs_id) as obs_id
from temp_ED_Triage t
inner join obs o on o.encounter_id = t.encounter_id and o.voided =0
  and o.concept_id = @triage_diagnosis
inner join concept_set cs on cs.concept_id = o.value_coded
group by o.encounter_id, cs.concept_set;

update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @response
inner join obs o on o.obs_id = l.obs_id
set t.Response = concept_name(o.value_coded,@locale);


set @trauma = concept_from_mapping('PIH','Traumatic Injury');
set @c_pih_triage_diagnosis = concept_from_mapping('PIH','Triage diagnosis');
update temp_ED_Triage t
inner join obs o on o.encounter_id = t.encounter_id and o.voided =0
  and o.concept_id =@c_pih_triage_diagnosis
  and o.value_coded = @trauma
set t.Trauma_Present = concept_name(o.value_coded,@locale);

set @neuro = concept_from_mapping('PIH','Neurological triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @neuro
inner join obs o on o.obs_id = l.obs_id
set t.Neurological = concept_name(o.value_coded,@locale);

set @burn = concept_from_mapping('PIH','Burn triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @burn
inner join obs o on o.obs_id = l.obs_id
set t.Burn = concept_name(o.value_coded,@locale);

set @glucose = concept_from_mapping('PIH','Glucose triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @glucose
inner join obs o on o.obs_id = l.obs_id
set t.Glucose = concept_name(o.value_coded,@locale);

set @tt =  concept_from_mapping('PIH','Trauma triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @tt
inner join obs o on o.obs_id = l.obs_id
set t.Trauma_type = concept_name(o.value_coded,@locale);

set @digestive = concept_from_mapping('PIH','Digestive triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @digestive
inner join obs o on o.obs_id = l.obs_id
set t.Digestive = concept_name(o.value_coded,@locale);

set @pregancy = concept_from_mapping('PIH','10721');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @pregancy
inner join obs o on o.obs_id = l.obs_id
set t.Pregnancy = concept_name(o.value_coded,@locale);

set @respiratory =  concept_from_mapping('PIH','Respiratory triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @respiratory
inner join obs o on o.obs_id = l.obs_id
set t.Respiratory = concept_name(o.value_coded,@locale);

set @pain = concept_from_mapping('PIH','Pain triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @pain
inner join obs o on o.obs_id = l.obs_id
set t.Pain = concept_name(o.value_coded,@locale);

set @other = concept_from_mapping('PIH','Other triage symptom');
update temp_ED_Triage t
inner join temp_ed_triage_dx_latest l on l.encounter_id = t.encounter_id
  and l.concept_set = @other
inner join obs o on o.obs_id = l.obs_id
set t.Other_Symptom = concept_name(o.value_coded,@locale);

set @ci = concept_from_mapping('PIH','CLINICAL IMPRESSION COMMENTS');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@ci
inner join obs o on o.obs_id = l.obs_id
set t.Clinical_Impression = o.value_text;

set @pregancy_test = concept_from_mapping('PIH','B-HCG');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@pregancy_test
inner join obs o on o.obs_id = l.obs_id
set t.Pregnancy_Test = concept_name(o.value_coded,@locale);

set @gv = concept_from_mapping('PIH','SERUM GLUCOSE');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id = @gv
inner join obs o on o.obs_id = l.obs_id
set t.Glucose_Value = o.value_numeric;

set @pd = concept_from_mapping('PIH','Paracetamol dose (mg)');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id =@pd
inner join obs o on o.obs_id = l.obs_id
set t.Paracetamol_dose = o.value_numeric;

set @wait = concept_from_mapping('PIH','3077');
update temp_ED_Triage t
inner join temp_ed_triage_latest_obs l on l.encounter_id = t.encounter_id
and l.concept_id = @wait
inner join obs o on o.obs_id = l.obs_id
set t.Wait_Minutes = round(o.value_numeric/60,0);

-- since treatment administered will be a list of obs potentially, 
-- this is done with a grouped subquery 
set @emergency_treatment = concept_from_mapping('PIH','Emergency treatment');
update temp_ED_Triage t
inner join 
  (select o.encounter_id, group_concat(concept_name(o.value_coded,@locale) order by o.obs_id separator ',') "treatments"
   from obs o
   where o.voided =0
   and o.concept_id =@emergency_treatment
   group by o.encounter_id) et on et.encounter_id = t.encounter_id 
set t.Treatment_Administered = et.treatments
;

create index temp_ED_Triage_vi on temp_ED_Triage(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_ED_Triage t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- final output of data
Select
CONCAT(@partition, '-', encounter_id) as encounter_id,
date_entered,
user_entered,
CONCAT(@partition, '-', visit_id) as visit_id,
visit_location,
zlemr_id,
dossier_id,  
loc_registered,   
unknown_patient,        
ed_visit_start_datetime,     
triage_datetime,       
encounter_location,
site,
provider,
triage_queue_status, 
triage_color, 
triage_score,          
chief_complaint,         
weight_kg, 
mobility,         
respiratory_rate,       
blood_oxygen_saturation,       
pulse,       
systolic_blood_pressure,       
diastolic_blood_pressure,       
temperature_c, 
response,         
trauma_present,         
neurological,         
burn,         
glucose,         
trauma_type,         
digestive,         
pregnancy,         
respiratory,         
pain,         
other_symptom,         
clinical_impression,         
pregnancy_test,         
glucose_value,       
paracetamol_dose,       
treatment_administered,         
wait_minutes,       
index_asc,
index_desc
from temp_ED_Triage
;
