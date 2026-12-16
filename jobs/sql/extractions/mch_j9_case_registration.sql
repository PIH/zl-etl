-- set @maxMonthsEnrolled = null;
SET @partition = '${partitionNum}';

set @minEnrollmentDate = if(@maxMonthsEnrolled is null, null, date_sub(now(), INTERVAL @maxMonthsEnrolled MONTH));

select program_workflow_id into @MCH_treatment from program_workflow pw where uuid = '41a277d0-8a14-11e8-9a94-a6cf71072f73';
select program_id into @matHealthProgram from program where uuid = '41a2715e-8a14-11e8-9a94-a6cf71072f73';
select concept_id into @mothersGroup from concept where uuid = 'c1b2db38-8f72-4290-b6ad-99826734e37e';
select concept_id into @edd from concept where uuid = '3cee56a6-26fe-102b-80cb-0017a47871b2';
select concept_id into @add from concept where uuid = '5599AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
select relationship_type_id into @aParentToB from relationship_type  where uuid = '8d91a210-c2cc-11de-8d13-0010c6dffd0f' ;
select person_attribute_type_id into @tele from person_attribute_type pat where pat.uuid =  '14d4f066-15f5-102d-96e4-000c29c2a5d7';
select encounter_type_id into @obgynEncId from encounter_type et where uuid = 'd83e98fd-dc7b-420f-aa3f-36f648b4483d' ;
select encounter_type_id into @delEncId from encounter_type et  where uuid = '00e5ebb2-90ec-11e8-9eb6-529269fb1459' ;
-- SET @locale = ifnull(@locale, GLOBAL_PROPERTY_VALUE('default_locale', 'en'));

drop TEMPORARY TABLE IF EXISTS temp_J9_patients;
create temporary table temp_J9_patients
(
    patient_id int(11),
    patient_program_id int(11),
    patient_uuid char(38),
    given_name varchar(50),
    family_name varchar(50),
    ZL_identifier varchar(50),
    Dossier_identifier varchar(50),
    J9_group text,
    J9_program varchar(50),
    telephone varchar(50),
    birthdate date,
    age int(3),
    estimated_delivery_date date,
    actual_delivery_date date,
    mama_dossier varchar(50),
    department varchar(255),
    commune varchar(255),
    section_communal varchar(255),
    locality varchar(255),
    street_landmark varchar(255),
    j9_enrollment_date date
);

-- open MCH enrollments, read once; then the latest per patient picked from that indexed copy
drop temporary table if exists temp_j9_enrollments;
create temporary table temp_j9_enrollments
select pp.patient_id, pp.patient_program_id, pp.date_enrolled
from patient_program pp
where pp.program_id = @matHealthProgram
and pp.voided = 0
and pp.date_completed is null
and (@minEnrollmentDate is null or pp.date_enrolled >= @minEnrollmentDate);

create index temp_j9_enrollments_pi on temp_j9_enrollments(patient_id, date_enrolled, patient_program_id);
create index temp_j9_enrollments_ppi on temp_j9_enrollments(patient_program_id);

insert into temp_J9_patients (patient_id)
select distinct patient_id from temp_j9_enrollments;

create index temp_J9_patients_pi on temp_J9_patients(patient_id);

update temp_J9_patients t
set t.patient_program_id =
         	(select pp2.patient_program_id from temp_j9_enrollments pp2
         	where pp2.patient_id = t.patient_id
         	order by pp2.date_enrolled desc, pp2.patient_program_id desc limit 1);

update temp_J9_patients t
inner join temp_j9_enrollments pp on pp.patient_program_id = t.patient_program_id
set t.j9_enrollment_date = date(pp.date_enrolled);

-- delete patients who are dead
delete t from temp_J9_patients t
inner join person p on p.person_id = t.patient_id
where p.dead = 1;

-- load all relevant encounters (for use later to narrow down observations)
drop temporary table if exists temp_j9_enc;
create temporary table temp_j9_enc
select e.encounter_id  from encounter e
inner join temp_J9_patients t on t.patient_id = e.patient_id 
where e.encounter_type in ( @obgynEncId, @delEncId)
and e.voided = 0;

-- uuid, age,  birthdate
update temp_J9_patients t
inner join person p on p.person_id = t.patient_id
	set t.patient_uuid = p.uuid,
		t.birthdate = p.birthdate;

update temp_J9_patients t
set t.age = TIMESTAMPDIFF(YEAR,t.birthdate, now());

-- program state, as currentProgramState() picks it: the enrollment's latest current (or closing) state in the
-- workflow; candidate states copied once, then picked per enrollment
drop temporary table if exists temp_j9_states;
create temporary table temp_j9_states
select ps.patient_program_id, ps.patient_state_id, ps.start_date, pws.concept_id
from patient_state ps
inner join program_workflow_state pws on ps.state = pws.program_workflow_state_id and pws.program_workflow_id = @MCH_treatment
inner join patient_program pp on pp.voided = 0 and pp.patient_program_id = ps.patient_program_id
inner join temp_J9_patients t on t.patient_program_id = ps.patient_program_id
where (ps.end_date is null or ps.end_date = pp.date_completed)
and ps.voided = 0;
create index temp_j9_states_ppi on temp_j9_states(patient_program_id, start_date, patient_state_id);

update temp_J9_patients t
set t.J9_program = concept_name(
    (select s.concept_id from temp_j9_states s where s.patient_program_id = t.patient_program_id
     order by s.start_date desc, s.patient_state_id desc limit 1), 'en');

-- telephone number, as phone_number() picks it (latest entered)
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_phone;
create temporary table temp_j9_phone
select b.person_id as pick_key, b.person_attribute_id as pick_id, b.date_created
from person_attribute b
inner join (select distinct patient_id as pick_key from temp_J9_patients) t on t.pick_key = b.person_id
where b.voided = 0 and b.person_attribute_type_id = @tele;
create index temp_j9_phone_k on temp_j9_phone(pick_key, date_created, pick_id);

drop temporary table if exists temp_j9_phone_pick;
create temporary table temp_j9_phone_pick (pick_key int primary key, pick_id int);
insert into temp_j9_phone_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_phone c where c.pick_key = t.pick_key
     order by c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_J9_patients where patient_id is not null) t;

update temp_J9_patients x
inner join temp_j9_phone_pick p on p.pick_key = x.patient_id
inner join person_attribute b on b.person_attribute_id = p.pick_id
set x.telephone = b.value;

-- patient address, as the person_address_*() functions pick it (non-voided, preferred, then latest entered)
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_address;
create temporary table temp_j9_address
select b.person_id as pick_key, b.person_address_id as pick_id, b.preferred, b.date_created
from person_address b
inner join (select distinct patient_id as pick_key from temp_J9_patients) t on t.pick_key = b.person_id
where b.voided = 0;
create index temp_j9_address_k on temp_j9_address(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_j9_address_pick;
create temporary table temp_j9_address_pick (pick_key int primary key, pick_id int);
insert into temp_j9_address_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_address c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_J9_patients where patient_id is not null) t;

update temp_J9_patients x
inner join temp_j9_address_pick p on p.pick_key = x.patient_id
inner join person_address b on b.person_address_id = p.pick_id
set x.department = b.state_province,
    x.commune = b.city_village,
    x.section_communal = b.address3,
    x.locality = b.address1,
    x.street_landmark = b.address2;

-- identifiers
-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_zlemr;
create temporary table temp_j9_zlemr
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_J9_patients) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_j9_zlemr_k on temp_j9_zlemr(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_j9_zlemr_pick;
create temporary table temp_j9_zlemr_pick (pick_key int primary key, pick_id int);
insert into temp_j9_zlemr_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_zlemr c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_J9_patients where patient_id is not null) t;

update temp_J9_patients x
inner join temp_j9_zlemr_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.ZL_identifier = b.identifier;

-- Dossier number as dosId() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_dosid;
create temporary table temp_j9_dosid
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_J9_patients) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'e66645eb-03a8-4991-b4ce-e87318e37566' or pit.uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566');
create index temp_j9_dosid_k on temp_j9_dosid(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_j9_dosid_pick;
create temporary table temp_j9_dosid_pick (pick_key int primary key, pick_id int);
insert into temp_j9_dosid_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_dosid c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created asc, c.pick_id asc limit 1)
from (select distinct patient_id as pick_key from temp_J9_patients where patient_id is not null) t;

update temp_J9_patients x
inner join temp_j9_dosid_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.Dossier_identifier = b.identifier;

-- patient name, as person_given_name() / person_family_name() pick it (non-voided, preferred, then latest entered)
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_name;
create temporary table temp_j9_name
select b.person_id as pick_key, b.person_name_id as pick_id, b.preferred, b.date_created
from person_name b
inner join (select distinct patient_id as pick_key from temp_J9_patients) t on t.pick_key = b.person_id
where b.voided = 0;
create index temp_j9_name_k on temp_j9_name(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_j9_name_pick;
create temporary table temp_j9_name_pick (pick_key int primary key, pick_id int);
insert into temp_j9_name_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_name c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_J9_patients where patient_id is not null) t;

update temp_J9_patients x
inner join temp_j9_name_pick p on p.pick_key = x.patient_id
inner join person_name b on b.person_name_id = p.pick_id
set x.given_name = b.given_name,
    x.family_name = b.family_name;
   
-- ------------- latest mothers group -------------------------
DROP TEMPORARY TABLE IF EXISTS temp_mg_obs;
create temporary table temp_mg_obs 
select o.obs_id, o.person_id, o.obs_datetime 
from obs o
inner join temp_j9_enc t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id = @mothersGroup; 

create index temp_mg_obs_ci on temp_mg_obs(person_id, obs_datetime);


-- ------------- latest expected delivery date -------------------------
DROP TEMPORARY TABLE IF EXISTS temp_edd_obs;
create temporary table temp_edd_obs 
select o.obs_id, o.person_id, o.obs_datetime 
from obs o
inner join temp_j9_enc t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id = @edd;

create index temp_edd_obs_ci on temp_edd_obs(person_id, obs_datetime);


-- ------------- latest actual delivery date -------------------------
DROP TEMPORARY TABLE IF EXISTS temp_add_obs;
create temporary table temp_add_obs 
select o.obs_id, o.person_id, o.obs_datetime 
from obs o
inner join temp_j9_enc t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id = @add;

create index temp_add_obs_ci on temp_add_obs(person_id, obs_datetime);


-- latest of each per patient, picked once per patient
drop temporary table if exists temp_j9_latest_obs;
create temporary table temp_j9_latest_obs
(
    patient_id int(11) primary key,
    mg_obs_id  int(11),
    edd_obs_id int(11),
    add_obs_id int(11)
);
insert into temp_j9_latest_obs (patient_id, mg_obs_id, edd_obs_id, add_obs_id)
select t.patient_id,
    (select o2.obs_id from temp_mg_obs o2 where o2.person_id = t.patient_id
     order by o2.obs_datetime desc, o2.obs_id desc limit 1),
    (select o2.obs_id from temp_edd_obs o2 where o2.person_id = t.patient_id
     order by o2.obs_datetime desc, o2.obs_id desc limit 1),
    (select o2.obs_id from temp_add_obs o2 where o2.person_id = t.patient_id
     order by o2.obs_datetime desc, o2.obs_id desc limit 1)
from temp_J9_patients t;

update temp_J9_patients t
inner join temp_j9_latest_obs l on l.patient_id = t.patient_id
inner join obs o on o.obs_id = l.mg_obs_id
set t.J9_group = o.value_text;

update temp_J9_patients t
inner join temp_j9_latest_obs l on l.patient_id = t.patient_id
inner join obs o on o.obs_id = l.edd_obs_id
set t.estimated_delivery_date = date(o.value_datetime);

update temp_J9_patients t
inner join temp_j9_latest_obs l on l.patient_id = t.patient_id
inner join obs o on o.obs_id = l.add_obs_id
set t.actual_delivery_date = date(o.value_datetime);

-- Baby's mother: return dossier id of mother (parent who is female) if the patient is < 1 year
-- (latest entered relationship, if there is more than one)
drop temporary table if exists temp_j9_mothers;
create temporary table temp_j9_mothers (patient_id int primary key, mother_id int, mama_dossier varchar(50));
insert into temp_j9_mothers (patient_id, mother_id)
select t.patient_id, rm.person_a
from temp_J9_patients t
    inner join (select r.person_b, max(r.relationship_id) as relationship_id from relationship r
        inner join person pa on pa.person_id = r.person_a and pa.voided = 0 and pa.gender = 'F'
        where r.voided = 0 and r.relationship = @aParentToB
        group by r.person_b) lm on lm.person_b = t.patient_id
        and  TIMESTAMPDIFF(YEAR,t.birthdate, now()) < 1
    inner join relationship rm on rm.relationship_id = lm.relationship_id;

-- mother's dossier id
-- Dossier number as dosId() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_j9_mother_dosid;
create temporary table temp_j9_mother_dosid
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct mother_id as pick_key from temp_j9_mothers) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'e66645eb-03a8-4991-b4ce-e87318e37566' or pit.uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566');
create index temp_j9_mother_dosid_k on temp_j9_mother_dosid(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_j9_mother_dosid_pick;
create temporary table temp_j9_mother_dosid_pick (pick_key int primary key, pick_id int);
insert into temp_j9_mother_dosid_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_j9_mother_dosid c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created asc, c.pick_id asc limit 1)
from (select distinct mother_id as pick_key from temp_j9_mothers where mother_id is not null) t;

update temp_j9_mothers x
inner join temp_j9_mother_dosid_pick p on p.pick_key = x.mother_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.mama_dossier = b.identifier;

update temp_J9_patients t
inner join temp_j9_mothers m on m.patient_id = t.patient_id
set t.mama_dossier = m.mama_dossier;

select
    if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',patient_id),patient_id) "patient_id",
    patient_uuid,
    given_name,
    family_name,
    ZL_identifier,
    Dossier_identifier,
    J9_group,
    J9_program,
    telephone,
    birthdate,
    age,
    estimated_delivery_date,
    actual_delivery_date,
    mama_dossier,
    department,
    commune,
    section_communal,
    locality,
    street_landmark,
    j9_enrollment_date
from temp_J9_patients;
