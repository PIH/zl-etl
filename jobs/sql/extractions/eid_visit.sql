set @partition = '${partitionNum}';

set @et_hiv_exposed_infant_followup = encounter_type('HIV-exposed Infant Followup');

drop temporary table if exists temp_eid_visit;
create temporary table temp_eid_visit as
select
patient_id,
cast(null as char(255)) emr_id,
encounter_id,
e.visit_id,
e.location_id,
et.name encounter_type,
date(encounter_datetime) visit_date,
cast(null as char(255)) as visit_location,
cast(null as char(255)) as site,
date(e.date_created) date_entered,
e.creator,
cast(null as char(100)) user_entered,
cast(null as date) next_visit_date
from encounter e
left outer join encounter_type et on et.encounter_type_id = e.encounter_type
where e.encounter_type = @et_hiv_exposed_infant_followup
and e.voided = 0;

create index temp_eid_visit_ei on temp_eid_visit(encounter_id);
create index temp_eid_visit_pi on temp_eid_visit(patient_id);

-- emr id, picked as zlemr() does
drop temporary table if exists temp_eid_visit_ids;
create temporary table temp_eid_visit_ids (patient_id int, identifier varchar(50), preferred tinyint, date_created datetime, patient_identifier_id int,
  index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
and i.voided = 0
and i.patient_id in (select patient_id from temp_eid_visit);

update temp_eid_visit t
set emr_id = (select i.identifier from temp_eid_visit_ids i where i.patient_id = t.patient_id
              order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- user entered: the creator's name, picked as person_name_of_user() does
drop temporary table if exists temp_eid_visit_creator_names;
create temporary table temp_eid_visit_creator_names (user_id int, person_name_id int, name varchar(255), preferred tinyint, date_created datetime,
  index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.person_name_id, concat(pn.given_name, ' ', pn.family_name) as name, pn.preferred, pn.date_created
from person_name pn
inner join users u on u.person_id = pn.person_id
where pn.voided = 0
and u.user_id in (select creator from temp_eid_visit);

update temp_eid_visit t
set user_entered = (select n.name from temp_eid_visit_creator_names n where n.user_id = t.creator
                    order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

-- next visit date, picked as obs_value_datetime() does
set @c_ciel_5096 = concept_from_mapping('CIEL','5096');
drop temporary table if exists temp_eid_visit_next;
create temporary table temp_eid_visit_next (obs_id int primary key, encounter_id int, value_datetime datetime, date_created datetime,
  index (encounter_id, date_created, obs_id))
select o.obs_id, o.encounter_id, o.value_datetime, o.date_created
from obs o
where o.voided = 0
and o.concept_id = @c_ciel_5096
and o.encounter_id in (select encounter_id from temp_eid_visit);

update temp_eid_visit t
set next_visit_date = DATE((select o.value_datetime from temp_eid_visit_next o where o.encounter_id = t.encounter_id
                            order by o.date_created desc, o.obs_id desc limit 1));

create index temp_eid_visit_li on temp_eid_visit(location_id);
-- Sets visit_location from the encounter's location as a fallback when no visit is linked.
-- Sets site as the Visit Location ancestor of the encounter location.
update temp_eid_visit t
inner join locations ls on ls.location_id = t.location_id
set t.visit_location = ls.location_name,
    t.site = ls.site;

create index temp_eid_visit_vi on temp_eid_visit(visit_id);
-- Overrides visit_location and site from the visit's location when a visit exists.
-- Uses the visit's location directly — more accurate than the ancestor walk.
update temp_eid_visit t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

/*
-- index asc
DROP TEMPORARY TABLE IF EXISTS temp_eid_enc_index_asc;
CREATE TEMPORARY TABLE temp_eid_enc_index_asc
(
    SELECT
            patient_id,
            emr_id,
            encounter_id,
            encounter_type,
            visit_date,
            visit_location,
            date_entered,
            user_entered,
            next_visit_date,
            index_asc
            FROM (SELECT@r:= IF(@u = patient_id, @r + 1,1) index_asc,
            patient_id,
            emr_id,
            encounter_id,
            encounter_type,
            visit_date,
            visit_location,
            date_entered,
            user_entered,
            next_visit_date,
            @u:= patient_id
      FROM temp_eid_visit,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, encounter_id ASC
        ) index_ascending );

-- index desc
DROP TEMPORARY TABLE IF EXISTS temp_eid_enc_index_desc;
CREATE TEMPORARY TABLE temp_eid_enc_index_desc
(
    SELECT
            patient_id,
            emr_id,
            encounter_id,
            encounter_type,
            visit_date,
            visit_location,
            date_entered,
            user_entered,
            next_visit_date,
            index_asc,
            index_desc
            FROM (SELECT@r:= IF(@u = patient_id, @r + 1,1) index_desc,
            patient_id,
            emr_id,
            encounter_id,
            encounter_type,
            visit_date,
            visit_location,
            date_entered,
            user_entered,
            next_visit_date,
            index_asc,
            @u:= patient_id
      FROM temp_eid_enc_index_asc,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, encounter_id DESC
        ) index_descending );

        */

-- final query
SELECT
    CAST(concat(@partition, '-', encounter_id) AS CHAR(25)) AS encounter_id,
    CAST(emr_id AS CHAR(25)) AS emr_id,
    CAST(encounter_type AS char(50)) AS encounter_type,
    CAST(visit_date AS date) visit_date,
    CAST(visit_location AS char(100)) visit_location,
    CAST(site AS char(255)) site,
    CAST(date_entered AS date) AS date_entered,
    CAST(user_entered AS char(255)) user_entered,
    CAST(next_visit_date AS date) next_visit_date,
    0 as index_asc,
    0 as index_desc
FROM
    temp_eid_visit
ORDER BY patient_id , encounter_id;