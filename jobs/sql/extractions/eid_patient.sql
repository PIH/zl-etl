SET sql_safe_updates = 0;
set @locale = 'en';

SELECT patient_identifier_type_id INTO @zl_emr_id FROM patient_identifier_type WHERE uuid = 'a541af1e-105c-40bf-b345-ba1fd6a59b85';
SELECT patient_identifier_type_id INTO @dossier FROM patient_identifier_type WHERE uuid = '3B954DB1-0D41-498E-A3F9-1E20CCC47323';
SELECT program_workflow_id into @eid_treatment_status_id from program_workflow pw where uuid = '7e35b35e-5f40-4652-b2f2-b4afcb8e683a' ;

SET @eid_program_id = (SELECT program_id FROM program WHERE retired = 0 AND uuid = '7e06bf82-9f1a-4218-b68f-823082ef519b');
SET @telephone_number = (SELECT person_attribute_type_id FROM person_attribute_type p WHERE p.name = 'Telephone Number');
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

select rt.relationship_type_id into @parent_id from relationship_type rt where uuid = '8d91a210-c2cc-11de-8d13-0010c6dffd0f';
select rt.relationship_type_id into @mother_id from relationship_type rt where uuid = '9a4b3b84-8a9f-11e8-9a94-a6cf71072f73';

DROP TEMPORARY TABLE IF EXISTS temp_patient;
CREATE TEMPORARY TABLE temp_patient
(
    patient_id                  INT(11),
    zl_emr_id                   VARCHAR(255),
    hivemr_v1_id                VARCHAR(255),
    hiv_dossier_id              VARCHAR(255),
    given_name                  VARCHAR(50),
    family_name                 VARCHAR(50),
    gender                      VARCHAR(50),
    birthdate                   DATE,
    telephone_number            VARCHAR(100),
    health_center               VARCHAR(255),
    site                        VARCHAR(255),
    current_age                 FLOAT,
    age_in_months               INT,
    initial_enrollment_date     DATE,
    initial_enrollment_location VARCHAR(100),
    latest_program_id           INT(11),
    program_location_id         INT,
    latest_enrollment_location  VARCHAR(100),
    current_treatment_status    VARCHAR(255),
    completion_date             DATE,
    outcome                     VARCHAR(255),
    latest_hiv_test_date        DATE,
    latest_hiv_test_type        VARCHAR(255),
    latest_hiv_test_result      VARCHAR(255),
    second_latest_hiv_test_date   DATE,
    second_latest_hiv_test_type   VARCHAR(255),
    second_latest_hiv_test_result VARCHAR(255),
    results_received_by_patient VARCHAR(255),
    art_start_date              DATE,
    mother_patient_id           INT(11),
    mother_emr_id               VARCHAR(50),
    mother_hiv_status           VARCHAR(255),
    feeding_status              VARCHAR(255),
    current_program_id          INT(11),
    initial_program_id          INT(11),
    current_patient_state_id    INT(11),
    latest_hiv_test_obs_id      INT(11),
    second_latest_hiv_test_obs_id INT(11),
    results_received_obs_id     INT(11),
    mother_hiv_status_obs_id    INT(11),
    feeding_status_obs_id       INT(11)
 );

INSERT INTO temp_patient (patient_id)
SELECT distinct patient_id FROM patient_program 
WHERE voided=0
and program_id = @eid_program_id;

CREATE INDEX temp_patient_patient_id ON temp_patient (patient_id);


## Delete test patients
DELETE FROM temp_patient WHERE
patient_id IN (
               SELECT
                      a.person_id
                      FROM person_attribute a
                      INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
                      AND a.value = 'true' AND t.name = 'Test Patient'
               );

--  update mother's id: the latest entered open parent or mother relationship to a woman
drop temporary table if exists temp_eid_mother;
create temporary table temp_eid_mother (relationship_id int primary key, person_b int, person_a int, date_created datetime,
  index (person_b, date_created, relationship_id))
select r2.relationship_id, r2.person_b, r2.person_a, r2.date_created
from relationship r2
inner join person p on p.person_id = r2.person_a and gender = 'F'
where r2.person_b in (select patient_id from temp_patient)
and r2.voided = 0
and r2.relationship in (@parent_id, @mother_id)
and end_date is null;

update temp_patient t
set t.mother_patient_id = (select m.person_a from temp_eid_mother m where m.person_b = t.patient_id
                           order by m.date_created desc, m.relationship_id desc limit 1);

-- identifiers, picked as patient_identifier() does, for the patients and their mothers
drop temporary table if exists temp_eid_ids;
create temporary table temp_eid_ids (patient_id int, type_name varchar(50), type_uuid char(38), identifier varchar(50), preferred tinyint,
  date_created datetime, patient_identifier_id int, index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, pit.name as type_name, pit.uuid as type_uuid, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where i.voided = 0
and (pit.name in ('ZL EMR ID', '139766e8-15f5-102d-96e4-000c29c2a5d7', '3B954DB1-0D41-498E-A3F9-1E20CCC47323')
     or pit.uuid in ('ZL EMR ID', '139766e8-15f5-102d-96e4-000c29c2a5d7', '3B954DB1-0D41-498E-A3F9-1E20CCC47323'))
and i.patient_id in (select patient_id from temp_patient);

insert into temp_eid_ids
select i.patient_id, pit.name as type_name, pit.uuid as type_uuid, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where i.voided = 0
and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
and i.patient_id in (select mother_patient_id from temp_patient);

UPDATE temp_patient t
set zl_emr_id = (select i.identifier from temp_eid_ids i where i.patient_id = t.patient_id
                 and (i.type_name = 'ZL EMR ID' or i.type_uuid = 'ZL EMR ID')
                 order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

UPDATE temp_patient t
set hivemr_v1_id = (select i.identifier from temp_eid_ids i where i.patient_id = t.patient_id
                    and (i.type_name = '139766e8-15f5-102d-96e4-000c29c2a5d7' or i.type_uuid = '139766e8-15f5-102d-96e4-000c29c2a5d7')
                    order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

UPDATE temp_patient t
set hiv_dossier_id = (select i.identifier from temp_eid_ids i where i.patient_id = t.patient_id
                      and (i.type_name = '3B954DB1-0D41-498E-A3F9-1E20CCC47323' or i.type_uuid = '3B954DB1-0D41-498E-A3F9-1E20CCC47323')
                      order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

update temp_patient t
set mother_emr_id = (select i.identifier from temp_eid_ids i where i.patient_id = t.mother_patient_id
                     and (i.type_name = 'ZL EMR ID' or i.type_uuid = 'ZL EMR ID')
                     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- demographics
drop temporary table if exists temp_eid_names;
create temporary table temp_eid_names (person_name_id int primary key, person_id int, given_name varchar(50), family_name varchar(50),
  preferred tinyint, date_created datetime, index (person_id, preferred, date_created, person_name_id))
select n.person_name_id, n.person_id, n.given_name, n.family_name, n.preferred, n.date_created
from person_name n
inner join temp_patient t on t.patient_id = n.person_id
where n.voided = 0;

UPDATE temp_patient t
SET given_name = (select n.given_name from temp_eid_names n where n.person_id = t.patient_id
                  order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);
UPDATE temp_patient t
SET family_name = (select n.family_name from temp_eid_names n where n.person_id = t.patient_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

UPDATE temp_patient t
left outer join person p on p.person_id = t.patient_id and p.voided = 0
SET t.gender = p.gender;

UPDATE temp_patient t
inner join person p on p.person_id = t.patient_id
SET t.birthdate = p.birthdate,
    t.age_in_months = TIMESTAMPDIFF(MONTH, p.birthdate, now());

select person_attribute_type_id into @phone_attr from person_attribute_type where uuid = '14d4f066-15f5-102d-96e4-000c29c2a5d7';
drop temporary table if exists temp_eid_phone;
create temporary table temp_eid_phone (person_attribute_id int primary key, person_id int, value varchar(255), date_created datetime,
  index (person_id, date_created, person_attribute_id))
select a.person_attribute_id, a.person_id, a.value, a.date_created
from person_attribute a
inner join temp_patient t on t.patient_id = a.person_id
where a.person_attribute_type_id = @phone_attr
and a.voided = 0;

update temp_patient t
SET telephone_number = (select a.value from temp_eid_phone a where a.person_id = t.patient_id
                        order by a.date_created desc, a.person_attribute_id desc limit 1);

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- The attribute values are copied first so that the location join only ever compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_eid_health_center;
create temporary table temp_eid_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id from person_attribute
    where voided = 0
    and person_attribute_type_id = @healthCenterAttr
    group by person_id) lpa -- the latest attribute (P10)
inner join person_attribute pa on pa.person_attribute_id = lpa.person_attribute_id;

update temp_patient t
inner join temp_eid_health_center h on h.person_id = t.patient_id
inner join location l on l.location_id = h.value
set t.health_center = l.name,
    t.site = l.name;

update temp_patient t set current_age =  ROUND(DATEDIFF(NOW(),t.birthdate) / 365.25 , 1);

-- program details: the patients' EID enrollments, copied once
drop temporary table if exists temp_eid_programs;
create temporary table temp_eid_programs (patient_program_id int primary key, patient_id int, date_enrolled datetime, date_completed_sort datetime,
  index (patient_id, date_enrolled, date_completed_sort, patient_program_id))
select pp.patient_program_id, pp.patient_id, pp.date_enrolled, IFNULL(pp.date_completed,'9999-12-31') as date_completed_sort
from patient_program pp
inner join temp_patient t on t.patient_id = pp.patient_id
where pp.program_id = @eid_program_id
and pp.voided = 0;

UPDATE temp_patient t
SET initial_program_id = (select p.patient_program_id from temp_eid_programs p where p.patient_id = t.patient_id
                          order by p.date_enrolled asc, p.date_completed_sort asc, p.patient_program_id asc limit 1);
UPDATE temp_patient t
SET current_program_id = (select p.patient_program_id from temp_eid_programs p where p.patient_id = t.patient_id
                          order by p.date_enrolled desc, p.date_completed_sort desc, p.patient_program_id desc limit 1);
UPDATE temp_patient t
SET latest_program_id = (select p.patient_program_id from temp_eid_programs p where p.patient_id = t.patient_id
                         order by p.date_enrolled desc, p.patient_program_id desc limit 1);

UPDATE temp_patient t
inner join patient_program pp on pp.patient_program_id = t.initial_program_id
left outer join location l on l.location_id = pp.location_id
SET t.initial_enrollment_date = date(pp.date_enrolled),
    t.initial_enrollment_location = l.name;

UPDATE temp_patient t
inner join patient_program pp on pp.patient_program_id = t.current_program_id
left outer join location l on l.location_id = pp.location_id
SET t.latest_enrollment_location = l.name;

UPDATE temp_patient t
inner join patient_program pp on pp.patient_program_id = t.latest_program_id
SET t.program_location_id = pp.location_id;

UPDATE temp_patient t
inner join patient_program pp on pp.patient_program_id = t.latest_program_id and pp.voided = 0
SET t.completion_date = date(pp.date_completed),
    t.outcome = concept_name(pp.outcome_concept_id, @locale);

-- current treatment status, picked as currentProgramState() does
drop temporary table if exists temp_eid_states;
create temporary table temp_eid_states (patient_state_id int primary key, patient_program_id int, start_date date,
  index (patient_program_id, start_date, patient_state_id))
select ps.patient_state_id, ps.patient_program_id, ps.start_date
from patient_state ps
inner join program_workflow_state pws on ps.state = pws.program_workflow_state_id and program_workflow_id = @eid_treatment_status_id
inner join patient_program pp on pp.voided = 0 and pp.patient_program_id = ps.patient_program_id
inner join temp_patient t on t.latest_program_id = ps.patient_program_id
where (ps.end_date is null or ps.end_date = pp.date_completed)
and ps.voided = 0;

UPDATE temp_patient t
SET current_patient_state_id = (select s.patient_state_id from temp_eid_states s where s.patient_program_id = t.latest_program_id
                                order by s.start_date desc, s.patient_state_id desc limit 1);

UPDATE temp_patient t
inner join patient_state ps on ps.patient_state_id = t.current_patient_state_id
inner join program_workflow_state pws on pws.program_workflow_state_id = ps.state
SET t.current_treatment_status = concept_name(pws.concept_id, @locale);

-- hiv test information
set @hiv_rapid = concept_from_mapping('PIH','1040');
set @hiv_pcr =  concept_from_mapping('PIH','1030');
set @hiv_eia_qual =  concept_from_mapping('PIH','1042');

drop temporary table if exists temp_hiv_tests;
create temporary table temp_hiv_tests as
select person_id, obs_id, obs_group_id, obs_datetime from obs o 
where concept_id in (@hiv_rapid, @hiv_pcr, @hiv_eia_qual) 
and voided = 0
and o.person_id in (select distinct patient_id from temp_patient) ;
create index temp_hiv_tests_pi on temp_hiv_tests (person_id, obs_datetime, obs_id);

update temp_patient t
set t.latest_hiv_test_obs_id =
	(select ht.obs_id from temp_hiv_tests ht
	where ht.person_id = t.patient_id
	order by obs_datetime desc, obs_id desc limit 1);
update temp_patient t
set t.second_latest_hiv_test_obs_id =
	(select ht.obs_id from temp_hiv_tests ht
	where ht.person_id = t.patient_id
	order by obs_datetime desc, obs_id desc limit 1 offset 1);

update temp_patient t
inner join obs o on o.obs_id = t.latest_hiv_test_obs_id
set t.latest_hiv_test_date = o.obs_datetime,
    t.latest_hiv_test_type = concept_short_name(concept_id , @locale),
    t.latest_hiv_test_result = concept_name(value_coded  , @locale);

update temp_patient t
inner join obs o on o.obs_id = t.second_latest_hiv_test_obs_id
set t.second_latest_hiv_test_date = o.obs_datetime,
    t.second_latest_hiv_test_type = concept_short_name(concept_id , @locale),
    t.second_latest_hiv_test_result = concept_name(value_coded  , @locale);

-- latest obs for the questions below, copied once and picked as latest_obs() does
set @c_ciel_163525 = concept_from_mapping('CIEL','163525');
set @c_ciel_1396 = concept_from_mapping('CIEL','1396');
set @c_ciel_1151 = concept_from_mapping('CIEL','1151');
drop temporary table if exists temp_eid_latest_obs;
create temporary table temp_eid_latest_obs (obs_id int primary key, person_id int, concept_id int, obs_datetime datetime,
  index (person_id, concept_id, obs_datetime, obs_id))
select o.obs_id, o.person_id, o.concept_id, o.obs_datetime
from obs o
inner join temp_patient t on t.patient_id = o.person_id
where o.voided = 0
and o.concept_id in (@c_ciel_163525, @c_ciel_1396, @c_ciel_1151);

update temp_patient t
set results_received_obs_id = (select o.obs_id from temp_eid_latest_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_163525
                               order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_patient t
set mother_hiv_status_obs_id = (select o.obs_id from temp_eid_latest_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_1396
                                order by o.obs_datetime desc, o.obs_id desc limit 1);
update temp_patient t
set feeding_status_obs_id = (select o.obs_id from temp_eid_latest_obs o where o.person_id = t.patient_id and o.concept_id = @c_ciel_1151
                             order by o.obs_datetime desc, o.obs_id desc limit 1);

-- parent/patient notified of result (EID followup form)
update temp_patient t
inner join obs o on o.obs_id = t.results_received_obs_id
set results_received_by_patient = concept_name(o.value_coded, @locale);

-- mother's HIV serology (HIV intake form)
update temp_patient t
inner join obs o on o.obs_id = t.mother_hiv_status_obs_id
set mother_hiv_status = concept_name(o.value_coded, @locale);

-- type of feeding (HIV intake / EID forms)
update temp_patient t
inner join obs o on o.obs_id = t.feeding_status_obs_id
set feeding_status = concept_name(o.value_coded, @locale);
   
-- art start date
drop temporary table if exists temp_eid_pids;
create temporary table temp_eid_pids (patient_id int primary key)
select distinct patient_id from temp_patient;

set @c_ciel_138405 = concept_from_mapping('CIEL','138405');
update temp_patient t
inner join (select o.patient_id, min(ifnull(o.scheduled_date, o.date_activated)) as art_start_date
            from orders o
            where o.patient_id in (select patient_id from temp_eid_pids)
            and o.order_reason = @c_ciel_138405
            and o.voided = 0
            group by o.patient_id) a on a.patient_id = t.patient_id
set t.art_start_date = date(a.art_start_date);

select 
zl_emr_id,
hivemr_v1_id,
hiv_dossier_id,
given_name,
family_name,
gender,
birthdate,
telephone_number,
health_center,
site,
current_age,
age_in_months,
initial_enrollment_date,
initial_enrollment_location,
latest_enrollment_location,
current_treatment_status,
completion_date,
outcome,
latest_hiv_test_date,
latest_hiv_test_type,
latest_hiv_test_result,
second_latest_hiv_test_date,
second_latest_hiv_test_type,
second_latest_hiv_test_result,
results_received_by_patient,
art_start_date,
mother_emr_id,
mother_hiv_status,
feeding_status
from temp_patient;
