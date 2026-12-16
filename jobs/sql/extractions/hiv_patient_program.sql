DROP TEMPORARY TABLE IF EXISTS temp_hiv_patient_program;

CREATE TEMPORARY TABLE temp_hiv_patient_program
(
  hiv_program_id int(11),
  patient_id int(11),
  date_enrolled date,
  date_completed date,
  location_id int,
  location varchar(255),
  outcome_concept_id int,
  outcome varchar(255),
  index_asc	int,
  index_desc int
);

set @hiv_program = (select program_id from program where uuid='b1cb1fc1-5190-4f7a-af08-48870975dafc');

INSERT into temp_hiv_patient_program (hiv_program_id, patient_id, date_enrolled, date_completed, location_id,outcome_concept_id)
select patient_program_id, patient_id, date_enrolled, date_completed,location_id,outcome_concept_id
    from patient_program
    where voided=0
    and program_id = @hiv_program;

## Delete test patients
DELETE FROM temp_hiv_patient_program WHERE
patient_id IN (
               SELECT
                      a.person_id
                      FROM person_attribute a
                      INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
                      AND a.value = 'true' AND t.name = 'Test Patient'
               );

-- location_name() inlined
update temp_hiv_patient_program t
left outer join location l on l.location_id = t.location_id
set t.location = l.name,
    t.outcome = concept_name(t.outcome_concept_id, 'en');

-- zlemr() inlined: the patients' ZL EMR IDs copied once, picked per patient
drop temporary table if exists temp_hpp_emrids;
create temporary table temp_hpp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_hpp_emrids (patient_id)
select distinct patient_id from temp_hiv_patient_program;

drop temporary table if exists temp_hpp_identifiers;
create temporary table temp_hpp_identifiers
(patient_id            int,
 preferred             tinyint,
 date_created          datetime,
 patient_identifier_id int,
 identifier            varchar(50),
 index temp_hpp_identifiers_p (patient_id, preferred, date_created, patient_identifier_id));
insert into temp_hpp_identifiers (patient_id, preferred, date_created, patient_identifier_id, identifier)
select i.patient_id, i.preferred, i.date_created, i.patient_identifier_id, i.identifier
from patient_identifier i
inner join patient_identifier_type it on it.patient_identifier_type_id = i.identifier_type
inner join temp_hpp_emrids e on e.patient_id = i.patient_id
where (it.name = 'ZL EMR ID' or it.uuid = 'ZL EMR ID')
  and i.voided = 0;

update temp_hpp_emrids e
set e.emr_id =
      (select i.identifier from temp_hpp_identifiers i
        where i.patient_id = e.patient_id
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

select
       hiv_program_id,
       e.emr_id as `zlemr(patient_id)`,
       date_enrolled,
       date_completed,
       location,
       outcome,
       index_asc,
       index_desc
from temp_hiv_patient_program t
left outer join temp_hpp_emrids e on e.patient_id = t.patient_id;
