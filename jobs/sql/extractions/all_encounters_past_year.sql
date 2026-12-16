SET @partition = '${partitionNum}';
set sql_safe_updates = 0;
set @next_appt_date_concept_id = CONCEPT_FROM_MAPPING('PIH', 5096);

drop temporary table if exists temp_all_encounters;
create temporary table temp_all_encounters
(
    encounter_id         int,
    encounter_datetime   datetime,
    patient_id           int,
    visit_id             int,
    location_id          int,
    visit_location       varchar(255),
    creator              int(11),
    user_entered         varchar(255),
    encounter_location   varchar(255),
    site             varchar(255),
    encounter_type_name  varchar(50),
    entered_datetime     datetime,
    emr_id               varchar(15),
    next_appt_date       date,
    voided               bit
);

insert into temp_all_encounters (encounter_id)
select encounter_id from encounter
where voided = 0
AND (date(encounter_datetime) >=DATE_SUB(DATE_ADD(LAST_DAY(NOW() ), INTERVAL 1 DAY), INTERVAL 13 MONTH))
AND (date(encounter_datetime) <=date(NOW()))
;

create index temp_all_encounters_encounterId ON temp_all_encounters (encounter_id);

-- Load the encounters
update temp_all_encounters t
inner join encounter e on t.encounter_id = e.encounter_id
left outer join encounter_type et on et.encounter_type_id = e.encounter_type
set t.encounter_datetime = e.encounter_datetime,
    t.encounter_type_name = et.name,
    t.location_id = e.location_id,
    t.patient_id = e.patient_id,
    t.visit_id = e.visit_id,
    t.creator = e.creator,
    t.entered_datetime = e.date_created,
    t.voided = e.voided
;

-- user entered, once per user
drop temporary table if exists temp_users;
create temporary table temp_users (creator int(11) primary key, user_entered varchar(255));
insert into temp_users (creator)
select distinct creator from temp_all_encounters where creator is not null;
-- user names as person_name_of_user(): the user's non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_user_names;
create temporary table temp_user_names
(person_name_id int primary key, user_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_user_names_pick (user_id, preferred, date_created, person_name_id))
select pn.person_name_id, u.user_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id
where pn.voided = 0
  and u.user_id in (select creator from temp_users);

update temp_users t set t.user_entered = (select concat(n.given_name, ' ', n.family_name) from temp_user_names n where n.user_id = t.creator order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

create index temp_all_encounters_ci on temp_all_encounters(creator);
update temp_all_encounters t
inner join temp_users u on u.creator = t.creator
set t.user_entered = u.user_entered;

create index temp_all_encounters_li on temp_all_encounters(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_all_encounters t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

CREATE INDEX temp_all_encounters_patientId ON temp_all_encounters (patient_id);

-- next visit date
-- all next appt date obs loaded to temp table before looking up for each encounter
-- this avoids having to access the full obs table for each encounter
DROP TABLE IF EXISTS temp_next_appt_obs;
CREATE TEMPORARY TABLE temp_next_appt_obs
select encounter_id, max(value_datetime) "next_appt_date"
from obs
where concept_id = @next_appt_date_concept_id
  and voided = 0
group by encounter_id;

create index temp_next_appt_obs_ei on temp_next_appt_obs (encounter_id);

update temp_all_encounters te
    inner join temp_next_appt_obs tvo on tvo.encounter_id = te.encounter_id
set te.next_appt_date = tvo.next_appt_date
where te.voided = 0;

-- emr_id
-- unique patients loaded to temp table before looking up emr_id and joining back in to the temp_all_encounters table
drop temporary table if exists temp_emrids;
create temporary table temp_emrids
(
    patient_id int(11),
    emr_id     varchar(50)
);

insert into temp_emrids(patient_id)
select DISTINCT patient_id
from temp_all_encounters
;
create index temp_emrids_patient_id on temp_emrids (patient_id);

-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_emrid_candidates;
create temporary table temp_emrid_candidates
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_emrid_candidates_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_emrids);

update temp_emrids t
set t.emr_id = (select i.identifier from temp_emrid_candidates i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

update temp_all_encounters t
    inner join temp_emrids te on te.patient_id = t.patient_id
set t.emr_id = te.emr_id
;

create index temp_all_encounters_vi on temp_all_encounters(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_all_encounters t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- final query
select emr_id,
       CONCAT(@partition, '-', encounter_id) as encounter_id,
       CONCAT(@partition, '-', patient_id) as patient_id,
       CONCAT(@partition, '-', visit_id) as visit_id,
       visit_location,
       encounter_type_name,
       encounter_location,
       site,
       encounter_datetime,
       entered_datetime,
       user_entered,
       next_appt_date,
       voided
from temp_all_encounters t
ORDER BY t.patient_id, t.encounter_id;