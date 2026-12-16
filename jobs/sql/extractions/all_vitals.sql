SET sql_safe_updates = 0;
set @partition = '${partitionNum}';

SET @vitals_encounter = (SELECT encounter_type_id FROM encounter_type WHERE uuid = '4fb47712-34a6-40d2-8ed3-e153abbd25b7');

DROP TEMPORARY TABLE IF EXISTS temp_vitals;
CREATE TEMPORARY TABLE temp_vitals
(
    all_vitals_id		int(11) PRIMARY KEY AUTO_INCREMENT,
	patient_id			int(11),
	emr_id          	VARCHAR(25),
    encounter_id		int(11),
    visit_id			int(11),
    visit_location		varchar(255),
    encounter_location_id	int(11),
    encounter_location	varchar(255),
    site			varchar(255),
    encounter_datetime	datetime,
    encounter_provider_id	int(11),
    encounter_provider 	VARCHAR(255),
    date_entered		datetime,
    creator				int(11),
    user_entered		varchar(255),
    height				double,
    weight				double,
    temperature			double,
    heart_rate			double,
    respiratory_rate	double,
    bp_systolic			double,
    bp_diastolic		double,
    o2_saturation		double,
    oxygen_flow_rate	double,
    muac_mm				double,
    chief_complaint		text,
    index_asc			int,
    index_desc			int
    );
   
insert into temp_vitals(patient_id, encounter_id, visit_id, encounter_datetime, date_entered, creator, encounter_location_id)   
select e.patient_id,  e.encounter_id, e.visit_id, e.encounter_datetime, e.date_created, e.creator, e.location_id  from encounter e
where e.encounter_type = @vitals_encounter
and e.voided = 0
order by e.encounter_id;

create index temp_vitals_ei on temp_vitals(encounter_id);
create index temp_vitals_pi on temp_vitals(patient_id);
create index temp_vitals_li on temp_vitals(encounter_location_id);
create index temp_vitals_ci on temp_vitals(creator);

-- emr_id
DROP TEMPORARY TABLE IF EXISTS temp_identifiers;
CREATE TEMPORARY TABLE temp_identifiers
(
patient_id						INT(11),
emr_id							VARCHAR(25)
);

INSERT INTO temp_identifiers(patient_id)
select distinct patient_id from temp_vitals;

CREATE INDEX temp_identifiers_p ON temp_identifiers (patient_id);

-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_vitals_emr_ids;
create temporary table temp_vitals_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_vitals_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_identifiers);

update temp_identifiers t set emr_id = (select i.identifier from temp_vitals_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

update temp_vitals tv 
inner join temp_identifiers ti on ti.patient_id = tv.patient_id
set tv.emr_id = ti.emr_id;

-- provider name: the encounter's first provider (lowest encounter_provider_id) (P10)
DROP TEMPORARY TABLE IF EXISTS temp_first_provider;
CREATE TEMPORARY TABLE temp_first_provider (encounter_id int primary key, encounter_provider_id int)
select ep.encounter_id, min(ep.encounter_provider_id) as encounter_provider_id
from encounter_provider ep
inner join temp_vitals t on t.encounter_id = ep.encounter_id
where ep.voided = 0
group by ep.encounter_id;

update temp_vitals tv 
inner join temp_first_provider fp on fp.encounter_id = tv.encounter_id
inner join encounter_provider ep on ep.encounter_provider_id = fp.encounter_provider_id
set tv.encounter_provider_id = ep.provider_id ;
create index temp_vitals_epi on temp_vitals(encounter_provider_id);

DROP TEMPORARY TABLE IF EXISTS temp_providers;
CREATE TEMPORARY TABLE temp_providers
(
provider_id						INT(11),
provider_name					VARCHAR(255)
);

INSERT INTO temp_providers(provider_id)
select distinct encounter_provider_id from temp_vitals ep;

CREATE INDEX temp_providers_p ON temp_providers (provider_id);

-- provider names as provider_name_from_provider_id(): non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_vitals_provider_names;
create temporary table temp_vitals_provider_names
(person_name_id int primary key, provider_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_vitals_provider_names_pick (provider_id, preferred, date_created, person_name_id))
select pn.person_name_id, p.provider_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from provider p
inner join person_name pn on pn.person_id = p.person_id
where pn.voided = 0
  and p.provider_id in (select provider_id from temp_providers);

update temp_providers t set provider_name = (select concat(n.given_name, ' ', n.family_name) from temp_vitals_provider_names n where n.provider_id = t.provider_id order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

update temp_vitals tv 
inner join temp_providers tp on tp.provider_id = tv.encounter_provider_id
set tv.encounter_provider = tp.provider_name;

-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_vitals tv
inner join locations tl on tl.location_id = tv.encounter_location_id
set tv.encounter_location = tl.location_name,
    tv.site = tl.site;

create index temp_vitals_vi on temp_vitals(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_vitals tv
inner join visit v on v.visit_id = tv.visit_id
inner join locations tl on tl.location_id = v.location_id
set tv.visit_location = tl.location_name,
    tv.site = tl.location_name;

-- user entered
DROP TEMPORARY TABLE IF EXISTS temp_creators;
CREATE TEMPORARY TABLE temp_creators
(
creator						INT(11),
user_entered				VARCHAR(255)
);

INSERT INTO temp_creators(creator)
select distinct creator from temp_vitals tv;

update temp_creators t
inner join users u on u.user_id = t.creator
set t.user_entered = ifnull(u.username, u.system_id);

CREATE INDEX temp_creators_c ON temp_creators (creator);

update temp_vitals tv 
inner join temp_creators tc on tc.creator = tv.creator
set tv.user_entered = tc.user_entered;

-- ---------------------------
set @weight =  CONCEPT_FROM_MAPPING('PIH', '5089');
set @height =  CONCEPT_FROM_MAPPING('PIH', '5090');
set @temp =  CONCEPT_FROM_MAPPING('PIH', '5088');
set @hr =  CONCEPT_FROM_MAPPING('PIH', '5087');
set @rr =  CONCEPT_FROM_MAPPING('PIH', '5242');
set @bps =  CONCEPT_FROM_MAPPING('PIH', '5085');
set @bpd =  CONCEPT_FROM_MAPPING('PIH', '5086');
set @o2 =  CONCEPT_FROM_MAPPING('PIH', '5092');
set @o2_flow =  CONCEPT_FROM_MAPPING('CIEL', '165986');
set @muac =  CONCEPT_FROM_MAPPING('PIH', '7956');
set @cc =  CONCEPT_FROM_MAPPING('PIH', '10137');

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments 
from obs o
inner join temp_vitals t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id in (
@height,
@weight,
@temp,
@hr,
@rr,
@bps,
@bpd,
@o2,
@o2_flow,
@muac,
@cc);

create index temp_obs_concept_id on temp_obs(encounter_id,concept_id);

-- keep only the latest obs (highest obs_id) of each concept in an encounter, so each update below matches one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest;
create temporary table temp_obs_latest (obs_id int primary key)
select max(obs_id) as obs_id from temp_obs group by encounter_id, concept_id;

delete o from temp_obs o
left outer join temp_obs_latest l on l.obs_id = o.obs_id
where l.obs_id is null;
   
-- weight   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id =@weight
SET weight = o.value_numeric;

-- height   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @height
SET height = o.value_numeric;

-- temp   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @temp
SET temperature = o.value_numeric;

-- hr   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @hr
SET heart_rate = o.value_numeric;

-- respiratory_rate   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @rr
SET respiratory_rate = o.value_numeric;

-- bp_systolic   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @bps 
SET bp_systolic = o.value_numeric;

-- bp_diastolic   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @bpd
SET bp_diastolic = o.value_numeric;

-- o2_saturation   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @o2
SET o2_saturation = o.value_numeric;

-- oxygen_flow_rate
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @o2_flow
SET oxygen_flow_rate = o.value_numeric;

-- muac   
UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @muac
SET muac_mm = o.value_numeric;


-- chief_complaint   

UPDATE temp_vitals t
inner join temp_obs o ON t.encounter_id = o.encounter_id
        AND o.concept_id = @cc 
SET chief_complaint = o.value_text;

-- The indexes are calculated using the ecnounter_date
/*
### index ascending
DROP TEMPORARY TABLE IF EXISTS temp_vitals_index_asc;
CREATE TEMPORARY TABLE temp_vitals_index_asc
(
    SELECT
            all_vitals_id,
    		emr_id,
            encounter_datetime,
            date_entered,
            index_asc
FROM (SELECT
            @r:= IF(@u = emr_id, @r + 1,1) index_asc,
            encounter_datetime,
            date_entered,
            all_vitals_id,
            emr_id,
            @u:= emr_id
      FROM temp_vitals,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY emr_id, encounter_datetime ASC, date_entered ASC
        ) index_ascending );

create index temp_vitals_index_asc_avi on temp_vitals_index_asc(all_vitals_id);

update temp_vitals t
inner join temp_vitals_index_asc tvia on tvia.all_vitals_id = t.all_vitals_id
set t.index_asc = tvia.index_asc;

### index descending
DROP TEMPORARY TABLE IF EXISTS temp_vitals_index_desc;
CREATE TEMPORARY TABLE temp_vitals_index_desc
(
    SELECT
            all_vitals_id,
    		emr_id,
            encounter_datetime,
            date_entered,
            index_desc
FROM (SELECT
            @r:= IF(@u = emr_id, @r + 1,1) index_desc,
            encounter_datetime,
            date_entered,
            all_vitals_id,
            emr_id,
            @u:= emr_id
      FROM temp_vitals,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY emr_id, encounter_datetime desc, date_entered desc
        ) index_descending );

create index temp_vitals_index_desc_avi on temp_vitals_index_desc(all_vitals_id);

update temp_vitals t
inner join temp_vitals_index_desc tvid on tvid.all_vitals_id = t.all_vitals_id
set t.index_desc = tvid.index_desc;
*/
select
	all_vitals_id,
	emr_id ,
	concat(@partition,'-',encounter_id),
	concat(@partition,'-',visit_id),
	visit_location,
	encounter_location,
	site,
	encounter_datetime,
	encounter_provider,
	date_entered,
	user_entered,
	height,
	weight,
	temperature,
	heart_rate,
	respiratory_rate,
	bp_systolic,
	bp_diastolic,
	o2_saturation,
	oxygen_flow_rate,
	muac_mm,
	chief_complaint,
	index_asc,
	index_desc
from temp_vitals; 
