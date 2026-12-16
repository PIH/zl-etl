SET @locale = 'en';
SET @partition = '${partitionNum}';

-- ---------------------------------------------------------------
-- 0. Resolve every concept / metadata lookup ONCE up front.
--    (Calling concept_from_mapping() inside a WHERE clause or an UPDATE
--    can make MySQL evaluate it for every row and skip the concept_id index.)
-- ---------------------------------------------------------------
set @coded_dx_concept     = concept_from_mapping('PIH','3064');
set @noncoded_dx_concept  = concept_from_mapping('PIH','Diagnosis or problem, non-coded');
set @dx_order             = concept_from_mapping('PIH','7537');
set @certainty            = concept_from_mapping('PIH','1379');
set @set_weekly_notifiable = concept_from_mapping('PIH','7676');
set @set_santeFamn        = concept_from_mapping('PIH','7957');
set @set_urgent           = concept_from_mapping('PIH','7679');
set @set_psychological    = concept_from_mapping('PIH','7942');
set @set_pediatric        = concept_from_mapping('PIH','7933');
set @set_outpatient       = concept_from_mapping('PIH','7936');
set @set_ncd              = concept_from_mapping('PIH','7935');
set @set_ed               = concept_from_mapping('PIH','7934');
set @set_age_restricted   = concept_from_mapping('PIH','7677');
set @set_oncology         = concept_from_mapping('PIH','8934');
select concept_id into @non_diagnoses from concept where uuid = 'a2d2124b-fc2e-4aa2-ac87-792d4205dd8d';
set @primary_id_type      = metadata_uuid('org.openmrs.module.emrapi', 'emr.primaryIdentifierType');

-- date window: same meaning as date(obs_datetime) between @startDate and @endDate,
-- but written so the obs_datetime column isn't wrapped in a function
-- (assumes @startDate / @endDate are plain dates, as before)
set @startDateTime = @startDate;
set @endDateExcl   = date_add(@endDate, interval 1 day);

-- ---------------------------------------------------------------
-- 1. Base rows: one per diagnosis obs (narrow table)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_dx_obs;
CREATE TEMPORARY TABLE temp_dx_obs
(
 obs_id             int(11) primary key,
 patient_id         int(11),
 encounter_id       int(11),
 obs_group_id       int(11),
 obs_datetime       datetime,
 date_created       datetime,
 diagnosis_concept  int(11),
 diagnosis_entered  text,
 coded              varchar(255)
);

-- coded diagnoses
insert into temp_dx_obs (obs_id, patient_id, encounter_id, obs_group_id, obs_datetime, date_created, diagnosis_concept, coded)
select o.obs_id, o.person_id, o.encounter_id, o.obs_group_id, o.obs_datetime, o.date_created, o.value_coded, 1
from obs o
where o.concept_id = @coded_dx_concept
  and o.voided = 0
  and (@startDateTime is null or o.obs_datetime >= @startDateTime)
  and (@endDateExcl   is null or o.obs_datetime <  @endDateExcl);

-- non-coded diagnoses, with their diagnosis group so they get dx_order / certainty too
insert into temp_dx_obs (obs_id, patient_id, encounter_id, obs_group_id, obs_datetime, date_created, diagnosis_entered, coded)
select o.obs_id, o.person_id, o.encounter_id, o.obs_group_id, o.obs_datetime, o.date_created, o.value_text, 0
from obs o
where o.concept_id = @noncoded_dx_concept
  and o.voided = 0
  and (@startDateTime is null or o.obs_datetime >= @startDateTime)
  and (@endDateExcl   is null or o.obs_datetime <  @endDateExcl);

-- ---------------------------------------------------------------
-- 2. Lookup tables, each keyed by a primary key
-- ---------------------------------------------------------------

-- dx order + certainty, one row per obs group: each from the latest entered obs (highest obs_id)
DROP TEMPORARY TABLE IF EXISTS temp_dx_group;
CREATE TEMPORARY TABLE temp_dx_group
(
 obs_group_id int(11) primary key,
 dx_order     varchar(255),
 certainty    varchar(255)
);
insert into temp_dx_group (obs_group_id, dx_order, certainty)
select l.obs_group_id,
       max(case when l.concept_id = @dx_order  then concept_name(o.value_coded, @locale) end),
       max(case when l.concept_id = @certainty then concept_name(o.value_coded, @locale) end)
from (select o.obs_group_id, o.concept_id, max(o.obs_id) as obs_id
      from (select distinct obs_group_id from temp_dx_obs where obs_group_id is not null) g
      inner join obs o on o.obs_group_id = g.obs_group_id
      where o.concept_id in (@dx_order, @certainty)
        and o.voided = 0
      group by o.obs_group_id, o.concept_id) l
inner join obs o on o.obs_id = l.obs_id
group by l.obs_group_id;

-- first diagnosis: earliest date per (patient, concept) across the patient's
-- WHOLE history of coded dxs (not just the @startDate-@endDate window).
-- A row is "first" when its date equals that earliest date.
DROP TEMPORARY TABLE IF EXISTS temp_dx_first;
CREATE TEMPORARY TABLE temp_dx_first
(
 patient_id        int(11),
 diagnosis_concept int(11),
 first_date        date,
 primary key (patient_id, diagnosis_concept)
);
insert into temp_dx_first (patient_id, diagnosis_concept, first_date)
select o.person_id, o.value_coded, min(date(o.obs_datetime))
from (select distinct patient_id, diagnosis_concept
      from temp_dx_obs
      where coded = '1'
        and diagnosis_concept is not null) pc
inner join obs o on o.person_id   = pc.patient_id
                and o.value_coded = pc.diagnosis_concept
where o.concept_id = @coded_dx_concept
  and o.voided = 0
group by o.person_id, o.value_coded;

-- concept-level info: names, ICD10 and set membership, once per distinct concept
DROP TEMPORARY TABLE IF EXISTS temp_dx_concept;
CREATE TEMPORARY TABLE temp_dx_concept
(
 diagnosis_concept  int(11) primary key,
 diagnosis_coded_fr varchar(255),
 diagnosis_coded_en varchar(255),
 icd10_code         varchar(255),
 weekly_notifiable  int(1),
 urgent             int(1),
 santeFamn          int(1),
 psychological      int(1),
 pediatric          int(1),
 outpatient         int(1),
 ncd                int(1),
 non_diagnosis      int(1),
 ed                 int(1),
 age_restricted     int(1),
 oncology           int(1)
);
insert into temp_dx_concept (diagnosis_concept, diagnosis_coded_fr, diagnosis_coded_en)
select c.diagnosis_concept,
       concept_name(c.diagnosis_concept, 'fr'),
       concept_name(c.diagnosis_concept, 'en')
from (select distinct diagnosis_concept from temp_dx_obs where diagnosis_concept is not null) c;

-- ICD-10 code as retrieveICD10(): candidate mappings copied once, then picked per concept in its order
drop temporary table if exists temp_dx_icd10;
create temporary table temp_dx_icd10
(
 concept_id int(11),
 same_as    int(1),
 code       varchar(255),
 term_id    int(11),
 index temp_dx_icd10_c (concept_id)
);
insert into temp_dx_icd10
select crm.concept_id, if(cmt.uuid = '35543629-7d8c-11e1-909d-c80aa9edcf4e', 0, 1), crt.code, crt.concept_reference_term_id
from concept_reference_map crm
inner join temp_dx_concept dc on dc.diagnosis_concept = crm.concept_id
inner join concept_reference_term crt on crm.concept_reference_term_id = crt.concept_reference_term_id
inner join concept_reference_source crs on crt.concept_source_id = crs.concept_source_id and crs.retired = 0
inner join concept_map_type cmt on cmt.concept_map_type_id = crm.concept_map_type_id
where crt.retired = 0
and crs.name = 'ICD-10-WHO';

update temp_dx_concept t set t.icd10_code = (select x.code from temp_dx_icd10 x where x.concept_id = t.diagnosis_concept order by x.same_as, x.code, x.term_id limit 1);

-- set membership as concept_in_set(): 1 when in the set or one of its member sets, otherwise NULL
update temp_dx_concept t set t.weekly_notifiable = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_weekly_notifiable)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_weekly_notifiable and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.urgent = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_urgent)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_urgent and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.santeFamn = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_santeFamn)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_santeFamn and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.psychological = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_psychological)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_psychological and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.pediatric = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_pediatric)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_pediatric and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.outpatient = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_outpatient)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_outpatient and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.ncd = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_ncd)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_ncd and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.non_diagnosis = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @non_diagnoses)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @non_diagnoses and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.ed = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_ed)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_ed and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.age_restricted = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_age_restricted)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_age_restricted and cs2.concept_id = t.diagnosis_concept), 1, null);
update temp_dx_concept t set t.oncology = if(exists (select 1 from concept_set cs where cs.concept_id = t.diagnosis_concept and cs.concept_set = @set_oncology)
        or exists (select 1 from concept_set cs inner join concept_set cs2 on cs2.concept_set = cs.concept_id
                   where cs.concept_set = @set_oncology and cs2.concept_id = t.diagnosis_concept), 1, null);

-- each patient's address, picked once per patient (P4)
DROP TEMPORARY TABLE IF EXISTS temp_dx_address;
CREATE TEMPORARY TABLE temp_dx_address
(
 patient_id        int(11) primary key,
 person_address_id int(11)
);
insert into temp_dx_address (patient_id, person_address_id)
select p.patient_id,
      (select a2.person_address_id from person_address a2
       where a2.person_id = p.patient_id
         and a2.voided = 0
       order by a2.preferred desc, a2.date_created desc, a2.person_address_id desc limit 1)
from (select distinct patient_id from temp_dx_obs) p;

-- location of each patient's first registration encounter (as loc_registered()), in one grouped pass
set @et_registration = encounter_type('873f968a-73a8-4f9c-ac78-9f4778b751b6');
DROP TEMPORARY TABLE IF EXISTS temp_dx_registration;
CREATE TEMPORARY TABLE temp_dx_registration
(
 patient_id     int(11) primary key,
 loc_registered varchar(255)
);
insert into temp_dx_registration (patient_id, loc_registered)
select r.patient_id, l.name
from (select patient_id, min(encounter_id) as encounter_id
      from encounter
      where encounter_type = @et_registration
        and voided = 0
      group by patient_id) r
inner join encounter e on e.encounter_id = r.encounter_id
inner join location l on l.location_id = e.location_id;

-- patient-level info, once per distinct patient
DROP TEMPORARY TABLE IF EXISTS temp_dx_patient;
CREATE TEMPORARY TABLE temp_dx_patient
(
 patient_id               int(11) primary key,
 dossierId                varchar(50),
 patient_primary_id       varchar(50),
 loc_registered           varchar(255),
 unknown_patient          varchar(50),
 gender                   varchar(50),
 department               varchar(255),
 commune                  varchar(255),
 section                  varchar(255),
 locality                 varchar(255),
 street_landmark          varchar(255),
 birthdate                datetime,
 birthdate_estimated      boolean,
 section_communale_CDC_ID varchar(11)
);
insert into temp_dx_patient
select p.patient_id,
       null,
       null,
       r.loc_registered,
       null,
       if(pe.voided = 0, pe.gender, null),
       a.state_province,
       a.city_village,
       a.address3,
       a.address1,
       a.address2,
       pe.birthdate,
       pe.birthdate_estimated,
       null
from (select distinct patient_id from temp_dx_obs) p
left join person pe on pe.person_id = p.patient_id
left join temp_dx_registration r on r.patient_id = p.patient_id
left join temp_dx_address da on da.patient_id = p.patient_id
left join person_address a on a.person_address_id = da.person_address_id;

set @primary_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where name = @primary_id_type or uuid = @primary_id_type order by patient_identifier_type_id limit 1);
set @dossier_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566' order by patient_identifier_type_id limit 1);
-- candidate identifiers of the job's patients, picked per patient below in patient_identifier()'s /
-- dosid()'s own order (P6: one read of patient_identifier, then picks from an indexed temp table)
drop temporary table if exists temp_dx_ids;
create temporary table temp_dx_ids
(
 patient_identifier_id int(11) primary key,
 patient_id            int(11),
 identifier_type       int(11),
 identifier            varchar(50),
 preferred             tinyint(1),
 date_created          datetime,
 index temp_dx_ids_pt (patient_id, identifier_type)
);
insert into temp_dx_ids
select i.patient_identifier_id, i.patient_id, i.identifier_type, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join temp_dx_patient pts on pts.patient_id = i.patient_id
where i.voided = 0
and i.identifier_type in (@primary_id_type_id, @dossier_id_type_id);

update temp_dx_patient t set t.patient_primary_id = (select i.identifier from temp_dx_ids i where i.patient_id = t.patient_id and i.identifier_type = @primary_id_type_id
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_dx_patient t set t.dossierId = (select i.identifier from temp_dx_ids i where i.patient_id = t.patient_id and i.identifier_type = @dossier_id_type_id
     order by i.preferred desc, i.date_created asc, i.patient_identifier_id asc limit 1);

-- unknown patient flag as unknown_patient(): the patient's id when a non-voided Unknown patient attribute exists
set @unknown_patient_attr = (select person_attribute_type_id from person_attribute_type where name = 'Unknown patient');
update temp_dx_patient t
inner join (select distinct person_id from person_attribute
            where person_attribute_type_id = @unknown_patient_attr and voided = 0) u on u.person_id = t.patient_id
set t.unknown_patient = u.person_id;

-- section communale CDC id as cdc_id(): the address hierarchy section of the patient's picked address
-- (same pick as cdc_id(); the lowest entry id if the names match more than one section)
update temp_dx_patient t
inner join (select da.patient_id, min(ahe_section.address_hierarchy_entry_id) as section_id
            from temp_dx_address da
            inner join person_address pa on pa.person_address_id = da.person_address_id
            inner join address_hierarchy_entry ahe_country on ahe_country.name = pa.country
            inner join address_hierarchy_entry ahe_dept on ahe_dept.level_id = ahe_country.level_id + 1 and ahe_dept.parent_id = ahe_country.address_hierarchy_entry_id and ahe_dept.name = pa.state_province
            inner join address_hierarchy_entry ahe_commune on ahe_commune.level_id = ahe_dept.level_id + 1 and ahe_commune.parent_id = ahe_dept.address_hierarchy_entry_id and ahe_commune.name = pa.city_village
            inner join address_hierarchy_entry ahe_section on ahe_section.level_id = ahe_commune.level_id + 1 and ahe_section.parent_id = ahe_commune.address_hierarchy_entry_id and ahe_section.name = pa.address3
            group by da.patient_id) s on s.patient_id = t.patient_id
inner join address_hierarchy_entry ahe on ahe.address_hierarchy_entry_id = s.section_id
set t.section_communale_CDC_ID = ahe.user_generated_id;

-- user names and encounter type names (small tables; function runs once per user / type)
DROP TEMPORARY TABLE IF EXISTS temp_dx_users;
CREATE TEMPORARY TABLE temp_dx_users
(
 user_id   int(11) primary key,
 user_name varchar(255)
);
insert into temp_dx_users (user_id)
select user_id from users;

-- user names as person_name_of_user(): candidate names copied once, then picked per user in its order
drop temporary table if exists temp_dx_user_names;
create temporary table temp_dx_user_names
(
 user_id        int(11),
 person_name_id int(11),
 preferred      tinyint(1),
 date_created   datetime,
 given_name     varchar(50),
 family_name    varchar(50),
 index temp_dx_user_names_u (user_id)
);
insert into temp_dx_user_names
select u.user_id, pn.person_name_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0
where u.user_id in (select user_id from temp_dx_users);

update temp_dx_users t
set t.user_name = (select concat(n.given_name, ' ', n.family_name) from temp_dx_user_names n
                   where n.user_id = t.user_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

DROP TEMPORARY TABLE IF EXISTS temp_dx_enc_types;
CREATE TEMPORARY TABLE temp_dx_enc_types
(
 encounter_type_id int(11) primary key,
 encounter_type    varchar(255)
);
insert into temp_dx_enc_types
select encounter_type_id, name from encounter_type;

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
DROP TEMPORARY TABLE IF EXISTS temp_dx_provider;
CREATE TEMPORARY TABLE temp_dx_provider
(
 encounter_id          int(11) primary key,
 encounter_provider_id int(11),
 provider_name         varchar(255)
);
insert into temp_dx_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select distinct encounter_id from temp_dx_obs where encounter_id is not null) de on de.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
  and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_dx_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) as person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider)
            group by person_id) n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

-- encounter-level info, once per distinct encounter
DROP TEMPORARY TABLE IF EXISTS temp_dx_encounter;
CREATE TEMPORARY TABLE temp_dx_encounter
(
 encounter_id       int(11) primary key,
 visit_id           int(11),
 date_created       datetime,
 encounter_location varchar(255),
 site               varchar(255),
 visit_location     varchar(255),
 encounter_type     varchar(255),
 entered_by         varchar(255),
 provider           varchar(255),
 age_at_encounter   int(3)
);
insert into temp_dx_encounter
select e.encounter_id,
       e.visit_id,
       e.date_created,
       el.location_name,
       -- site: visit's location when there is one, otherwise the
       -- Visit Location ancestor of the encounter location (same as before)
       coalesce(vl.location_name, el.site),
       vl.location_name,
       et.encounter_type,
       u.user_name,
       pr.provider_name,
       TIMESTAMPDIFF(YEAR, pp.birthdate, e.encounter_datetime)
from (select distinct encounter_id from temp_dx_obs where encounter_id is not null) de
inner join encounter e          on e.encounter_id       = de.encounter_id
left join locations el          on el.location_id       = e.location_id
left join visit v               on v.visit_id           = e.visit_id
left join locations vl          on vl.location_id       = v.location_id
left join temp_dx_enc_types et  on et.encounter_type_id = e.encounter_type
left join temp_dx_users u       on u.user_id            = e.creator
left join temp_dx_provider pr   on pr.encounter_id      = e.encounter_id
left join person pp             on pp.person_id         = e.patient_id;

-- ---------------------------------------------------------------
-- 3. Final output: one pass joining everything (no full-table UPDATEs)
-- ---------------------------------------------------------------
select
CONCAT(@partition, '-', d.patient_id) as patient_id,
p.dossierId,
p.patient_primary_id,
p.loc_registered,
p.unknown_patient,
p.gender,
e.age_at_encounter,
p.department,
p.commune,
p.section,
p.locality,
p.street_landmark,
CONCAT(@partition, '-', d.encounter_id) as encounter_id,
e.encounter_location,
e.site,
CONCAT(@partition, '-', d.obs_id) as obs_id,
d.obs_datetime,
e.entered_by,
e.provider,
case when d.coded = '1' then dc.diagnosis_coded_fr else d.diagnosis_entered end as diagnosis_entered,
g.dx_order,
g.certainty,
d.coded,
d.diagnosis_concept,
dc.diagnosis_coded_fr,
dc.diagnosis_coded_en,
dc.icd10_code,
dc.weekly_notifiable,
dc.urgent,
dc.santeFamn,
dc.psychological,
dc.pediatric,
dc.outpatient,
dc.ncd,
dc.non_diagnosis,
dc.ed,
dc.age_restricted,
dc.oncology,
-- encounter's date_created overrides the obs date_created when there is an encounter (as before)
coalesce(e.date_created, d.date_created) as date_created,
-- retrospective: entered more than 30 minutes after the obs datetime
-- (full datetime difference, so entries on a later day are counted)
IF(TIMESTAMPDIFF(SECOND, d.obs_datetime, coalesce(e.date_created, d.date_created)) > 1800, 1, 0) as retrospective,
CONCAT(@partition, '-', e.visit_id) as visit_id,
e.visit_location,
p.birthdate,
p.birthdate_estimated,
e.encounter_type,
p.section_communale_CDC_ID,
case
  when d.coded <> '1' then null
  when d.diagnosis_concept is null then 1
  when date(d.obs_datetime) = f.first_date then 1
  else 0
end as first_diagnosis
from temp_dx_obs d
left join temp_dx_patient   p  on p.patient_id        = d.patient_id
left join temp_dx_encounter e  on e.encounter_id      = d.encounter_id
left join temp_dx_group     g  on g.obs_group_id      = d.obs_group_id
left join temp_dx_concept   dc on dc.diagnosis_concept = d.diagnosis_concept
left join temp_dx_first     f  on f.patient_id        = d.patient_id
                              and f.diagnosis_concept = d.diagnosis_concept
;
