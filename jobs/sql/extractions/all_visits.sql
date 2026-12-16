SET @partition = '${partitionNum}';

drop temporary table if exists temp_visits;
create temporary table temp_visits
(patient_id			int(11),
emr_id				varchar(50),
visit_id			int(11),
visit_date_started	datetime,
visit_date_stopped	datetime,
visit_date_entered	datetime,
visit_creator		int(11),
visit_user_entered	varchar(255),
visit_type_id		int(11),
visit_type			varchar(255),
checkin_encounter_id	int(11),	
visit_checkin		bit,
visit_reason		varchar(255),
location_id			int(11),
visit_location		varchar(255),
site			varchar(255),
first_visit_this_year boolean,
index_asc			int,
index_desc			int);

insert into temp_visits(patient_id, visit_id, visit_date_started, visit_date_stopped, visit_date_entered, visit_type_id, visit_creator, location_id)
select patient_id, visit_id, date_started, date_stopped, date_created, visit_type_id, creator, location_id  
from visit v 
where v.voided = 0;

create index temp_visits_vi on temp_visits(visit_id);

-- emr_id
DROP TEMPORARY TABLE IF EXISTS temp_identifiers;
CREATE TEMPORARY TABLE temp_identifiers
(
patient_id						INT(11),
emr_id							VARCHAR(25)
);

INSERT INTO temp_identifiers(patient_id)
select distinct patient_id from temp_visits;

CREATE INDEX temp_identifiers_p ON temp_identifiers (patient_id);

-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_visit_emr_ids;
create temporary table temp_visit_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_visit_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID')
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_identifiers);
update temp_identifiers t set t.emr_id = (select i.identifier from temp_visit_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

update temp_visits tv 
inner join temp_identifiers ti on ti.patient_id = tv.patient_id
set tv.emr_id = ti.emr_id;

-- visit type
update temp_visits t
inner join visit_type vt on vt.visit_type_id = t.visit_type_id
set t.visit_type = vt.name;

-- locations
update temp_visits tv
inner join locations tl on tl.location_id = tv.location_id
set tv.visit_location = tl.location_name;

-- Sets site to visit_location.
update temp_visits tv
set tv.site = tv.visit_location;

-- user entered
DROP TEMPORARY TABLE IF EXISTS temp_users;
CREATE TEMPORARY TABLE temp_users
(
creator						INT(11),
creator_name				VARCHAR(255)
);

INSERT INTO temp_users(creator)
select distinct visit_creator from temp_visits;

CREATE INDEX temp_users_c ON temp_users(creator);

-- user names as person_name_of_user(): the user's non-voided names, preferred then latest created then highest id
drop temporary table if exists temp_visit_user_names;
create temporary table temp_visit_user_names
(person_name_id int primary key, user_id int, preferred tinyint(1), date_created datetime, given_name varchar(50), family_name varchar(50),
 index temp_visit_user_names_pick (user_id, preferred, date_created, person_name_id))
select pn.person_name_id, u.user_id, pn.preferred, pn.date_created, pn.given_name, pn.family_name
from users u
inner join person_name pn on pn.person_id = u.person_id
where pn.voided = 0
  and u.user_id in (select creator from temp_users);
update temp_users t set t.creator_name = (select concat(n.given_name, ' ', n.family_name) from temp_visit_user_names n where n.user_id = t.creator order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);

update temp_visits tv 
inner join temp_users tu on tu.creator = tv.visit_creator
set tv.visit_user_entered = tu.creator_name;

-- check-in: the visit's latest non-voided check-in encounter (by date, then highest id)
select encounter_type_id into @checkin_enc_type from encounter_type where uuid = '55a0d3ea-a4d7-4e88-8f01-5aceb2d3c61b';
set @c_pih_8879 = concept_from_mapping('PIH','8879');

drop temporary table if exists temp_visit_checkins;
create temporary table temp_visit_checkins
(visit_id int(11), encounter_datetime datetime, encounter_id int(11),
 index temp_visit_checkins_pick (visit_id, encounter_datetime, encounter_id))
select e.visit_id, e.encounter_datetime, e.encounter_id
from encounter e
where e.encounter_type = @checkin_enc_type
  and e.voided = 0
  and e.visit_id is not null;

update temp_visits t set t.checkin_encounter_id = (select c.encounter_id from temp_visit_checkins c where c.visit_id = t.visit_id order by c.encounter_datetime desc, c.encounter_id desc limit 1);

create index temp_visits_ci on temp_visits(checkin_encounter_id);

-- visit reason: the check-in's coded PIH:8879 answers, as obs_value_coded_list()
drop temporary table if exists temp_visit_reasons;
create temporary table temp_visit_reasons
(encounter_id int(11) primary key,
 visit_reason text)
select o.encounter_id,
       group_concat(distinct concept_name(o.value_coded, @locale) order by concept_name(o.value_coded, @locale) separator ' | ') as visit_reason
from obs o
inner join temp_visit_checkins c on c.encounter_id = o.encounter_id
where o.concept_id = @c_pih_8879
  and o.voided = 0
group by o.encounter_id;

update temp_visits t
inner join temp_visit_reasons r on r.encounter_id = t.checkin_encounter_id
set t.visit_reason = left(r.visit_reason, 255);

drop temporary table if exists temp_visits_dates;
create temporary table temp_visits_dates
select patient_id, visit_id, visit_date_started from temp_visits;

create index temp_visits_dates_c1 on temp_visits_dates(patient_id,visit_date_started);

update temp_visits tv 
set tv.first_visit_this_year = 1
where not EXISTS 
	(select 1 from temp_visits_dates vd 
	where vd.patient_id = tv.patient_id
	and vd.visit_date_started < tv.visit_date_started
	and YEAR(vd.visit_date_started) = YEAR(tv.visit_date_started)
	and vd.visit_id <> tv.visit_id);

select 
emr_id,
CONCAT(@partition,'-',visit_id) as visit_id,
CONCAT(@partition,'-',patient_id) as patient_id,
visit_date_started,
visit_date_stopped,
visit_date_entered,
visit_user_entered,
visit_type,
if(checkin_encounter_id is null, null, 1) as visit_checkin,
visit_reason,
visit_location,
site,
first_visit_this_year,
index_asc,
index_desc
from temp_visits;
