-- set @startDate = '2000-03-28';
-- set @endDate = '2022-07-01';

CALL initialize_global_metadata();
set @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_procedure;
CREATE TEMPORARY TABLE temp_procedure
(
patient_id					INT(11),
emr_id						VARCHAR(50),
encounter_id				INT(11),
order_id					INT(11),
order_number 				VARCHAR(50),
coded_procedure				VARCHAR(255),
noncoded_procedure			VARCHAR(255),
visit_id					INT(11),
visit_location				VARCHAR(255),
site					VARCHAR(255)
);

set @codedProcedure = concept_from_mapping('PIH','10770');
set @nonCodedProcedure = concept_from_mapping('PIH','10772');

DROP TEMPORARY TABLE IF EXISTS temp_procedure_encounters;
create temporary table temp_procedure_encounters
select o.encounter_id, o.order_id , o.order_number  from orders o
where o.order_type_id = @pathologyTestOrder
and o.voided = 0
AND ((date(o.date_activated) >= @startDate) or  @startDate is null)
AND ((date(o.date_activated) <= @endDate) or @endDate is null)
;
create index temp_procedure_encounters_ei on temp_procedure_encounters(encounter_id);
create index temp_procedure_encounters_oi on temp_procedure_encounters(order_id);

-- one row per procedure obs: its own order if the obs is linked to one of the encounter's pathology orders,
-- otherwise the encounter's latest (highest order_id) pathology order
DROP TEMPORARY TABLE IF EXISTS temp_procedure_latest_order;
create temporary table temp_procedure_latest_order (encounter_id int primary key, order_id int, order_number varchar(50));
insert into temp_procedure_latest_order (encounter_id, order_id)
select encounter_id, max(order_id) from temp_procedure_encounters group by encounter_id;
update temp_procedure_latest_order l
inner join orders o on o.order_id = l.order_id
set l.order_number = o.order_number;

insert into temp_procedure (patient_id, encounter_id, order_id, order_number, coded_procedure, noncoded_procedure)
select o.person_id , o.encounter_id , coalesce(own.order_id, tpe.order_id), coalesce(own.order_number, tpe.order_number),
if(o.concept_id = @codedProcedure, concept_name(o.value_coded, @locale),null), 
if(o.concept_id = @nonCodedProcedure, o.value_text,null) 
from obs o
inner join temp_procedure_latest_order tpe on tpe.encounter_id = o.encounter_id 
left outer join temp_procedure_encounters own on own.order_id = o.order_id and own.encounter_id = o.encounter_id
where o.concept_id in (@codedProcedure,  @nonCodedProcedure)
and o.voided = 0;

create index temp_procedure_ei on temp_procedure(encounter_id);
create index temp_procedure_pi on temp_procedure(patient_id);

-- emr_id, once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_emrids(patient_id) select distinct patient_id from temp_procedure;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
drop temporary table if exists temp_emrids_candidates;
create temporary table temp_emrids_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_emrids t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type and pit.name = 'ZL EMR ID';
update temp_emrids t set emr_id = (select c.identifier from temp_emrids_candidates c where c.patient_id = t.patient_id
                           order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);
update temp_procedure t inner join temp_emrids i on i.patient_id = t.patient_id set t.emr_id = i.emr_id;

-- Sets visit_id from the encounter.
update temp_procedure t
inner join encounter e on e.encounter_id = t.encounter_id
set t.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_procedure t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

create index temp_procedure_vi on temp_procedure(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_procedure t
inner join visit v on v.visit_id = t.visit_id
inner join locations l on l.location_id = v.location_id
set t.visit_location = l.location_name,
    t.site = l.location_name;

select
emr_id,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',order_id),order_id) "order_id",
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',order_number),order_number) "order_number",
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',encounter_id),encounter_id) "encounter_id",
coded_procedure,
noncoded_procedure,
site,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
visit_location
from temp_procedure;
