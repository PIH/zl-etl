SET @partition = '${partitionNum}';
SET sql_safe_updates = 0;

select encounter_type_id  into @trf_type_id 
from encounter_type et where uuid='436cfe33-6b81-40ef-a455-f134a9f7e580';

select encounter_type_id  into @adm_type_id 
from encounter_type et where uuid='260566e1-c909-4d61-a96f-c1019291a09d';

select encounter_type_id  into @sort_type_id 
from encounter_type et where uuid='b6631959-2105-49dd-b154-e1249e0fbcd7';

select encounter_type_id  into @cons_type_id 
from encounter_type et where uuid='92fd09b4-5335-4f7e-9f63-b2a663fd09a6';
SELECT 'a541af1e-105c-40bf-b345-ba1fd6a59b85' INTO @emr_identifier_type;

drop temporary table if exists adt_encounters;
create temporary table adt_encounters
(
    patient_id           int,
	 emr_id               varchar(15),
    encounter_id         int,
    visit_id             int,
    visit_location       varchar(255),
    encounter_datetime           datetime,
    creator              varchar(255),
    datetime_created     datetime,
    location_id          int(11),
    encounter_location   varchar(255),
    site             varchar(255),
    provider 			 varchar(255),
    encounter_type 		 int,
    encounter_type_name  varchar(50),
    index_asc			int,
    index_desc			int
);


insert into adt_encounters (patient_id, encounter_id, visit_id, encounter_datetime, datetime_created, encounter_type, location_id)
select patient_id, encounter_id, visit_id, encounter_datetime, date_created, encounter_type, location_id
from encounter e
where e.voided = 0
AND encounter_type IN (@adm_type_id , @trf_type_id , @sort_type_id)
ORDER BY encounter_datetime desc;

create index adt_encounters_ei on adt_encounters(encounter_id);
create index adt_encounters_pi on adt_encounters(patient_id);

UPDATE adt_encounters t
INNER JOIN encounter_type et ON et.encounter_type_id = t.encounter_type
SET t.encounter_type_name = et.name;

-- user entered (encounter_creator_name()), picked once per user
drop temporary table if exists temp_adt_users;
create temporary table temp_adt_users
(
 user_id   int(11) primary key,
 user_name varchar(255)
);
insert into temp_adt_users (user_id)
select distinct e.creator
from adt_encounters t
inner join encounter e on e.encounter_id = t.encounter_id;
-- user names as person_name_of_user(): candidate names copied once, then picked per user in its order
drop temporary table if exists temp_adt_user_names;
create temporary table temp_adt_user_names
(
 user_id        int(11),
 person_name_id int(11),
 preferred      tinyint(1),
 date_created   datetime,
 given_name     varchar(50),
 family_name    varchar(50),
 index temp_adt_user_names_u (user_id)
);
insert into temp_adt_user_names
select u.user_id, pn.person_name_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0
where u.user_id in (select user_id from temp_adt_users);

update temp_adt_users t
set t.user_name = (select concat(n.given_name, ' ', n.family_name) from temp_adt_user_names n
                   where n.user_id = t.user_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

UPDATE adt_encounters t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN temp_adt_users u ON u.user_id = e.creator
SET t.creator = u.user_name;

create index adt_encounters_li on adt_encounters(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update adt_encounters t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
drop temporary table if exists temp_adt_provider;
create temporary table temp_adt_provider
(
 encounter_id          int(11) primary key,
 encounter_provider_id int(11),
 provider_name         varchar(255)
);
insert into temp_adt_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select distinct encounter_id from adt_encounters) de on de.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_adt_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) as person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider)
            group by person_id) n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

UPDATE adt_encounters t
INNER JOIN temp_adt_provider p ON p.encounter_id = t.encounter_id
SET t.provider = p.provider_name;

-- emr id, picked once per patient
drop temporary table if exists temp_adt_emrids;
create temporary table temp_adt_emrids
(
 patient_id int(11) primary key,
 emr_id     varchar(50)
);
insert into temp_adt_emrids (patient_id)
select distinct patient_id from adt_encounters;
set @emr_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where name = @emr_identifier_type or uuid = @emr_identifier_type order by patient_identifier_type_id limit 1);
-- candidate identifiers of the job's patients, picked per patient below in patient_identifier()'s /
-- dosid()'s own order (P6: one read of patient_identifier, then picks from an indexed temp table)
drop temporary table if exists temp_adt_ids;
create temporary table temp_adt_ids
(
 patient_identifier_id int(11) primary key,
 patient_id            int(11),
 identifier_type       int(11),
 identifier            varchar(50),
 preferred             tinyint(1),
 date_created          datetime,
 index temp_adt_ids_pt (patient_id, identifier_type)
);
insert into temp_adt_ids
select i.patient_identifier_id, i.patient_id, i.identifier_type, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join temp_adt_emrids pts on pts.patient_id = i.patient_id
where i.voided = 0
and i.identifier_type in (@emr_id_type_id);

-- as patient_identifier()
update temp_adt_emrids t set t.emr_id = (select i.identifier from temp_adt_ids i where i.patient_id = t.patient_id and i.identifier_type = @emr_id_type_id
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

UPDATE adt_encounters t
INNER JOIN temp_adt_emrids i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id;


create index adt_encounters_vi on adt_encounters(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update adt_encounters t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
encounter_datetime,
creator AS user_entered,
datetime_created,
encounter_type_name AS encounter_type,
encounter_location,
site,
provider,
index_asc,
index_desc
FROM adt_encounters;
