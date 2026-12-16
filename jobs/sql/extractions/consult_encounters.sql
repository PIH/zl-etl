SET @partition = '${partitionNum}';
SET @locale = 'fr';
SET sql_safe_updates = 0;

-- ---------------------------------------------------------------
-- 0. Resolve every lookup ONCE up front
--    (functions in UPDATE/CASE/SELECT otherwise run once per row)
-- ---------------------------------------------------------------
select encounter_type_id into @consult_type_id
from encounter_type et where uuid = '92fd09b4-5335-4f7e-9f63-b2a663fd09a6';
set @consult_type_name   = encounter_type_name_from_id(@consult_type_id);
set @emr_identifier_type = 'a541af1e-105c-40bf-b345-ba1fd6a59b85';

set @trauma            = concept_from_mapping('PIH','8848');
set @trauma_type       = concept_from_mapping('PIH','8849');
set @return_visit_date = concept_from_mapping('PIH','5096');
set @disposition       = concept_from_mapping('PIH','8620');
set @location_within   = concept_from_mapping('PIH','8621');
set @location_out      = concept_from_mapping('PIH','8854');
set @adm_location      = concept_from_mapping('PIH','8622');
set @yes               = concept_from_mapping('PIH','YES');
set @no                = concept_from_mapping('PIH','NO');
set @dispo_admit       = concept_from_mapping('PIH','3799');
set @dispo_internal    = concept_from_mapping('PIH','8623');
set @dispo_external    = concept_from_mapping('PIH','8624');

-- ---------------------------------------------------------------
-- 1. Small lookup tables, each keyed by a primary key
-- ---------------------------------------------------------------

-- user names, picked once per user
drop temporary table if exists temp_consult_users;
create temporary table temp_consult_users
(
 user_id   int(11) primary key,
 user_name varchar(255)
);
insert into temp_consult_users (user_id)
select user_id from users;

-- user names as person_name_of_user(): candidate names copied once, then picked per user in its order
drop temporary table if exists temp_consult_user_names;
create temporary table temp_consult_user_names
(
 user_id        int(11),
 person_name_id int(11),
 preferred      tinyint(1),
 date_created   datetime,
 given_name     varchar(50),
 family_name    varchar(50),
 index temp_consult_user_names_u (user_id)
);
insert into temp_consult_user_names
select u.user_id, pn.person_name_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0
where u.user_id in (select user_id from temp_consult_users);

update temp_consult_users t
set t.user_name = (select concat(n.given_name, ' ', n.family_name) from temp_consult_user_names n
                   where n.user_id = t.user_id
                   order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

-- EMR ids, picked once per patient
drop temporary table if exists temp_consult_emrids;
create temporary table temp_consult_emrids
(
 patient_id int(11) primary key,
 emr_id     varchar(50)
);
insert into temp_consult_emrids (patient_id)
select p.patient_id
from (select distinct patient_id from encounter
      where voided = 0 and encounter_type = @consult_type_id) p;
set @emr_id_type_id = (select patient_identifier_type_id from patient_identifier_type
    where name = @emr_identifier_type or uuid = @emr_identifier_type order by patient_identifier_type_id limit 1);
-- candidate identifiers of the job's patients, picked per patient below in patient_identifier()'s /
-- dosid()'s own order (P6: one read of patient_identifier, then picks from an indexed temp table)
drop temporary table if exists temp_consult_ids;
create temporary table temp_consult_ids
(
 patient_identifier_id int(11) primary key,
 patient_id            int(11),
 identifier_type       int(11),
 identifier            varchar(50),
 preferred             tinyint(1),
 date_created          datetime,
 index temp_consult_ids_pt (patient_id, identifier_type)
);
insert into temp_consult_ids
select i.patient_identifier_id, i.patient_id, i.identifier_type, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join temp_consult_emrids pts on pts.patient_id = i.patient_id
where i.voided = 0
and i.identifier_type in (@emr_id_type_id);

-- as patient_identifier()
update temp_consult_emrids t set t.emr_id = (select i.identifier from temp_consult_ids i where i.patient_id = t.patient_id and i.identifier_type = @emr_id_type_id
     order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- the latest entered obs (highest obs_id) of each question per encounter
drop temporary table if exists temp_consult_obs_latest;
create temporary table temp_consult_obs_latest
(
 encounter_id int(11),
 concept_id   int(11),
 obs_id       int(11) primary key
);
insert into temp_consult_obs_latest
select o.encounter_id, o.concept_id, max(o.obs_id)
from encounter e
inner join obs o on o.encounter_id = e.encounter_id
where e.voided = 0
  and e.encounter_type = @consult_type_id
  and o.voided = 0
  and o.concept_id in (@trauma, @trauma_type, @return_visit_date, @disposition,
                       @location_within, @location_out, @adm_location)
group by o.encounter_id, o.concept_id;

-- obs values collapsed to one row per encounter
drop temporary table if exists temp_consult_obs;
create temporary table temp_consult_obs
(
 encounter_id       int(11) primary key,
 trauma_value_coded int(11),
 trauma_type        varchar(255),
 return_visit_date  datetime,
 disposition        varchar(255),
 disposition_code   int,
 location_within    varchar(255),
 location_out       varchar(255),
 adm_location       varchar(255)
);
insert into temp_consult_obs
select o.encounter_id,
       max(case when o.concept_id = @trauma            then o.value_coded end),
       max(case when o.concept_id = @trauma_type       then concept_name(o.value_coded, @locale) end),
       max(case when o.concept_id = @return_visit_date then o.value_datetime end),
       max(case when o.concept_id = @disposition       then concept_name(o.value_coded, @locale) end),
       max(case when o.concept_id = @disposition       then o.value_coded end),
       max(case when o.concept_id = @location_within   then ol.name end),
       max(case when o.concept_id = @location_out      then concept_name(o.value_coded, @locale) end),
       max(case when o.concept_id = @adm_location      then ol.name end)
from temp_consult_obs_latest l
inner join obs o on o.obs_id = l.obs_id
left join location ol on ol.location_id = o.value_text and o.concept_id in (@location_within, @adm_location)
group by o.encounter_id;

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
drop temporary table if exists temp_consult_provider;
create temporary table temp_consult_provider
(
 encounter_id          int(11) primary key,
 encounter_provider_id int(11),
 provider_name         varchar(255)
);
insert into temp_consult_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select encounter_id from encounter where voided = 0 and encounter_type = @consult_type_id) de on de.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_consult_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) as person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider)
            group by person_id) n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

-- ---------------------------------------------------------------
-- 2. Main table with explicit column types, filled in ONE pass
--    (typed table => service sees int(11) for index_asc / index_desc)
-- ---------------------------------------------------------------
drop temporary table if exists temp_consult_encs;
create temporary table temp_consult_encs
(
 encounter_id               int(11) primary key,
 emr_id                     varchar(15),
 visit_id                   int(11),
 visit_location             varchar(255),
 encounter_datetime         datetime,
 user_entered               varchar(255),
 datetime_created           datetime,
 encounter_location         varchar(255),
 site                       varchar(255),
 encounter_type             varchar(50),
 provider                   varchar(255),
 trauma                     boolean,
 trauma_type                varchar(255),
 return_visit_date          date,
 disposition                varchar(255),
 admission_location         varchar(255),
 internal_transfer_location varchar(255),
 external_transfer_location varchar(255),
 index_asc                  int(11),
 index_desc                 int(11)
);

insert into temp_consult_encs
(encounter_id, emr_id, visit_id, visit_location, encounter_datetime, user_entered,
 datetime_created, encounter_location, site, encounter_type, provider,
 trauma, trauma_type, return_visit_date, disposition,
 admission_location, internal_transfer_location, external_transfer_location)
select
 e.encounter_id,
 em.emr_id,
 e.visit_id,
 vl.location_name,
 e.encounter_datetime,
 u.user_name,
 e.date_created,
 el.location_name,
 -- site: visit's location when there is one, otherwise the
 -- Visit Location ancestor of the encounter location
 coalesce(vl.location_name, el.site),
 @consult_type_name,
 pr.provider_name,
 CASE o.trauma_value_coded
      WHEN @yes THEN 1
      WHEN @no  THEN 0
 END,
 o.trauma_type,
 o.return_visit_date,
 o.disposition,
 CASE WHEN o.disposition_code = @dispo_admit    THEN o.adm_location    END,
 CASE WHEN o.disposition_code = @dispo_internal THEN o.location_within END,
 CASE WHEN o.disposition_code = @dispo_external THEN o.location_out    END
FROM encounter e
left join temp_consult_emrids em on em.patient_id   = e.patient_id
left join temp_consult_users  u  on u.user_id       = e.creator
left join locations           el on el.location_id  = e.location_id
left join visit               v  on v.visit_id      = e.visit_id
left join locations           vl on vl.location_id  = v.location_id
left join temp_consult_obs    o  on o.encounter_id  = e.encounter_id
left join temp_consult_provider pr on pr.encounter_id = e.encounter_id
where e.voided = 0
  and e.encounter_type = @consult_type_id;

-- ---------------------------------------------------------------
-- 3. Final output
-- ---------------------------------------------------------------
SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
encounter_datetime,
user_entered,
datetime_created,
encounter_location,
site,
encounter_type,
provider,
trauma,
trauma_type,
return_visit_date,
disposition,
admission_location,
internal_transfer_location,
external_transfer_location,
index_asc,
index_desc
FROM temp_consult_encs
ORDER BY encounter_datetime desc;
