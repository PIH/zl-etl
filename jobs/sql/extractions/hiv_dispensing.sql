set @partition = '${partitionNum}';
SELECT encounter_type_id into @HIV_dispensing from encounter_type where uuid = 'cc1720c9-3e4c-4fa8-a7ec-40eeaad1958c';

drop temporary table if exists temp_HIV_dispensing;
create temporary table temp_HIV_dispensing
(
patient_id int(11),
encounter_id int(11),
visit_id int(11),
visit_location varchar(255),
dispense_date datetime,
encounter_location_id  int(11),
date_entered DATETIME,
user_entered VARCHAR(50),
dispense_site  varchar(255),
site varchar(255),
age_at_dispense_date int,
dispense_date_ascending int,
dispense_date_descending int,
dispensed_to  varchar(100),
dispensed_accompagnateur text,
current_art_treatment_line  varchar(255),
current_art_line_start_date datetime,
months_dispensed int,
is_current_mmd char(1),
next_dispense_date datetime,
arv_1_med varchar(255),
arv_1_med_short_name varchar(255),
arv_1_quantity int,
arv_2_med varchar(255),
arv_2_med_short_name varchar(255),
arv_2_quantity int,
arv_3_med varchar(255),
arv_3_med_short_name varchar(255),
arv_3_quantity int,
tms_1_med varchar(255),
tms_1_med_short_name varchar(255),
tms_1_quantity int,
inh_1_obs_group_id int(11),
inh_1_med varchar(255),
inh_1_med_short_name varchar(255),
inh_1_sequence	varchar(255),
inh_1_quantity int,
inh_2_obs_group_id int(11),
inh_2_med varchar(255),
inh_2_med_short_name varchar(255),
inh_2_sequence	varchar(255),
inh_2_quantity int,
b6_med varchar(255),
b6_med_short_name varchar(255),
b6_quantity int,
regimen_change char(1),
days_late_to_pickup int,
regimen_match char(1)
 );

 create index temp_HIV_dispensing_patient_index on temp_HIV_dispensing (patient_id);
 create index temp_HIV_dispensing_dispense_date on temp_HIV_dispensing (dispense_date);
 create index temp_HIV_dispensing_encounter_id on temp_HIV_dispensing (encounter_id);

 insert into temp_HIV_dispensing (patient_id, encounter_id, visit_id, dispense_date, date_entered, user_entered, encounter_location_id)
 select e.patient_id, e.encounter_id, e.visit_id, e.encounter_datetime, e.date_created, ifnull(u.username, u.system_id), e.location_id  from encounter e
 left outer join users u on u.user_id = e.creator
 where e.encounter_type = @HIV_dispensing and e.voided = 0;

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.value_coded_name_id ,o.comments,o.date_created, o.value_drug, o.obs_datetime  
from obs o
inner join temp_HIV_dispensing t on t.encounter_id = o.encounter_id 
where o.voided = 0
;
-- create index temp_obs_concept_id on temp_obs(concept_id);
create index temp_obs_oi on temp_obs(obs_id);
create index temp_obs_ci1 on temp_obs(encounter_id, concept_id);
create index temp_obs_ci2 on temp_obs(obs_group_id, concept_id);

-- each question's latest entered obs (highest obs_id) in each encounter and in each obs group,
-- so the UPDATEs below match one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest;
create temporary table temp_obs_latest (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs
group by encounter_id, concept_id;

DROP TEMPORARY TABLE IF EXISTS temp_obs_group_latest;
create temporary table temp_obs_group_latest (obs_group_id int, concept_id int, obs_id int, index (obs_group_id, concept_id))
select obs_group_id, concept_id, max(obs_id) as obs_id from temp_obs
where obs_group_id is not null
group by obs_group_id, concept_id;

create index temp_HIV_dispensing_li on temp_HIV_dispensing(encounter_location_id);
-- Sets dispense_site from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_HIV_dispensing t
inner join locations ls on ls.location_id = t.encounter_location_id
set t.dispense_site = ls.location_name,
    t.site = ls.site;

update temp_HIV_dispensing t
inner join person p on p.person_id = t.patient_id
set age_at_dispense_date = TIMESTAMPDIFF(YEAR, birthdate, dispense_date) ;

-- The ascending/descending indexes are calculated ordering on the dispense date
-- new temp tables are used to build them and then joined into the main temp table.
drop temporary table if exists temp_dispensing_order;
create temporary table temp_dispensing_order (index (patient_id, dispense_date, encounter_id))
select patient_id, dispense_date, encounter_id from temp_HIV_dispensing;

### index ascending
update temp_HIV_dispensing t set dispense_date_ascending =
    (select count(*) from temp_dispensing_order c
     where c.patient_id = t.patient_id
       and (c.dispense_date < t.dispense_date
            or (c.dispense_date = t.dispense_date and c.encounter_id < t.encounter_id))) + 1;

### index descending
update temp_HIV_dispensing t set dispense_date_descending =
    (select count(*) from temp_dispensing_order c
     where c.patient_id = t.patient_id
       and (c.dispense_date > t.dispense_date
            or (c.dispense_date = t.dispense_date and c.encounter_id > t.encounter_id))) + 1;

set @c_pih_12071 = concept_from_mapping('PIH','12071');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_pih_12071
inner join temp_obs o on o.obs_id = l.obs_id
set t.dispensed_to = concept_name(o.value_coded,'en');

set @c_pih_13276 = concept_from_mapping('PIH','13276');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_pih_13276
inner join temp_obs o on o.obs_id = l.obs_id
set t.dispensed_accompagnateur = value_text;

set @c_ciel_166073 = concept_from_mapping('CIEL','166073');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_ciel_166073
inner join temp_obs o on o.obs_id = l.obs_id
set t.current_art_treatment_line = concept_name(o.value_coded,'en');

set @c_ciel_5096 = concept_from_mapping('CIEL','5096');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_ciel_5096
inner join temp_obs o on o.obs_id = l.obs_id
set t.next_dispense_date = value_datetime;

set @c_pih_3102 = concept_from_mapping('PIH','3102');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_pih_3102
inner join temp_obs o on o.obs_id = l.obs_id
set t.months_dispensed = value_numeric;

update temp_HIV_dispensing
set is_current_mmd = if(months_dispensed >= 3, 'Y','N');

set @c_pih_3277 = concept_from_mapping('PIH','3277');
update temp_HIV_dispensing t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id
and l.concept_id =@c_pih_3277
inner join temp_obs o on o.obs_id = l.obs_id
set t.regimen_match = if(concept_name(o.value_coded,'en') = 'Yes',1,0);

-- to calculate the art line start date, a new temp table is created to keep track of the start date of the line
-- the results are then joined in with the main temp table
-- rows are ordered per patient by dispense_date, encounter_id. A row starts a new line when it is the patient's first,
-- or its line differs from the previous row's (a null line on either row counts as different).
-- The start date is the dispense_date of the latest such row at or before the row.
drop temporary table if exists temp_dispensing_line_order;
create temporary table temp_dispensing_line_order (index (patient_id, dispense_date, encounter_id))
select patient_id, dispense_date, encounter_id, current_art_treatment_line from temp_HIV_dispensing;

drop temporary table if exists temp_dispensing_line_change;
create temporary table temp_dispensing_line_change
select t.patient_id, t.dispense_date, t.encounter_id,
    if((select c.current_art_treatment_line from temp_dispensing_line_order c
        where c.patient_id = t.patient_id
          and (c.dispense_date < t.dispense_date
               or (c.dispense_date = t.dispense_date and c.encounter_id < t.encounter_id))
        order by c.dispense_date desc, c.encounter_id desc
        limit 1) = t.current_art_treatment_line, 0, 1) as line_change
from temp_HIV_dispensing t;

create index temp_dispensing_line_change_pcde on temp_dispensing_line_change (patient_id, line_change, dispense_date, encounter_id);

drop temporary table if exists temp_dispensing_line_start;
CREATE TEMPORARY TABLE temp_dispensing_line_start
select t.encounter_id,
    (select c.dispense_date from temp_dispensing_line_change c
     where c.patient_id = t.patient_id
       and c.line_change = 1
       and (c.dispense_date < t.dispense_date
            or (c.dispense_date = t.dispense_date and c.encounter_id <= t.encounter_id))
     order by c.dispense_date desc, c.encounter_id desc
     limit 1) as treatment_start_date
from temp_HIV_dispensing t;

create index temp_dispensing_line_start_encounter_id on temp_dispensing_line_start (encounter_id);

update temp_HIV_dispensing t
inner join temp_dispensing_line_start ts on ts.encounter_id = t.encounter_id
set t.current_art_line_start_date = ts.treatment_start_date;

DROP TEMPORARY TABLE IF EXISTS temp_obs2;
create temporary table temp_obs2 
select * from temp_obs o;

create index temp_obs2_ci1 on temp_obs2(encounter_id, value_coded);
create index temp_obs2_ci2 on temp_obs2(encounter_id, concept_id, value_coded);

-- each drug below comes from the encounter's latest group with that answer (highest obs_group_id),
-- and from that group's latest entered obs (highest obs_id) (P10)
DROP TEMPORARY TABLE IF EXISTS temp_drug_group_latest;
create temporary table temp_drug_group_latest (encounter_id int, value_coded int, obs_group_id int, index (encounter_id, value_coded))
select encounter_id, value_coded, max(obs_group_id) as obs_group_id from temp_obs2
where obs_group_id is not null
group by encounter_id, value_coded;

-- ARV#1 med and quantity
set @c_pih_3013 = concept_from_mapping('PIH','3013');
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_3013
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set arv_1_med_short_name = concept_name(o.value_coded,'en'),
    arv_1_med = d.name;

set @c_pih_3013 = concept_from_mapping('PIH','3013');
set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_3013
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set arv_1_quantity = o.value_numeric;

-- ARV#2 med and quantity
set @c_pih_2848 = concept_from_mapping('PIH','2848');
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_2848
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set arv_2_med_short_name = concept_name(o.value_coded,'en'),
    arv_2_med = d.name;

set @c_pih_2848 = concept_from_mapping('PIH','2848');
set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_2848
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set arv_2_quantity = o.value_numeric;

-- ARV#3 med and quantity
set @c_pih_13960 = concept_from_mapping('PIH','13960');
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_13960
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set arv_3_med_short_name = concept_name(o.value_coded,'en'),
    arv_3_med = d.name;

set @c_pih_13960 = concept_from_mapping('PIH','13960');
set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_13960
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set arv_3_quantity = o.value_numeric;

-- ARV#3 med and quantity
set @c_pih_766 = concept_from_mapping('PIH','766');
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_766
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set b6_med_short_name = concept_name(o.value_coded,'en'),
    b6_med = d.name;

set @c_pih_766 = concept_from_mapping('PIH','766');
set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_766
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set b6_quantity = o.value_numeric;

-- TMS med and quantity
set @c_pih_3120 = concept_from_mapping('PIH','3120');
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_3120
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set tms_1_med_short_name = concept_name(o.value_coded,'en'),
    tms_1_med = d.name;

set @c_pih_3120 = concept_from_mapping('PIH','3120');
set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_drug_group_latest g on g.encounter_id = t.encounter_id
  and g.value_coded =@c_pih_3120
inner join temp_obs_group_latest l on l.obs_group_id = g.obs_group_id
  and  l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set tms_1_quantity = o.value_numeric;

-- INH 1 and INH 2: the first and second INH obs of each encounter, found once per encounter (P4)
set @c_pih_1535 = concept_from_mapping('PIH','1535');
set @c_pih_656 = concept_from_mapping('PIH','656');
drop temporary table if exists temp_inh_obs;
create temporary table temp_inh_obs (encounter_id int primary key, inh_1_obs_id int, inh_2_obs_id int);
insert into temp_inh_obs (encounter_id, inh_1_obs_id)
select t.encounter_id,
	(select obs_id from temp_obs2 o2
	where o2.encounter_id = t.encounter_id 
	and o2.concept_id  = @c_pih_1535
	and o2.value_coded = @c_pih_656
	order by o2.obs_datetime asc, o2.obs_id asc 
	limit 1 offset 0)
from temp_HIV_dispensing t;

update temp_inh_obs i set inh_2_obs_id =
	(select obs_id from temp_obs2 o2
	where o2.encounter_id = i.encounter_id 
	and o2.concept_id  = @c_pih_1535
	and o2.value_coded = @c_pih_656
	order by o2.obs_datetime asc, o2.obs_id asc 
	limit 1 offset 1);

update temp_HIV_dispensing t
inner join temp_inh_obs i on i.encounter_id = t.encounter_id
inner join temp_obs o on o.obs_id = i.inh_1_obs_id
set t.inh_1_obs_group_id = o.obs_group_id ;
	
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_1_obs_group_id
	and l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set inh_1_med_short_name = concept_name(o.value_coded,'en'),
    inh_1_med = d.name;

set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_1_obs_group_id
	and l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set inh_1_quantity = o.value_numeric ;

set @c_pih_13786 = concept_from_mapping('PIH','13786');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_1_obs_group_id
	and l.concept_id =@c_pih_13786
inner join temp_obs o on o.obs_id = l.obs_id
set inh_1_sequence = concept_name(o.value_coded,@locale) ;

-- INH 2
update temp_HIV_dispensing t
inner join temp_inh_obs i on i.encounter_id = t.encounter_id
inner join temp_obs o on o.obs_id = i.inh_2_obs_id
set t.inh_2_obs_group_id = o.obs_group_id ;
	
set @c_ciel_1282 = concept_from_mapping('CIEL','1282');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_2_obs_group_id
	and l.concept_id =@c_ciel_1282
inner join temp_obs o on o.obs_id = l.obs_id
left outer join drug d on d.drug_id = o.value_drug
set inh_2_med_short_name = concept_name(o.value_coded,'en'),
    inh_2_med = d.name;

set @c_ciel_1443 = concept_from_mapping('CIEL','1443');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_2_obs_group_id
	and l.concept_id =@c_ciel_1443
inner join temp_obs o on o.obs_id = l.obs_id
set inh_2_quantity = o.value_numeric ;

set @c_pih_13786 = concept_from_mapping('PIH','13786');
update temp_HIV_dispensing t
inner join temp_obs_group_latest l on l.obs_group_id = t.inh_2_obs_group_id
	and l.concept_id =@c_pih_13786
inner join temp_obs o on o.obs_id = l.obs_id
set inh_2_sequence = concept_name(o.value_coded,@locale) ;


-- to calculate the days late and regimen change (whether the current regimen changed since the first one),
-- the temp table is duplicated since MYSQL does not allow joining in the table that is being updated.
drop temporary table if exists dup_HIV_dispensing;
CREATE TEMPORARY TABLE dup_HIV_dispensing SELECT * FROM temp_HIV_dispensing;

 create index dup_HIV_dispensing_patient_index on dup_HIV_dispensing (patient_id);
 create index dup_HIV_dispensing_dispense_date on dup_HIV_dispensing (dispense_date);
 create index dup_HIV_dispensing_encounter_id on dup_HIV_dispensing (encounter_id);


update temp_HIV_dispensing t
left outer join dup_HIV_dispensing d on d.patient_id=t.patient_id and d.dispense_date_ascending = 1
set t.regimen_change = if(d.arv_1_med_short_name = t.arv_1_med_short_name,0,1)  -- need to change this to FULL NAME when drugs are captured?
where t.dispense_date_descending = 1;

update temp_HIV_dispensing t
left outer join dup_HIV_dispensing d on d.patient_id=t.patient_id and d.dispense_date_descending = 2
set t.days_late_to_pickup = if(t.dispense_date>d.next_dispense_date,datediff(t.dispense_date,d.next_dispense_date),0)
where t.dispense_date_descending = 1;

create index temp_HIV_dispensing_vi on temp_HIV_dispensing(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_HIV_dispensing t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

-- emr ids once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int(11) primary key, emr_id varchar(50));
insert into temp_emrids (patient_id)
select distinct patient_id from temp_HIV_dispensing;

-- zlemr() inlined: the patients' ZL EMR IDs copied once, picked per patient
drop temporary table if exists temp_disp_identifiers;
create temporary table temp_disp_identifiers
(patient_id            int(11),
 preferred             tinyint,
 date_created          datetime,
 patient_identifier_id int(11),
 identifier            varchar(50),
 index temp_disp_identifiers_p (patient_id, preferred, date_created, patient_identifier_id));
insert into temp_disp_identifiers (patient_id, preferred, date_created, patient_identifier_id, identifier)
select i.patient_id, i.preferred, i.date_created, i.patient_identifier_id, i.identifier
from patient_identifier i
inner join patient_identifier_type it on it.patient_identifier_type_id = i.identifier_type
inner join temp_emrids e on e.patient_id = i.patient_id
where (it.name = 'ZL EMR ID' or it.uuid = 'ZL EMR ID')
  and i.voided = 0;

update temp_emrids e
set e.emr_id =
      (select i.identifier from temp_disp_identifiers i
        where i.patient_id = e.patient_id
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

# final query
Select
e.emr_id as `zlemr(t.patient_id)`,
concat(@partition,'-',t.encounter_id),
concat(@partition,'-',t.visit_id),
t.visit_location,
t.dispense_date,
t.dispense_site,
t.site,
t.date_entered,
t.user_entered,
t.age_at_dispense_date,
t.dispensed_to,
t.dispensed_accompagnateur,
t.current_art_treatment_line,
t.current_art_line_start_date,
t.months_dispensed,
t.is_current_mmd,
t.next_dispense_date,
t.arv_1_med,
t.arv_1_med_short_name,
t.arv_1_quantity,
t.arv_2_med,
t.arv_2_med_short_name,
t.arv_2_quantity,
t.arv_3_med,
t.arv_3_med_short_name,
t.arv_3_quantity,
t.tms_1_med,
t.tms_1_med_short_name,
t.tms_1_quantity,
t.inh_1_med,
t.inh_1_med_short_name,
t.inh_1_sequence,
t.inh_1_quantity,
t.inh_2_med,
t.inh_2_med_short_name,
t.inh_2_sequence,
t.inh_2_quantity,
t.b6_med,
t.b6_med_short_name,
t.b6_quantity,
t.regimen_change,
t.days_late_to_pickup,
t.regimen_match,
dispense_date_ascending,
dispense_date_descending
from temp_HIV_dispensing t
left outer join temp_emrids e on e.patient_id = t.patient_id
order by t.patient_id, t.dispense_date asc, t.encounter_id asc;
