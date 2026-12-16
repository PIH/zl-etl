set @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_hiv_lab_tests;
CREATE TEMPORARY TABLE temp_hiv_lab_tests
(
obs_id          		INT,
obs_group_id    		INT,
person_id       		INT,
emr_id          		VARCHAR(25),
encounter_id    		INT,
test_date       		DATETIME,
test_date_specified     DATETIME,
result_date     		DATETIME,
result_date_received	DATETIME,
test_type   			VARCHAR(255),
test_result				VARCHAR(255),
date_created    		DATETIME
);

-- load test results for rapid tests, pcr tests
set @rapid_test = CONCEPT_FROM_MAPPING('CIEL', '163722');
set @pcr_test = CONCEPT_FROM_MAPPING('CIEL', '1030');
INSERT INTO temp_hiv_lab_tests(obs_id, obs_group_id, person_id, emr_id, encounter_id, test_date, test_type, test_result, date_created)
SELECT obs_id, obs_group_id, person_id, null, encounter_id, obs_datetime, CONCEPT_NAME(concept_id, 'en'), CONCEPT_NAME(value_coded, 'en'), date_created
FROM obs WHERE voided  = 0 AND concept_id in (@rapid_test, @pcr_test);

create index temp_hiv_lab_tests_ei on temp_hiv_lab_tests(encounter_id);
create index temp_hiv_lab_tests_og on temp_hiv_lab_tests(obs_group_id);

-- the date obs of these tests' encounters, read once
set @c_pih_hiv_test_date = CONCEPT_FROM_MAPPING('PIH', 'HIV TEST DATE');
set @c_pih_10783 = CONCEPT_FROM_MAPPING('PIH', '10783');
set @c_pih_11387 = CONCEPT_FROM_MAPPING('PIH', '11387');
DROP TEMPORARY TABLE IF EXISTS temp_hiv_test_date_obs;
CREATE TEMPORARY TABLE temp_hiv_test_date_obs
select o.obs_id, o.encounter_id, o.concept_id, o.value_datetime, o.date_created
from obs o
inner join (select distinct encounter_id from temp_hiv_lab_tests) e on e.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id in (@c_pih_hiv_test_date, @c_pih_10783, @c_pih_11387);
create index temp_hiv_test_date_obs_ei on temp_hiv_test_date_obs(encounter_id, concept_id, date_created, obs_id);

-- the latest entered obs of each date (OBS_VALUE_DATETIME's order)
-- depending on how the tests are modeled sometimes the test date is the obs_date of the test, sometimes it is explicitly captured with an obs as below
UPDATE temp_hiv_lab_tests t SET test_date_specified =
    (select o.value_datetime from temp_hiv_test_date_obs o
     where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_hiv_test_date
     order by o.date_created desc, o.obs_id desc limit 1);

-- depending on how the tests are modeled, sometimes we capture the test result date, and sometimes we capture the date the test results were received,  
-- which we can use as a proxy for the result date if that's all we have
UPDATE temp_hiv_lab_tests t SET result_date =
    (select o.value_datetime from temp_hiv_test_date_obs o
     where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_10783
     order by o.date_created desc, o.obs_id desc limit 1);
UPDATE temp_hiv_lab_tests t SET result_date_received =
    (select o.value_datetime from temp_hiv_test_date_obs o
     where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_11387
     order by o.date_created desc, o.obs_id desc limit 1);

DROP TEMPORARY TABLE IF EXISTS temp_hiv_lab_constructs;
CREATE TEMPORARY TABLE temp_hiv_lab_constructs
(
obs_id          		INT,
obs_group_id    		INT,
person_id       		INT,
emr_id          		VARCHAR(25),
encounter_id    		INT,
test_date       		DATETIME,
test_type   			VARCHAR(255),
test_result				VARCHAR(255),
date_created    		DATETIME
);

-- the following load test constructs from instances where tests are recorded using a construct
-- in cases we haven't captured above (e.g. rapid and pcr tests)
set @hiv_test_construct = CONCEPT_FROM_MAPPING('PIH', '11522');
INSERT INTO temp_hiv_lab_constructs(obs_id, obs_group_id, person_id, emr_id, encounter_id, test_type, date_created)
select obs_id, obs_id, person_id, null, encounter_id, "HIV test", date_created
from obs o 
where voided  = 0 AND concept_id = @hiv_test_construct
and not EXISTS -- checks if this test has already been captured
	(select 1 from temp_hiv_lab_tests  t
	where t.obs_group_id = o.obs_id );

create index temp_hiv_lab_constructs_og on temp_hiv_lab_constructs(obs_group_id);

-- the constructs' test date and result obs, read once
set @c_pih_1837 = CONCEPT_FROM_MAPPING('PIH', '1837');
set @c_pih_2169 = CONCEPT_FROM_MAPPING('PIH', '2169');
DROP TEMPORARY TABLE IF EXISTS temp_hiv_construct_obs;
CREATE TEMPORARY TABLE temp_hiv_construct_obs
select o.obs_id, o.obs_group_id, o.concept_id, o.value_datetime, o.value_coded
from obs o
inner join temp_hiv_lab_constructs c on c.obs_group_id = o.obs_group_id
where o.voided = 0
and o.concept_id in (@c_pih_1837, @c_pih_2169);
create index temp_hiv_construct_obs_og on temp_hiv_construct_obs(obs_group_id, concept_id, obs_id);

-- test date: the group's 1837 obs (the latest entered if there are several, where obs_from_group_id_value_datetime failed)
UPDATE temp_hiv_lab_constructs t SET test_date =
    (select o.value_datetime from temp_hiv_construct_obs o
     where o.obs_group_id = t.obs_group_id and o.concept_id = @c_pih_1837
     order by o.obs_id desc limit 1);

-- test result: every answer's name, as obs_from_group_id_value_coded_list
DROP TEMPORARY TABLE IF EXISTS temp_hiv_construct_result;
CREATE TEMPORARY TABLE temp_hiv_construct_result (obs_group_id int primary key, test_result text);
insert into temp_hiv_construct_result (obs_group_id, test_result)
select o.obs_group_id,
       group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ')
from temp_hiv_construct_obs o
where o.concept_id = @c_pih_2169
group by o.obs_group_id;

UPDATE temp_hiv_lab_constructs t
inner join temp_hiv_construct_result r on r.obs_group_id = t.obs_group_id
SET t.test_result = r.test_result;

-- loads these back into the main temp table
insert into temp_hiv_lab_tests(obs_id,obs_group_id,person_id,emr_id,encounter_id,test_date,test_type,test_result,date_created)
select 
obs_id,obs_group_id,person_id,emr_id,encounter_id,test_date,test_type,test_result,date_created
from temp_hiv_lab_constructs
;

DROP TEMPORARY TABLE IF EXISTS hiv_tests_final;
CREATE TEMPORARY TABLE hiv_tests_final (
	person_id					INT(11),
    emr_id                      VARCHAR(50),
    hivemr_v1_id                VARCHAR(50),
    encounter_id                INT(11),
    encounter_type				VARCHAR(255),
    specimen_collection_date    DATE,
    result_date                 DATE,
    test_type                   VARCHAR(255),
    test_result                 VARCHAR(255),
    date_created    			DATETIME,
    index_asc                   INT,
    index_desc                  INT
);

insert into hiv_tests_final(person_id, emr_id, encounter_id, specimen_collection_date, result_date, test_type, test_result, date_created)
select person_id ,emr_id, encounter_id, COALESCE(test_date, test_date_specified), COALESCE(result_date,result_date_received),test_type, test_result, date_created
from temp_hiv_lab_tests;

-- identifiers once per patient
DROP TEMPORARY TABLE IF EXISTS temp_hiv_test_ids;
CREATE TEMPORARY TABLE temp_hiv_test_ids (person_id int primary key, emr_id varchar(50), hivemr_v1_id varchar(50));
insert into temp_hiv_test_ids (person_id)
select distinct person_id from hiv_tests_final;

-- zlemr() and patient_identifier() inlined: the persons' ZL EMR and HIV EMR v1 ids copied once, picked per person
DROP TEMPORARY TABLE IF EXISTS temp_hiv_test_identifiers;
CREATE TEMPORARY TABLE temp_hiv_test_identifiers
(patient_id            int,
 id_kind               char(3),
 preferred             tinyint,
 date_created          datetime,
 patient_identifier_id int,
 identifier            varchar(50),
 INDEX temp_hiv_test_identifiers_p (patient_id, id_kind, preferred, date_created, patient_identifier_id));
insert into temp_hiv_test_identifiers (patient_id, id_kind, preferred, date_created, patient_identifier_id, identifier)
select i.patient_id, 'emr', i.preferred, i.date_created, i.patient_identifier_id, i.identifier
from patient_identifier i
inner join patient_identifier_type it on it.patient_identifier_type_id = i.identifier_type
inner join temp_hiv_test_ids x on x.person_id = i.patient_id
where (it.name = 'ZL EMR ID' or it.uuid = 'ZL EMR ID')
  and i.voided = 0;
insert into temp_hiv_test_identifiers (patient_id, id_kind, preferred, date_created, patient_identifier_id, identifier)
select i.patient_id, 'hiv', i.preferred, i.date_created, i.patient_identifier_id, i.identifier
from patient_identifier i
inner join patient_identifier_type it on it.patient_identifier_type_id = i.identifier_type
inner join temp_hiv_test_ids x on x.person_id = i.patient_id
where (it.name = '139766e8-15f5-102d-96e4-000c29c2a5d7' or it.uuid = '139766e8-15f5-102d-96e4-000c29c2a5d7')
  and i.voided = 0;

update temp_hiv_test_ids x
set x.emr_id =
      (select i.identifier from temp_hiv_test_identifiers i
        where i.patient_id = x.person_id and i.id_kind = 'emr'
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_hiv_test_ids x
set x.hivemr_v1_id =
      (select i.identifier from temp_hiv_test_identifiers i
        where i.patient_id = x.person_id and i.id_kind = 'hiv'
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

create index hiv_tests_final_pi on hiv_tests_final(person_id);
create index hiv_tests_final_ei on hiv_tests_final(encounter_id);

update hiv_tests_final t
inner join temp_hiv_test_ids i on i.person_id = t.person_id
set t.emr_id = i.emr_id,
    t.hivemr_v1_id = i.hivemr_v1_id;

update hiv_tests_final t
inner join encounter e on e.encounter_id = t.encounter_id and e.voided = 0
inner join encounter_type et on et.encounter_type_id = e.encounter_type and et.retired = 0
set t.encounter_type = et.name;
/*
# indexes
# index_asc (ascending count of rows per patient, ordered by specimen date)
# index_desc (descending count of the above)

DROP TEMPORARY TABLE IF EXISTS temp_hiv_lab_index_asc;
CREATE TEMPORARY TABLE temp_hiv_lab_index_asc
(
			SELECT  
            person_id,
            encounter_id,
			specimen_collection_date,
            test_type,
            date_created,
			index_asc
FROM (SELECT  
             @r:= IF(@u = person_id, @r + 1,1) index_asc,
             person_id,
             encounter_id,
             specimen_collection_date,
             test_type,
             date_created,
			 @u:= person_id
            FROM hiv_tests_final,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY person_id, encounter_id ASC, specimen_collection_date ASC, date_created ASC, test_type ASC
        ) index_ascending );

DROP TEMPORARY TABLE IF EXISTS temp_hiv_lab_index_desc;
CREATE TEMPORARY TABLE temp_hiv_lab_index_desc
(
			SELECT  
            person_id,
            encounter_id,
			specimen_collection_date,
            test_type,
            date_created,
			index_desc
FROM (SELECT  
             @r:= IF(@u = person_id, @r + 1,1) index_desc,
             person_id,
             encounter_id,
             specimen_collection_date,
             test_type,
             date_created,
			 @u:= person_id
            FROM hiv_tests_final,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY person_id, encounter_id DESC, specimen_collection_date DESC, date_created DESC, test_type DESC
        ) index_descending );
	
create index temp_hiv_lab_index_asc_encounter_id on temp_hiv_lab_index_asc(encounter_id);
create index temp_hiv_lab_index_asc_test_type on temp_hiv_lab_index_asc(test_type);
create index temp_hiv_lab_index_desc_encounter_id on temp_hiv_lab_index_desc(encounter_id);
create index temp_hiv_lab_index_desc_test_type on temp_hiv_lab_index_desc(test_type);	

UPDATE hiv_tests_final tbf JOIN temp_hiv_lab_index_asc tbia ON tbf.encounter_id = tbia.encounter_id AND tbf.test_type = tbia.test_type
SET tbf.index_asc = tbia.index_asc;

UPDATE hiv_tests_final tbf JOIN temp_hiv_lab_index_desc tbia ON tbf.encounter_id = tbia.encounter_id AND tbf.test_type = tbia.test_type
SET tbf.index_desc = tbia.index_desc;
*/
SELECT
    emr_id,
    hivemr_v1_id,
    concat(@partition,'-',encounter_id),
    encounter_type,
    specimen_collection_date,
    result_date,
    test_type,
    test_result,
    date_created,
    index_asc,
    index_desc
FROM hiv_tests_final 
ORDER BY person_id -- , index_asc, index_desc
;
