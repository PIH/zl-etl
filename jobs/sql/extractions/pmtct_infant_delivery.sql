set sql_safe_updates = 0;
set session group_concat_max_len = 100000;

select program_id into @eidProgram from program where uuid = '7e06bf82-9f1a-4218-b68f-823082ef519b';
select encounter_type_id into @labResultsEnc from encounter_type where uuid = '4d77916a-0620-11e5-a6c0-1697f925ec7b';
select name into @hivDispEncName from encounter_type where uuid = 'cc1720c9-3e4c-4fa8-a7ec-40eeaad1958c';

drop temporary table if exists temp_eid;

create temporary table temp_eid
(
patient_id int,
infant_age_in_months int,
age_cat_infant varchar(50),
eid_date_enrolled	datetime,
eid_date_completed	datetime,
mom_hiv_emr_id int,
mom_age_at_delivery int,
delivery_date date,
delivery_with_partograph_obs int,
delivery_with_partograph boolean,
delivery_location_cat  varchar(255),
maternity_clinic_type_obs int, 
maternity_clinic_type  varchar(255),
breastfeeding_status  varchar(255),
hiv_rapid_test_obs int(11),
hiv_rapid_test_date date,
hiv_test_result varchar(255),
pcr_test_obs int(11),
pcr_test_date date,
pcr_result varchar(255),
art_start_date date,
PMTCT_enrollment_date date,
is_active_on_art boolean,
next_dispensing_date date,
is_LTFU boolean,
is_exposed boolean,
is_lab_specimen_rejected boolean,
health_facility_obs int,
health_facility varchar(255)
);

insert into temp_eid (patient_id,eid_date_enrolled,eid_date_completed)
select patient_id,date_enrolled,date_completed 
from patient_program pp 
where program_id = @eidProgram
and voided = 0
;

-- values per patient, from grouped passes and one obs copy (P6)
drop temporary table if exists temp_eid_patient;
create temporary table temp_eid_patient
(
patient_id int primary key,
zlemr varchar(50),
infant_age_in_months int,
hiv_rapid_test_obs int,
pcr_test_obs int,
delivery_with_partograph_obs int,
maternity_clinic_type_obs int,
health_facility_obs int,
breastfeeding_status_obs int,
art_start_date date,
is_active_on_art boolean,
latest_disp_encounter_id int,
next_dispensing_date date
);
insert into temp_eid_patient (patient_id)
select distinct patient_id from temp_eid;

-- current age
update temp_eid_patient t
inner join person p on p.person_id = t.patient_id
set t.infant_age_in_months = TIMESTAMPDIFF(MONTH, p.birthdate, now());

-- zl emr id, picked as zlemr() does
drop temporary table if exists temp_eid_ids;
create temporary table temp_eid_ids (patient_id int, identifier varchar(50), preferred tinyint, date_created datetime, patient_identifier_id int,
  index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
inner join temp_eid_patient p on p.patient_id = i.patient_id
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
and i.voided = 0;

update temp_eid_patient p
set zlemr = (select i.identifier from temp_eid_ids i where i.patient_id = p.patient_id
             order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- the patients' obs for the questions below, copied once; latest per question as latestObs() picks it
set @c_pih_13135 = concept_from_mapping('PIH','13135');
set @c_pih_1030 = concept_from_mapping('PIH','1030');
set @c_pih_13964 = concept_from_mapping('PIH','13964');
set @c_ciel_164851 = concept_from_mapping('CIEL','164851');
set @c_ciel_163529 = concept_from_mapping('CIEL','163529');
set @c_ciel_1151 = concept_from_mapping('CIEL','1151');
drop temporary table if exists temp_eid_obs;
create temporary table temp_eid_obs (obs_id int primary key, person_id int, concept_id int, obs_datetime datetime,
  index (person_id, concept_id, obs_datetime, obs_id))
select o.obs_id, o.person_id, o.concept_id, o.obs_datetime
from obs o
inner join temp_eid_patient p on p.patient_id = o.person_id
where o.voided = 0
and o.concept_id in (@c_pih_13135, @c_pih_1030, @c_pih_13964, @c_ciel_164851, @c_ciel_163529, @c_ciel_1151);

update temp_eid_patient t
set hiv_rapid_test_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_pih_13135
             order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_eid_patient t
set pcr_test_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_pih_1030
             order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_eid_patient t
set delivery_with_partograph_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_pih_13964
             order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_eid_patient t
set maternity_clinic_type_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_164851
             order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_eid_patient t
set health_facility_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_163529
             order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_eid_patient t
set breastfeeding_status_obs = (select o.obs_id from temp_eid_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_1151
             order by o.obs_datetime desc, o.obs_id desc limit 1);

-- art start date
set @c_pih_11197 = concept_from_mapping('PIH','11197');
update temp_eid_patient t
inner join (select o.patient_id, min(ifnull(o.scheduled_date, o.date_activated)) as art_start_date
            from orders o
            where o.patient_id in (select e.patient_id from temp_eid e)
            and o.order_reason = @c_pih_11197
            and o.voided = 0
            group by o.patient_id) a on a.patient_id = t.patient_id
set t.art_start_date = a.art_start_date;

-- active on art
update temp_eid_patient t
set is_active_on_art = 1
where exists (select 1 from orders o
              where o.patient_id = t.patient_id and o.order_reason = @c_pih_11197
              and o.voided = 0
              and ifnull(o.scheduled_date, o.date_activated) <= NOW()
              and (ifnull(o.date_stopped, o.auto_expire_date) is null
                   or (ifnull(o.date_stopped, o.auto_expire_date) > now())));

-- next dispensing date, from the latest HIV dispensing encounter as latestEnc() picks it
drop temporary table if exists temp_eid_disp;
create temporary table temp_eid_disp (encounter_id int primary key, patient_id int, encounter_datetime datetime,
  index (patient_id, encounter_datetime, encounter_id))
select e.encounter_id, e.patient_id, e.encounter_datetime
from encounter e
inner join encounter_type et on et.encounter_type_id = e.encounter_type
inner join temp_eid_patient p on p.patient_id = e.patient_id
where e.voided = 0
and find_in_set(et.name, @hivDispEncName);

update temp_eid_patient t
set latest_disp_encounter_id = (select d.encounter_id from temp_eid_disp d where d.patient_id = t.patient_id
                                order by d.encounter_datetime desc, d.encounter_id desc limit 1);

set @c_pih_5096 = concept_from_mapping('PIH','5096');
drop temporary table if exists temp_eid_disp_obs;
create temporary table temp_eid_disp_obs (obs_id int primary key, encounter_id int, value_datetime datetime, date_created datetime,
  index (encounter_id, date_created, obs_id))
select o.obs_id, o.encounter_id, o.value_datetime, o.date_created
from obs o
inner join temp_eid_patient p on p.latest_disp_encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id = @c_pih_5096;

update temp_eid_patient t
set next_dispensing_date = date((select o.value_datetime from temp_eid_disp_obs o where o.encounter_id = t.latest_disp_encounter_id
                                 order by o.date_created desc, o.obs_id desc limit 1));

-- copy to the enrollment rows
update temp_eid t
inner join temp_eid_patient p on p.patient_id = t.patient_id
set t.infant_age_in_months = p.infant_age_in_months,
    t.hiv_rapid_test_obs = p.hiv_rapid_test_obs,
    t.pcr_test_obs = p.pcr_test_obs,
    t.delivery_with_partograph_obs = p.delivery_with_partograph_obs,
    t.maternity_clinic_type_obs = p.maternity_clinic_type_obs,
    t.health_facility_obs = p.health_facility_obs,
    t.art_start_date = p.art_start_date,
    t.is_active_on_art = p.is_active_on_art,
    t.next_dispensing_date = p.next_dispensing_date;

update temp_eid t 
set age_cat_infant = 
case 
	when infant_age_in_months<2 then '<2 mo'
	when infant_age_in_months>=2 and infant_age_in_months<=12 then '2-12 mo'
	else '> 2 mo'	
end;	

-- hiv rapid testing info
update temp_eid t
inner join obs o on o.obs_id = t.hiv_rapid_test_obs
set t.hiv_rapid_test_date = o.obs_datetime;

set @c_pih_1040 = concept_from_mapping('PIH','1040');
drop temporary table if exists temp_eid_rapid_results;
create temporary table temp_eid_rapid_results (obs_group_id int primary key, result text)
select o.obs_group_id, group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ') as result
from obs o
inner join temp_eid_patient p on p.hiv_rapid_test_obs = o.obs_group_id
where o.voided = 0
and o.concept_id = @c_pih_1040
group by o.obs_group_id;

update temp_eid t
inner join temp_eid_rapid_results r on r.obs_group_id = t.hiv_rapid_test_obs
set t.hiv_test_result = r.result;

-- pcr testing info
update temp_eid t
inner join obs o on o.obs_id = t.pcr_test_obs
set t.pcr_test_date = o.obs_datetime,
    t.pcr_result = concept_name(o.value_coded,@locale);

-- is ltfu
update temp_eid t 
set is_LTFU = if(date_add(next_dispensing_date, interval 28 day) > CURRENT_DATE(),'0','1' ); 

-- delivery with partograph
set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');
update temp_eid t
inner join obs o on o.obs_id = t.delivery_with_partograph_obs
set t.delivery_with_partograph = case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end;

-- maternity clinic type
update temp_eid t
inner join obs o on o.obs_id = t.maternity_clinic_type_obs and o.voided = 0
set t.maternity_clinic_type = concept_name(o.value_coded, 'en');

update temp_eid t
inner join obs o on o.obs_id = t.health_facility_obs and o.voided = 0
left outer join location l on l.location_id = o.value_text
set t.health_facility = l.name;

update temp_eid t
inner join temp_eid_patient p on p.patient_id = t.patient_id
inner join obs o on o.obs_id = p.breastfeeding_status_obs
set t.breastfeeding_status = concept_name(o.value_coded, @locale);

select  
p.zlemr as "zlemr(patient_id)",
t.infant_age_in_months,
t.age_cat_infant,
t.eid_date_enrolled,
t.eid_date_completed,
t.mom_hiv_emr_id,
t.mom_age_at_delivery,
t.delivery_date,
t.delivery_with_partograph,
t.delivery_location_cat,
t.maternity_clinic_type,
t.breastfeeding_status,
t.hiv_rapid_test_date,
t.hiv_test_result,
t.pcr_test_date,
t.pcr_result,
t.art_start_date,
t.is_active_on_art,
t.next_dispensing_date,
t.is_LTFU,
1 "is_exposed",
t.is_lab_specimen_rejected,
t.health_facility
from temp_eid t
left outer join temp_eid_patient p on p.patient_id = t.patient_id;
