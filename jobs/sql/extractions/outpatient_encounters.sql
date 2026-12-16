SET @partition = '${partitionNum}';
set sql_safe_updates = 0;
SELECT encounter_type_id INTO @adult_initial FROM encounter_type et WHERE et.uuid='27d3a180-031b-11e6-a837-0800200c9a66';
SELECT encounter_type_id INTO @adult_followup FROM encounter_type et WHERE et.uuid='27d3a181-031b-11e6-a837-0800200c9a66';
SELECT encounter_type_id INTO @peds_initial FROM encounter_type et WHERE et.uuid='5b812660-0262-11e6-a837-0800200c9a66';
SELECT encounter_type_id INTO @peds_followup FROM encounter_type et WHERE et.uuid='229e5160-031b-11e6-a837-0800200c9a66';


drop temporary table if exists temp_encounter;
create temporary table temp_encounter
(
    encounter_id         int,
    emr_id               varchar(15),
    encounter_datetime   datetime,
    patient_id           int,
    visit_id             int,
    visit_location       varchar(255),
    creator              int(11),
    user_entered         varchar(255),
    location_id 		 int,
    encounter_location   varchar(255),
    site             varchar(255),
    encounter_type 		 int,
    encounter_type_name  varchar(255),
    date_created     datetime,
    provider			varchar(255),
    voided               bit,
    index_asc 			int,
    index_desc 			int
);

insert into temp_encounter (encounter_id, encounter_datetime, encounter_type, location_id, patient_id, visit_id, creator, date_created, voided  )
select encounter_id, encounter_datetime, 
encounter_type, location_id, patient_id, visit_id, creator, date_created, voided
from encounter
where voided = 0 
and encounter_type  IN (@adult_initial, @adult_followup, @peds_initial, @peds_followup);


CREATE INDEX temp_all_encounters_encounterId ON temp_encounter (encounter_id);
CREATE INDEX temp_all_encounters_patientId ON temp_encounter (patient_id);

UPDATE temp_encounter t
INNER JOIN encounter_type et ON et.encounter_type_id = t.encounter_type
SET t.encounter_type_name = et.name;
create index temp_encounter_li on temp_encounter(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_encounter t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- user entered, looked up once per user
drop temporary table if exists temp_outpatient_users;
create temporary table temp_outpatient_users
(
 user_id   int(11) primary key,
 user_name varchar(255)
);
insert into temp_outpatient_users (user_id)
select distinct creator from temp_encounter where creator is not null;
update temp_outpatient_users set user_name = person_name_of_user(user_id);

create index temp_encounter_c on temp_encounter(creator);
UPDATE temp_encounter t
INNER JOIN temp_outpatient_users u ON u.user_id = t.creator
SET t.user_entered = u.user_name;

-- emr id, looked up once per patient
drop temporary table if exists temp_outpatient_emrids;
create temporary table temp_outpatient_emrids
(
 patient_id int(11) primary key,
 emr_id     varchar(50)
);
insert into temp_outpatient_emrids (patient_id)
select distinct patient_id from temp_encounter;
update temp_outpatient_emrids set emr_id = patient_identifier(patient_id, 'ZL EMR ID');

UPDATE temp_encounter t
INNER JOIN temp_outpatient_emrids i ON i.patient_id = t.patient_id
SET t.emr_id = i.emr_id;

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
drop temporary table if exists temp_outpatient_provider;
create temporary table temp_outpatient_provider
(
 encounter_id          int(11) primary key,
 encounter_provider_id int(11),
 provider_name         varchar(255)
);
insert into temp_outpatient_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join (select distinct encounter_id from temp_encounter) de on de.encounter_id = ep.encounter_id
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_outpatient_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) as person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider)
            group by person_id) n on n.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

UPDATE temp_encounter t
INNER JOIN temp_outpatient_provider p ON p.encounter_id = t.encounter_id
SET t.provider = p.provider_name;

create index temp_encounter_vi on temp_encounter(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_encounter t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
CONCAT(@partition, '-', encounter_id) as encounter_id,
CONCAT(@partition, '-', visit_id) as visit_id,
visit_location,
encounter_location,
site,
encounter_datetime,
date_created,
encounter_type_name AS encounter_type,
user_entered,
provider,
index_asc,
index_desc
FROM temp_encounter;