## THIS IS A ROW-PER-ENCOUNTER EXPORT
## IT LIMITS THE DATA TO ENCOUNTERS OF SPECIFIC TYPES, AND WHICH CONTAIN RELEVANT VACCINATION OBSERVATIONS
## IT ALSO LIMITS TO PATIENTS WHO HAVE EVER BEEN IN THE MCH PROGRAM, AND WHO ARE NOT TEST PATIENTS
## FOR EFFICIENCY, THIS USES TEMPORARY TABLES TO LOAD DATA IN FROM OBS GROUPS AS APPROPRIATE

## START BUILDING PATIENT TABLE.  LIMIT TO NON-TEST PATIENTS EVER ENROLLED IN THE MCH PROGRAM
set @partition = '${partitionNum}';

drop temporary table if exists temp_patient;
create temporary table temp_patient
(
    patient_id     int primary key,
    dossier_num    varchar(50),
    zlemr_id       varchar(50),
    loc_registered varchar(255)
);

insert into temp_patient (patient_id)
select distinct pp.patient_id
from patient_program pp
         inner join program p on pp.program_id = p.program_id
where pp.voided = 0
  and p.name = 'MCH';

delete
from temp_patient
where patient_id in
      (
          select a.person_id
          from person_attribute a
                   inner join person_attribute_type t on a.person_attribute_type_id = t.person_attribute_type_id
          where a.value = 'true'
            and t.name = 'Test Patient'
      );

## ADD IDENTIFIERS TO PATIENT TABLE

-- each patient's earliest identifier of the type (by date_created, then patient_identifier_id)
-- (joining an ordered derived table picks that row only on MySQL 5.6, not on 5.7 or later)
-- Found per patient first: a subquery in the join condition itself is run for every pair of rows.
drop temporary table if exists temp_first_identifier;
create temporary table temp_first_identifier (patient_id int, dossier_id int, zlemr_id int, index (patient_id));
insert into temp_first_identifier (patient_id, dossier_id, zlemr_id)
select p.patient_id,
    (select i.patient_identifier_id
     from patient_identifier i
              inner join patient_identifier_type pit on i.identifier_type = pit.patient_identifier_type_id
     where i.patient_id = p.patient_id
       and i.voided = 0
       and pit.name = 'Nimewo Dosye'
     order by i.date_created asc, i.patient_identifier_id asc limit 1),
    (select i.patient_identifier_id
     from patient_identifier i
              inner join patient_identifier_type pit on i.identifier_type = pit.patient_identifier_type_id
              inner join location l2 on i.location_id = l2.location_id
     where i.patient_id = p.patient_id
       and i.voided = 0
       and pit.name = 'ZL EMR ID'
     order by i.date_created asc, i.patient_identifier_id asc limit 1)
from temp_patient p;

update temp_patient p
    inner join temp_first_identifier f on f.patient_id = p.patient_id
    inner join patient_identifier dos on dos.patient_identifier_id = f.dossier_id
set p.dossier_num = dos.identifier;

update temp_patient p
    inner join temp_first_identifier f on f.patient_id = p.patient_id
    inner join patient_identifier dos on dos.patient_identifier_id = f.zlemr_id
    inner join location l on l.location_id = dos.location_id
set p.zlemr_id       = dos.identifier,
    p.loc_registered = l.name;


## START BUILDING VACCINATION TABLE

drop temporary table if exists temp_vaccinations;
create temporary table temp_vaccinations
(
    obs_group_id int primary key,
    encounter_id int,
    vaccine      char(38),
    dose_number  int,
    vaccine_date date
);

insert into temp_vaccinations (obs_group_id, encounter_id, vaccine)
select o.obs_group_id, o.encounter_id, a.uuid
from obs o,
     concept c,
     concept a
where o.concept_id = c.concept_id
  and o.value_coded = a.concept_id
  and c.uuid = '2dc6c690-a5fe-4cc4-97cc-32c70200a2eb' # Vaccinations
  and o.voided = 0
-- of two obs of a question in one group, the latest entered (highest obs_id) is kept
order by o.obs_id
ON DUPLICATE KEY UPDATE encounter_id = o.encounter_id, vaccine = a.uuid;

insert into temp_vaccinations (obs_group_id, dose_number)
select o.obs_group_id, o.value_numeric
from obs o,
     concept c
where o.concept_id = c.concept_id
  and c.uuid = 'ef6b45b4-525e-4d74-bf81-a65a41f3feb9' # Vaccination Sequence Number
  and o.voided = 0
order by o.obs_id
ON DUPLICATE KEY UPDATE dose_number = o.value_numeric;

insert into temp_vaccinations (obs_group_id, vaccine_date)
select o.obs_group_id, o.value_datetime
from obs o,
     concept c
where o.concept_id = c.concept_id
  and c.uuid = '1410AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' # Vaccine Date
  and o.voided = 0
order by o.obs_id
ON DUPLICATE KEY UPDATE vaccine_date = o.value_datetime;

## BUILD ENCOUNTER TABLE.  THIS WILL REPRESENT THE ROWS IN THE EXPORT

drop temporary table if exists temp_vaccination_encounters;
create temporary table temp_vaccination_encounters (encounter_id int primary key);
insert into temp_vaccination_encounters (encounter_id)
select distinct encounter_id from temp_vaccinations where encounter_id is not null;

drop temporary table if exists temp_encounter;
create temporary table temp_encounter
(
    encounter_id       int primary key,
    patient_id         int,
    dossier_num        varchar(50),
    zlemr_id           varchar(50),
    loc_registered     varchar(255),
    encounter_datetime datetime,
    encounter_location varchar(50),
    site           varchar(255),
    visit_id           int,
    visit_location     varchar(100),
    encounter_type     varchar(50),
    provider           varchar(500),
    date_entered       DATETIME,
    user_entered       VARCHAR(50),
    bcg_1              datetime,
    polio_0            datetime,
    polio_1            datetime,
    polio_2            datetime,
    polio_3            datetime,
    polio_booster_1    datetime,
    polio_booster_2    datetime,
    pentavalent_1      datetime,
    pentavalent_2      datetime,
    pentavalent_3      datetime,
    rotavirus_1        datetime,
    rotavirus_2        datetime,
    mmr_1              datetime,
    tetanus_0          datetime,
    tetanus_1          datetime,
    tetanus_2          datetime,
    tetanus_3          datetime,
    tetanus_booster_1  datetime,
    tetanus_booster_2  datetime
);
insert into temp_encounter (encounter_id, patient_id, encounter_datetime, encounter_location, encounter_type, visit_id, provider, date_entered, user_entered)
SELECT e.encounter_id,
       e.patient_id,
       e.encounter_datetime,
       el.name,
       et.name,
       e.visit_id,
       CONCAT(pn.given_name, ' ', pn.family_name),
       e.date_created,
       ifnull(u.username, u.system_id)
FROM temp_patient p
         INNER JOIN encounter e ON p.patient_id = e.patient_id
         INNER JOIN encounter_type et on e.encounter_type = et.encounter_type_id
         INNER JOIN location el ON e.location_id = el.location_id
         -- one provider per encounter, as provider() picks it: the first non-voided encounter provider that has a
         -- non-voided name, named by that person's first non-voided name
         INNER JOIN (select ep2.encounter_id, min(ep2.encounter_provider_id) as encounter_provider_id
                     from encounter_provider ep2
                     inner join provider pv2 on pv2.provider_id = ep2.provider_id
                     where ep2.voided = 0
                       and ep2.encounter_id in (select encounter_id from temp_vaccination_encounters)
                       and exists (select 1 from person_name pn2 where pn2.person_id = pv2.person_id and pn2.voided = 0)
                     group by ep2.encounter_id) fp ON fp.encounter_id = e.encounter_id
         INNER JOIN encounter_provider ep ON ep.encounter_provider_id = fp.encounter_provider_id
         INNER JOIN provider pv ON pv.provider_id = ep.provider_id
         INNER JOIN (select pn3.person_id, min(pn3.person_name_id) as person_name_id
                     from person_name pn3
                     inner join (select distinct person_id from provider) pp3 on pp3.person_id = pn3.person_id
                     where pn3.voided = 0
                     group by pn3.person_id) fn ON fn.person_id = pv.person_id
         INNER JOIN person_name pn ON pn.person_name_id = fn.person_name_id
         LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE e.voided = 0
  AND e.encounter_id in (select encounter_id from temp_vaccinations)
  AND et.name in (
                  'Primary Care Adult Initial Consult',
                  'Primary Care Adult Followup Consult',
                  'Primary Care Pediatric Initial Consult',
                  'Primary Care Pediatric Followup Consult',
                  'ANC Intake',
                  'ANC Followup'
    )
;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_encounter t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

create index temp_encounter_vi on temp_encounter(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_encounter t
inner join visit v on v.visit_id = t.visit_id
inner join locations l on l.location_id = v.location_id
set t.visit_location = l.location_name,
    t.site = l.location_name;

-- latest entered vaccination group (highest obs_group_id) per encounter, vaccine and dose
drop temporary table if exists temp_vaccinations_latest;
create temporary table temp_vaccinations_latest
select encounter_id, vaccine, dose_number, max(obs_group_id) as obs_group_id
from temp_vaccinations
group by encounter_id, vaccine, dose_number;
create index temp_vaccinations_latest_evd on temp_vaccinations_latest (encounter_id, vaccine, dose_number);

# BACILLE CAMILE-GUERIN VACCINATION

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd4e004-26fe-102b-80cb-0017a47871b2' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.bcg_1 = v.vaccine_date;

# ORAL POLIO VACCINATION

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 0
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_0 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 2
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_2 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 3
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_3 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 11
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_booster_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3cd42c36-26fe-102b-80cb-0017a47871b2' and l.dose_number = 12
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.polio_booster_2 = v.vaccine_date;

# PENTAVALENT PNEUMOVAX

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.pentavalent_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 2
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.pentavalent_2 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '1423AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 3
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.pentavalent_3 = v.vaccine_date;

# ROTAVIRUS VACCINE

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '83531AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.rotavirus_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '83531AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 2
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.rotavirus_2 = v.vaccine_date;

# MEASLES/RUBELLA VACCINE

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '162586AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.mmr_1 = v.vaccine_date;

# DIPTHERIA / TETANUS

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 0
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_0 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 1
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 2
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_2 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 3
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_3 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 11
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_booster_1 = v.vaccine_date;

update temp_encounter e
    inner join temp_vaccinations_latest l on e.encounter_id = l.encounter_id and
                                      l.vaccine = '3ccc6b7c-26fe-102b-80cb-0017a47871b2' and l.dose_number = 12
    inner join temp_vaccinations v on v.obs_group_id = l.obs_group_id
set e.tetanus_booster_2 = v.vaccine_date;

## EXECUTE FINAL SELECTION, JOINING ON ABOVE TABLES

SELECT p.dossier_num       as dossierId,
       p.zlemr_id          as zlemr,
       p.loc_registered    as loc_registered,
       concat(@partition,'-',e.encounter_id),
       e.encounter_datetime,
       e.encounter_location,
       e.site,
       concat(@partition,'-',e.visit_id) as visit_id,
       e.visit_location,
       e.encounter_type,
       e.provider,
       e.date_entered,
       e.user_entered,
       e.bcg_1             as 'BCG dose 1',
       e.polio_0           as 'Polio dose 0',
       e.polio_1           as 'Polio dose 1',
       e.polio_2           as 'Polio dose 2',
       e.polio_3           as 'Polio dose 3',
       e.polio_booster_1   as 'Polio Booster 1',
       e.polio_booster_2   as 'Polio Booster 2',
       e.pentavalent_1     as 'Pentavalent dose 1',
       e.pentavalent_2     as 'Pentavalent dose 2',
       e.pentavalent_3     as 'Pentavalent dose 3',
       e.rotavirus_1       as 'Rotavirus dose 1',
       e.rotavirus_2       as 'Rotavirus dose 2',
       e.mmr_1             as 'Measles/Rubella dose 1',
       e.tetanus_0         as 'DT dose 0',
       e.tetanus_1         as 'DT dose 1',
       e.tetanus_2         as 'DT dose 2',
       e.tetanus_3         as 'DT dose 3',
       e.tetanus_booster_1 as 'DT Booster 1',
       e.tetanus_booster_2 as 'DT Booster 2'
FROM temp_encounter e
         INNER JOIN temp_patient p on e.patient_id = p.patient_id
;
