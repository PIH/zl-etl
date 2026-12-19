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
    feeding_status              VARCHAR(255)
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

-- identifiers 
UPDATE temp_patient t
set zl_emr_id = zlemr(t.patient_id);             
              
UPDATE temp_patient t
set hivemr_v1_id = patient_identifier(t.patient_id, '139766e8-15f5-102d-96e4-000c29c2a5d7');

UPDATE temp_patient t
set hiv_dossier_id = patient_identifier(t.patient_id, '3B954DB1-0D41-498E-A3F9-1E20CCC47323');

-- demographics
UPDATE temp_patient
SET given_name = person_given_name(patient_id);

UPDATE temp_patient
SET family_name = person_family_name(patient_id);

UPDATE temp_patient
SET gender = GENDER(patient_id);

UPDATE temp_patient
SET birthdate = BIRTHDATE(patient_id);

update temp_patient t
SET telephone_number = phone_number(patient_id);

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
update temp_patient t set age_in_months = current_age_in_months(t.patient_id);

-- program detauls
UPDATE temp_patient t SET initial_enrollment_date = initialEnrollmentDate(t.patient_id, @eid_program_id);
UPDATE temp_patient t SET initial_enrollment_location = initialProgramLocation(t.patient_id, @eid_program_id);
UPDATE temp_patient t set latest_program_id = mostRecentPatientProgramId(t.patient_id, @eid_program_id);

UPDATE temp_patient t SET program_location_id = PROGRAMLOCATIONID(t.latest_program_id);
UPDATE temp_patient t SET latest_enrollment_location = currentProgramLocation(t.patient_id, @eid_program_id);
UPDATE temp_patient t SET current_treatment_status = currentProgramState(t.latest_program_id, @eid_treatment_status_id, @locale);

UPDATE temp_patient t SET completion_date = programCompletionDate(latest_program_id);
UPDATE temp_patient t SET outcome = programOutcome(latest_program_id, @locale);

--  update mother's id
update temp_patient t  
inner join relationship r on r.relationship_id =
	(select relationship_id from relationship r2
	inner join person p on p.person_id = r2.person_a and gender = 'F'
	where r2.person_b = t.patient_id
	and r2.relationship in (@parent_id, @mother_id)
	and end_date is null 
	and r2.voided = 0
	order by r2.date_created desc, r2.relationship_id desc limit 1)
set t.mother_patient_id	= r.person_a ;
   
update temp_patient t
set  mother_emr_id = zlemr(mother_patient_id);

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

update temp_patient t
inner join obs o on o.obs_id =
	(select ht.obs_id from temp_hiv_tests ht
	where ht.person_id = t.patient_id
	order by obs_datetime desc, obs_id desc limit 1)
set t.latest_hiv_test_date = o.obs_datetime,
    t.latest_hiv_test_type = concept_short_name(concept_id , @locale),
    t.latest_hiv_test_result = concept_name(value_coded  , @locale);

update temp_patient t
inner join obs o on o.obs_id =
	(select ht.obs_id from temp_hiv_tests ht
	where ht.person_id = t.patient_id
	order by obs_datetime desc, obs_id desc limit 1 offset 1)
set t.second_latest_hiv_test_date = o.obs_datetime,
    t.second_latest_hiv_test_type = concept_short_name(concept_id , @locale),
    t.second_latest_hiv_test_result = concept_name(value_coded  , @locale);

-- parent/patient notified of result (EID followup form)
update temp_patient t
set results_received_by_patient = value_coded_name(latest_obs(t.patient_id, 'CIEL', '163525'), @locale);

-- mother's HIV serology (HIV intake form)
update temp_patient t
set mother_hiv_status = value_coded_name(latest_obs(t.patient_id, 'CIEL', '1396'), @locale);

-- type of feeding (HIV intake / EID forms)
update temp_patient t
set feeding_status = value_coded_name(latest_obs(t.patient_id, 'CIEL', '1151'), @locale);
   
-- art start date
update temp_patient 
set art_start_date = date(OrderReasonStartDate(patient_id, 'CIEL','138405'));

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
