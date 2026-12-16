-- set @locale = 'en';  -- uncomment for testing

select program_id into @hivProgram from program where uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc';

select program_workflow_state_id into @patientPregnantState 
from program_workflow_state where uuid = '5da5fa62-ef9f-4f15-9b58-d23136c2907b';

drop temporary table if exists temp_contacts;

create temporary table temp_contacts
(
patient_id int,
zlemrid varchar(255),
concept_obs_group_id int,
age int,
latest_patient_program_id int, 
latest_pmtct_patient_state_id int,
hiv_enrollment_date datetime,
pmtct_initiation_date datetime,
art_start_date datetime,
reference_date datetime,
contact_index int,
contact_type varchar(255),
contact_gender varchar(50),
contact_age int,
date_entered DATETIME,
user_entered VARCHAR(50)
);

create index temp_contacts_pp_id on temp_contacts (latest_patient_program_id);

-- loads temp table with all contacts entered
-- note that the contact_index numbers the contacts within patients 
set @c_pih_13182 = concept_from_mapping('PIH','13182');
insert into temp_contacts (patient_id,concept_obs_group_id,reference_date)
select person_id, obs_id, obs_datetime 
from obs o 
where o.voided = 0
and concept_id = @c_pih_13182
order by person_id, o.obs_datetime asc, obs_id asc
;
create index temp_contacts_pi on temp_contacts (patient_id);
create index temp_contacts_ogi on temp_contacts (concept_obs_group_id);

drop temporary table if exists temp_contacts_order;
create temporary table temp_contacts_order (index (patient_id, reference_date, concept_obs_group_id))
select patient_id, reference_date, concept_obs_group_id from temp_contacts;

update temp_contacts t set t.contact_index =
    (select count(*) from temp_contacts_order c
     where c.patient_id = t.patient_id
       and (c.reference_date < t.reference_date
            or (c.reference_date = t.reference_date and c.concept_obs_group_id < t.concept_obs_group_id))) + 1;

-- values of the patient, once per patient, from grouped passes (P6)
drop temporary table if exists temp_contacts_patient;
create temporary table temp_contacts_patient
(
patient_id int primary key,
zlemrid varchar(255),
age int,
latest_patient_program_id int,
hiv_enrollment_date datetime,
latest_pmtct_patient_state_id int,
pmtct_initiation_date datetime,
art_start_date datetime
);
insert into temp_contacts_patient (patient_id)
select distinct patient_id from temp_contacts;

-- the patient's latest HIV enrollment (latest date_enrolled, then patient_program_id)
drop temporary table if exists temp_contacts_program;
create temporary table temp_contacts_program (patient_id int, patient_program_id int, date_enrolled datetime,
  index (patient_id, date_enrolled, patient_program_id))
select pp.patient_id, pp.patient_program_id, pp.date_enrolled
from patient_program pp
inner join temp_contacts_patient p on p.patient_id = pp.patient_id
where pp.program_id = @hivProgram
and pp.voided = 0;

update temp_contacts_patient p
set latest_patient_program_id = (select c.patient_program_id from temp_contacts_program c where c.patient_id = p.patient_id
                                 order by c.date_enrolled desc, c.patient_program_id desc limit 1);

update temp_contacts_patient p
inner join patient_program pp on pp.patient_program_id = p.latest_patient_program_id
set p.hiv_enrollment_date = pp.date_enrolled;

-- the latest pregnant state of that enrollment (latest start_date, then patient_state_id)
drop temporary table if exists temp_contacts_state;
create temporary table temp_contacts_state (patient_program_id int, patient_state_id int, start_date date,
  index (patient_program_id, start_date, patient_state_id))
select ps.patient_program_id, ps.patient_state_id, ps.start_date
from patient_state ps
inner join temp_contacts_patient p on p.latest_patient_program_id = ps.patient_program_id
where ps.state = @patientPregnantState
and ps.voided = 0;

update temp_contacts_patient p
set latest_pmtct_patient_state_id = (select c.patient_state_id from temp_contacts_state c where c.patient_program_id = p.latest_patient_program_id
                                     order by c.start_date desc, c.patient_state_id desc limit 1);

update temp_contacts_patient p
inner join patient_state ps on ps.patient_state_id = p.latest_pmtct_patient_state_id
set p.pmtct_initiation_date = ps.start_date;

-- zl emr id, picked as zlemr() does
drop temporary table if exists temp_contacts_ids;
create temporary table temp_contacts_ids (patient_id int, identifier varchar(50), preferred tinyint, date_created datetime, patient_identifier_id int,
  index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
inner join temp_contacts_patient p on p.patient_id = i.patient_id
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
and i.voided = 0;

update temp_contacts_patient p
set zlemrid = (select i.identifier from temp_contacts_ids i where i.patient_id = p.patient_id
               order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- current age
update temp_contacts_patient p
inner join person pe on pe.person_id = p.patient_id
set p.age = TIMESTAMPDIFF(YEAR, pe.birthdate, now());

-- art start date as the start date of orders with order reason of hiv
set @c_pih_11197 = concept_from_mapping('PIH','11197');
update temp_contacts_patient p
inner join (select o.patient_id, min(ifnull(o.scheduled_date, o.date_activated)) as art_start_date
            from orders o
            where o.patient_id in (select c.patient_id from temp_contacts c)
            and o.order_reason = @c_pih_11197
            and o.voided = 0
            group by o.patient_id) a on a.patient_id = p.patient_id
set p.art_start_date = a.art_start_date;

update temp_contacts t
inner join temp_contacts_patient p on p.patient_id = t.patient_id
set t.latest_patient_program_id = p.latest_patient_program_id,
    t.hiv_enrollment_date = p.hiv_enrollment_date,
    t.latest_pmtct_patient_state_id = p.latest_pmtct_patient_state_id,
    t.pmtct_initiation_date = p.pmtct_initiation_date,
    t.zlemrid = p.zlemrid,
    t.age = p.age,
    t.art_start_date = p.art_start_date;

-- the contacts' obs, copied once (P6)
set @c_pih_13265 = concept_from_mapping('PIH','13265');
set @c_pih_2845 = concept_from_mapping('PIH','2845');
set @c_pih_3467 = concept_from_mapping('PIH','3467');
drop temporary table if exists temp_contacts_obs;
create temporary table temp_contacts_obs (obs_id int primary key, obs_group_id int, concept_id int, obs_datetime datetime,
  value_coded int, value_numeric double, index (obs_group_id, concept_id, obs_datetime, obs_id))
select o.obs_id, o.obs_group_id, o.concept_id, o.obs_datetime, o.value_coded, o.value_numeric
from obs o
inner join temp_contacts t on t.concept_obs_group_id = o.obs_group_id
where o.voided = 0
and o.concept_id in (@c_pih_13265, @c_pih_2845, @c_pih_3467);

-- contact type
update temp_contacts t 
set contact_type = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
                    from temp_contacts_obs o where o.obs_group_id = t.concept_obs_group_id and o.concept_id = @c_pih_13265);

-- contact gender
update temp_contacts t 
set contact_gender = (select group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
                      from temp_contacts_obs o where o.obs_group_id = t.concept_obs_group_id and o.concept_id = @c_pih_2845);

-- contact age
update temp_contacts t 
set contact_age = (select o.value_numeric from temp_contacts_obs o where o.obs_group_id = t.concept_obs_group_id and o.concept_id = @c_pih_3467
                   order by o.obs_datetime desc, o.obs_id desc limit 1);

-- date_entered and user_entered
update temp_contacts t inner join obs o on t.concept_obs_group_id = o.obs_id
left outer join users u on u.user_id = o.creator
set t.date_entered = o.date_created, t.user_entered = ifnull(u.username, u.system_id);

select 
zlemrid,
age,
hiv_enrollment_date,
pmtct_initiation_date,
art_start_date,
reference_date,
contact_index,
contact_type,
contact_gender,
contact_age,
date_entered,
user_entered
from temp_contacts
;
