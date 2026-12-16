set @partition = '${partitionNum}';
set @locale = 'en';

-- ---------------------------------------------------------------
-- 0. Resolve every lookup ONCE up front
-- ---------------------------------------------------------------
select person_attribute_type_id into @telephone        from person_attribute_type where name = 'Telephone Number';
select person_attribute_type_id into @motherName       from person_attribute_type where name = 'First Name of Mother';
select person_attribute_type_id into @healthCenterAttr from person_attribute_type where uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';
set @civilStatus = concept_from_mapping('PIH','1054');
set @occupation  = concept_from_mapping('PIH','1304');
set @patient_url = SUBSTRING_INDEX(global_property_value('host.url',null), "/", 3);

-- ---------------------------------------------------------------
-- 1. Main table (same column types as before)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_patients;
CREATE TEMPORARY TABLE temp_patients
(
emr_id                            varchar(50),
hiv_emr_id                        varchar(50),
dossier_id                        varchar(50),
patient_id                        int primary key,
mothers_first_name                varchar(255),
country                           varchar(255),
registration_encounter_id         int(11),
department                        varchar(255),
commune                           varchar(255),
section_communale                 varchar(255),
locality                          varchar(255),
telephone_number                  varchar(255),
health_center                     varchar(255),
site                              varchar(255),
civil_status                      varchar(255),
occupation                        varchar(255),
reg_location                      varchar(50),
reg_location_id                   int(11),
registration_date                 date,
registration_entry_date           datetime,
creator                           int(11),
user_entered                      varchar(50),
first_encounter_date              date,
last_encounter_date               date,
name                              varchar(50),
family_name                       varchar(50),
dob                               date,
dob_estimated                     bit,
gender                            varchar(2),
dead                              bit,
death_date                        date,
cause_of_death_concept_id         int(11),
cause_of_death                    varchar(100),
last_modified_patient             datetime,
last_modified_datetime            datetime,
last_modified_person_datetime     datetime,
last_modified_name_datetime       datetime,
last_modified_address_datetime    datetime,
last_modified_attributes_datetime datetime,
last_modified_obs_datetime        datetime,
last_modified_registration_datetime datetime,
patient_uuid                      varchar(38),
patient_url                       text,
index temp_patients_pri (registration_encounter_id)
);

-- each patient's preferred name and address, picked once per patient (P4)
drop temporary table if exists temp_pt_name_address;
create temporary table temp_pt_name_address
(patient_id        int(11) primary key,
 person_name_id    int(11),
 person_address_id int(11));
insert into temp_pt_name_address (patient_id, person_name_id, person_address_id)
select pt.patient_id,
      (select n2.person_name_id from person_name n2
       where n2.person_id = pt.patient_id
         and n2.voided = 0
       order by n2.preferred desc, n2.date_created desc, n2.person_name_id desc limit 1),
      (select a2.person_address_id from person_address a2
       where a2.person_id = pt.patient_id
         and a2.voided = 0
       order by a2.preferred desc, a2.date_created desc, a2.person_address_id desc limit 1)
from patient pt
where pt.voided = 0;

-- each patient's latest registration encounter (as latestEnc(): latest encounter_datetime, then highest
-- encounter_id), in two grouped passes over encounter
drop temporary table if exists temp_pt_reg_datetime;
create temporary table temp_pt_reg_datetime
(patient_id         int(11) primary key,
 encounter_datetime datetime);
insert into temp_pt_reg_datetime
select patient_id, max(encounter_datetime)
from encounter
where voided = 0
  and encounter_type in (select encounter_type_id from encounter_type where name = 'Enregistrement de patient')
group by patient_id;

drop temporary table if exists temp_pt_reg_encounter;
create temporary table temp_pt_reg_encounter
(patient_id   int(11) primary key,
 encounter_id int(11));
insert into temp_pt_reg_encounter
select e.patient_id, max(e.encounter_id)
from encounter e
inner join temp_pt_reg_datetime r on r.patient_id = e.patient_id and r.encounter_datetime = e.encounter_datetime
where e.voided = 0
  and e.encounter_type in (select encounter_type_id from encounter_type where name = 'Enregistrement de patient')
group by e.patient_id;

-- ONE pass over patients: person, preferred name, preferred address and registration encounter
-- (identifiers and attributes are picked below).
-- Replaces 11 separate full-table UPDATEs.
insert into temp_patients
(patient_id, last_modified_patient,
 gender, dob, dob_estimated, dead, death_date, cause_of_death_concept_id, cause_of_death,
 last_modified_person_datetime, patient_uuid,
 name, family_name, last_modified_name_datetime,
 country, department, commune, section_communale, locality, last_modified_address_datetime,
 emr_id, hiv_emr_id, dossier_id,
 telephone_number, mothers_first_name,
 registration_encounter_id)
select
 pt.patient_id,
 COALESCE(pt.date_changed, pt.date_created),
 p.gender,
 p.birthdate,
 p.birthdate_estimated,
 p.dead,
 date(p.death_date),
 p.cause_of_death,
 case when p.cause_of_death is not null then concept_name(p.cause_of_death, @locale) end,
 COALESCE(p.date_changed, p.date_created),
 p.uuid,
 n.given_name,
 n.family_name,
 COALESCE(n.date_changed, n.date_created),
 a.country,
 a.state_province,
 a.city_village,
 a.address3,
 a.address1,
 COALESCE(a.date_changed, a.date_created),
 null,
 null,
 null,
 null,
 null,
 r.encounter_id
from patient pt
left join person p on p.person_id = pt.patient_id
left join temp_pt_name_address na on na.patient_id = pt.patient_id
left join person_name n on n.person_name_id = na.person_name_id
left join person_address a on a.person_address_id = na.person_address_id
left join temp_pt_reg_encounter r on r.patient_id = pt.patient_id
where pt.voided = 0;

set @emr_id_type = (select patient_identifier_type_id from patient_identifier_type
    where name = 'a541af1e-105c-40bf-b345-ba1fd6a59b85' or uuid = 'a541af1e-105c-40bf-b345-ba1fd6a59b85' order by patient_identifier_type_id limit 1);
set @hiv_emr_id_type = (select patient_identifier_type_id from patient_identifier_type
    where name = '139766e8-15f5-102d-96e4-000c29c2a5d7' or uuid = '139766e8-15f5-102d-96e4-000c29c2a5d7' order by patient_identifier_type_id limit 1);
set @dossier_id_type = (select patient_identifier_type_id from patient_identifier_type
    where name = 'e66645eb-03a8-4991-b4ce-e87318e37566' or uuid = 'e66645eb-03a8-4991-b4ce-e87318e37566' order by patient_identifier_type_id limit 1);
-- candidate identifiers of the job's patients, picked per patient below in patient_identifier()'s /
-- dosid()'s own order (P6: one read of patient_identifier, then picks from an indexed temp table)
drop temporary table if exists temp_pt_ids;
create temporary table temp_pt_ids
(
 patient_identifier_id int(11) primary key,
 patient_id            int(11),
 identifier_type       int(11),
 identifier            varchar(50),
 preferred             tinyint(1),
 date_created          datetime,
 index temp_pt_ids_pt (patient_id, identifier_type)
);
insert into temp_pt_ids
select i.patient_identifier_id, i.patient_id, i.identifier_type, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join temp_patients pts on pts.patient_id = i.patient_id
where i.voided = 0
and i.identifier_type in (@emr_id_type, @hiv_emr_id_type, @dossier_id_type);

-- as patient_identifier(): latest preferred identifier of each type
update temp_patients t set t.emr_id = (select i.identifier from temp_pt_ids i where i.patient_id = t.patient_id and i.identifier_type = @emr_id_type
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_patients t set t.hiv_emr_id = (select i.identifier from temp_pt_ids i where i.patient_id = t.patient_id and i.identifier_type = @hiv_emr_id_type
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_patients t set t.dossier_id = (select i.identifier from temp_pt_ids i where i.patient_id = t.patient_id and i.identifier_type = @dossier_id_type
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- telephone / mother's name as person_attribute_value(): candidate attributes copied once,
-- then the latest picked per patient in its order
drop temporary table if exists temp_pt_attrs;
create temporary table temp_pt_attrs
(
 person_attribute_id int(11) primary key,
 person_id           int(11),
 att_name            varchar(50),
 value               varchar(50),
 date_created        datetime,
 index temp_pt_attrs_p (person_id, att_name)
);
insert into temp_pt_attrs
select a.person_attribute_id, a.person_id, pat.name, a.value, a.date_created
from person_attribute a
inner join person_attribute_type pat on pat.person_attribute_type_id = a.person_attribute_type_id
where a.voided = 0
and pat.name in ('Telephone Number', 'First Name of Mother');

update temp_patients t set t.telephone_number = (select a.value from temp_pt_attrs a where a.person_id = t.patient_id and a.att_name = 'Telephone Number'
     order by a.date_created desc, a.person_attribute_id desc limit 1);
update temp_patients t set t.mothers_first_name = (select a.value from temp_pt_attrs a where a.person_id = t.patient_id and a.att_name = 'First Name of Mother'
     order by a.date_created desc, a.person_attribute_id desc limit 1);

-- ---------------------------------------------------------------
-- 2. Lookup tables, each keyed by a primary key
-- ---------------------------------------------------------------

-- user names (once per user)
drop temporary table if exists user_names;
create temporary table user_names
(user_id   int(11) primary key,
 user_name varchar(511));
insert into user_names (user_id)
select user_id from users;

-- user names as person_name_of_user(): candidate names copied once, then picked per user in its order
drop temporary table if exists temp_pt_user_names;
create temporary table temp_pt_user_names
(
 user_id        int(11),
 person_name_id int(11),
 preferred      tinyint(1),
 date_created   datetime,
 given_name     varchar(50),
 family_name    varchar(50),
 index temp_pt_user_names_u (user_id)
);
insert into temp_pt_user_names
select u.user_id, pn.person_name_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0
where u.user_id in (select user_id from user_names);

update user_names t
set t.user_name = (select concat(n.given_name, ' ', n.family_name) from temp_pt_user_names n
                   where n.user_id = t.user_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

-- location names (once per location, as location_name())
drop temporary table if exists temp_pt_location_names;
create temporary table temp_pt_location_names
(location_id   int(11) primary key,
 location_name varchar(255));
insert into temp_pt_location_names
select location_id, name from location;

-- first / last encounter date: one grouped pass over encounter
-- (replaces two correlated subqueries per patient; voided encounters
--  are still counted, as before)
drop temporary table if exists temp_pt_enc_dates;
create temporary table temp_pt_enc_dates
(patient_id           int(11) primary key,
 first_encounter_date date,
 last_encounter_date  date);
insert into temp_pt_enc_dates
select patient_id, date(min(encounter_datetime)), date(max(encounter_datetime))
from encounter
group by patient_id;

-- last modified for telephone / mother's name attributes: one grouped pass
drop temporary table if exists temp_pt_attr_modified;
create temporary table temp_pt_attr_modified
(patient_id    int(11) primary key,
 last_modified datetime);
insert into temp_pt_attr_modified
select person_id, max(COALESCE(date_changed, date_created))
from person_attribute
where voided = 0
  and person_attribute_type_id in (@telephone, @motherName)
group by person_id;

-- health center attribute (a location reference), one row per patient.
-- If a patient has more than one, the most recent attribute wins.
drop temporary table if exists temp_pt_health_center;
create temporary table temp_pt_health_center
(patient_id    int(11) primary key,
 health_center varchar(255));
-- The health center values are copied first, so the location joins only compare health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_pt_health_center_values;
create temporary table temp_pt_health_center_values (person_attribute_id int primary key, person_id int, value varchar(255))
select person_attribute_id, person_id, value
from person_attribute
where voided = 0
  and person_attribute_type_id = @healthCenterAttr;

drop temporary table if exists temp_pt_health_center_names;
create temporary table temp_pt_health_center_names (person_attribute_id int primary key, person_id int, name varchar(255), index (person_id))
select v.person_attribute_id, v.person_id, l.name
from temp_pt_health_center_values v
inner join location l on l.location_id = v.value;

drop temporary table if exists temp_pt_health_center_latest;
create temporary table temp_pt_health_center_latest (person_id int primary key, person_attribute_id int)
select person_id, max(person_attribute_id) as person_attribute_id
from temp_pt_health_center_names
group by person_id;

insert into temp_pt_health_center
select n.person_id, n.name
from temp_pt_health_center_latest m
inner join temp_pt_health_center_names n on n.person_attribute_id = m.person_attribute_id;

-- registration obs, one row per registration encounter; civil status and occupation from the latest
-- entered obs of each (highest obs_id)
drop temporary table if exists temp_obs_collated;
create temporary table temp_obs_collated
(encounter_id               int(11) primary key,
 civil_status_obs_id        int(11),
 occupation_obs_id          int(11),
 civil_status               varchar(255),
 occupation                 varchar(255),
 last_modified_obs_datetime datetime);
insert into temp_obs_collated (encounter_id, civil_status_obs_id, occupation_obs_id, last_modified_obs_datetime)
select o.encounter_id,
       max(case when o.concept_id = @civilStatus then o.obs_id end),
       max(case when o.concept_id = @occupation  then o.obs_id end),
       max(o.date_created)
from temp_patients t
inner join obs o on o.encounter_id = t.registration_encounter_id
where o.voided = 0
group by o.encounter_id;

update temp_obs_collated c
inner join obs o on o.obs_id = c.civil_status_obs_id
set c.civil_status = concept_name(o.value_coded, @locale);

update temp_obs_collated c
inner join obs o on o.obs_id = c.occupation_obs_id
set c.occupation = concept_name(o.value_coded, @locale);

-- ---------------------------------------------------------------
-- 3. Fill in everything else in ONE update pass
-- ---------------------------------------------------------------
update temp_patients t
left join encounter e                 on e.encounter_id  = t.registration_encounter_id
left join user_names u                on u.user_id       = e.creator
left join temp_pt_location_names ln   on ln.location_id  = e.location_id
left join temp_obs_collated o         on o.encounter_id  = t.registration_encounter_id
left join temp_pt_enc_dates d         on d.patient_id    = t.patient_id
left join temp_pt_attr_modified am    on am.patient_id   = t.patient_id
left join temp_pt_health_center hc    on hc.patient_id   = t.patient_id
set t.reg_location_id                     = e.location_id,
    t.reg_location                        = ln.location_name,
    t.registration_entry_date             = e.date_created,
    t.registration_date                   = date(e.encounter_datetime),
    t.creator                             = e.creator,
    t.user_entered                        = u.user_name,
    t.last_modified_registration_datetime = e.date_changed,
    t.civil_status                        = o.civil_status,
    t.occupation                          = o.occupation,
    t.last_modified_obs_datetime          = o.last_modified_obs_datetime,
    t.first_encounter_date                = d.first_encounter_date,
    t.last_encounter_date                 = d.last_encounter_date,
    t.last_modified_attributes_datetime   = am.last_modified,
    -- health_center (and site for backwards compatibility)
    t.health_center                       = hc.health_center,
    t.site                                = hc.health_center,
    t.patient_url                         = @patient_url;

-- set last modified datetime to most recent of all the changes
-- (separate statement so it sees the values set above)
update temp_patients t set last_modified_datetime =
	greatest(ifnull(last_modified_person_datetime,last_modified_patient),
			ifnull(last_modified_name_datetime,last_modified_patient),
			ifnull(last_modified_address_datetime,last_modified_patient),
			ifnull(last_modified_attributes_datetime,last_modified_patient),
			ifnull(last_modified_obs_datetime,last_modified_patient),
			ifnull(last_modified_registration_datetime,last_modified_patient),
			last_modified_patient);

-- ---------------------------------------------------------------
-- 4. Final output 
-- ---------------------------------------------------------------
SELECT
emr_id,
hiv_emr_id,
dossier_id,
concat(@partition,"-",patient_id) patient_id,
mothers_first_name,
country,
department,
commune,
section_communale,
locality,
telephone_number,
civil_status,
occupation,
reg_location,
registration_date,
registration_entry_date,
user_entered,
first_encounter_date,
last_encounter_date,
name,
family_name,
dob,
dob_estimated,
gender,
dead,
death_date,
cause_of_death,
last_modified_datetime,
patient_uuid,
patient_url,
health_center,
site
FROM temp_patients;
