SELECT encounter_type_id  INTO @enc_type_intake FROM encounter_type et WHERE uuid='a936ae01-6d10-455d-befc-b2d1828dad04';
SELECT encounter_type_id  INTO @enc_type_tp FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SET @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS oncology_diagnosis;
CREATE TEMPORARY TABLE oncology_diagnosis (
patient_id int,
emr_id varchar(50),
encounter_id int,
visit_id int,
location_id int,
visit_location varchar(255),
encounter_datetime datetime,
encounter_location varchar(100),
site varchar(255),
date_entered date,
user_entered varchar(30),
encounter_provider varchar(30),
encounter_type varchar(30),
diagnosis_order varchar(20),
diagnosis varchar(100),
obs_id int,
obs_group_id int,
creator int
);


set @c_pih_3064 = concept_from_mapping('PIH','3064');
set @c_pih_7537 = concept_from_mapping('PIH','7537');
set @enc_type_intake_name = encounter_type_name_from_id(@enc_type_intake);
set @enc_type_tp_name = encounter_type_name_from_id(@enc_type_tp);

INSERT INTO oncology_diagnosis(patient_id,encounter_id,visit_id,encounter_datetime,location_id,
							date_entered,creator,encounter_type,diagnosis,obs_id,obs_group_id)
SELECT
patient_id,
e.encounter_id,
e.visit_id,
e.encounter_datetime ,
e.location_id,
e.date_created,
e.creator,
@enc_type_intake_name,
concept_name(o.value_coded, @locale),
o.obs_id,
o.obs_group_id
FROM obs o
INNER JOIN encounter e ON o.encounter_id = e.encounter_id AND e.encounter_type = @enc_type_intake
WHERE  o.concept_id = @c_pih_3064
AND o.voided =0
AND e.voided =0
ORDER BY obs_id ASC;

INSERT INTO oncology_diagnosis(patient_id,encounter_id,visit_id,encounter_datetime,location_id,
							date_entered,creator,encounter_type,diagnosis,obs_id,obs_group_id)
SELECT
patient_id,
e.encounter_id,
e.visit_id,
e.encounter_datetime ,
e.location_id,
e.date_created,
e.creator,
@enc_type_tp_name,
concept_name(o.value_coded, @locale),
o.obs_id,
o.obs_group_id
FROM obs o
INNER JOIN encounter e ON o.encounter_id = e.encounter_id AND e.encounter_type = @enc_type_tp
WHERE  o.concept_id = @c_pih_3064
AND o.voided =0
AND e.voided =0
ORDER BY obs_id ASC;

create index oncology_diagnosis_ei on oncology_diagnosis(encounter_id);
create index oncology_diagnosis_pi on oncology_diagnosis(patient_id);
create index oncology_diagnosis_gi on oncology_diagnosis(obs_group_id);
create index oncology_diagnosis_ci on oncology_diagnosis(creator);

-- emr_id, once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_emrids(patient_id) select distinct patient_id from oncology_diagnosis;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
drop temporary table if exists temp_emrids_candidates;
create temporary table temp_emrids_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_emrids t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type and pit.name = 'ZL EMR ID';
update temp_emrids t set emr_id = (select c.identifier from temp_emrids_candidates c where c.patient_id = t.patient_id
                           order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);
update oncology_diagnosis t inner join temp_emrids i on i.patient_id = t.patient_id set t.emr_id = i.emr_id;

-- user_entered (as encounter_creator()), once per user
drop temporary table if exists temp_users;
create temporary table temp_users (creator int primary key, creator_name text);
insert into temp_users(creator) select distinct creator from oncology_diagnosis;
-- as person_name_of_user(): preferred, then latest date_created, then highest id, of the user's non-voided names
drop temporary table if exists temp_users_names;
create temporary table temp_users_names (index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
from temp_users t
inner join users u on u.user_id = t.creator
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0;
update temp_users t set creator_name = (select concat(n.given_name, ' ', n.family_name) from temp_users_names n where n.user_id = t.creator
                           order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);
update oncology_diagnosis t inner join temp_users u on u.creator = t.creator set t.user_entered = u.creator_name;

-- encounter_provider: as provider(): the first non-voided encounter_provider (by id) whose provider has a
-- non-voided name, named by that person's first non-voided name
drop temporary table if exists temp_onc_provider;
create temporary table temp_onc_provider (encounter_id int primary key, encounter_provider_id int, provider_name varchar(255));
insert into temp_onc_provider(encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from (select distinct encounter_id from oncology_diagnosis) t
inner join encounter_provider ep on ep.encounter_id = t.encounter_id and ep.voided = 0
inner join provider pv on pv.provider_id = ep.provider_id
where exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;
update temp_onc_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider) group by person_id) f on f.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = f.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);
update oncology_diagnosis t inner join temp_onc_provider p on p.encounter_id = t.encounter_id set t.encounter_provider = p.provider_name;

-- diagnosis_order (as obs_from_group_id_value_coded: latest date_created, obs_id in the group)
drop temporary table if exists temp_onc_dx_order;
create temporary table temp_onc_dx_order
select o.obs_group_id, o.obs_id, o.date_created, o.value_coded
from (select distinct obs_group_id from oncology_diagnosis where obs_group_id is not null) g
inner join obs o on o.obs_group_id = g.obs_group_id
where o.concept_id = @c_pih_7537
and o.voided = 0;
create index temp_onc_dx_order_gi on temp_onc_dx_order(obs_group_id, date_created, obs_id);
update oncology_diagnosis t set diagnosis_order = (
    select concept_name(d.value_coded, 'en') from temp_onc_dx_order d where d.obs_group_id = t.obs_group_id
    order by d.date_created desc, d.obs_id desc limit 1);

create index oncology_diagnosis_li on oncology_diagnosis(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update oncology_diagnosis t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

create index oncology_diagnosis_vi on oncology_diagnosis(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update oncology_diagnosis t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
encounter_datetime ,
encounter_location ,
site ,
date_entered ,
user_entered ,
encounter_provider ,
encounter_type,
diagnosis_order ,
diagnosis
FROM oncology_diagnosis;