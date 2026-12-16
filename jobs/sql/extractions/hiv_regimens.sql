SET sql_safe_updates = 0;
set @partition = '${partitionNum}';

select concept_from_mapping('CIEL',138405) into @HIV;
select concept_from_mapping('CIEL',160538) into @pmtct;
select concept_from_mapping('CIEL',163768) into @prophylaxis;
select concept_from_mapping('CIEL',112992) into @sti;
select concept_from_mapping('CIEL',112141) into @tb;
select concept_from_mapping('PIH',14256) into @tb_prophylaxis;
select order_type_id into @drugOrder from order_type where uuid = '131168f4-15f5-102d-96e4-000c29c2a5d7';

drop temporary table if exists temp_HIV_regimens;
create temporary table temp_HIV_regimens
(
patient_id                int(11),      
order_id                  int(11),      
previous_order_id         int(11),      
encounter_id              int(11),      
order_action              varchar(50),  
encounter_datetime        datetime,     
visit_location            varchar(255), 
date_entered              DATETIME,     
user_entered              VARCHAR(50),  
obs_group_id              int(11),      
art_treatment_line        varchar(255), 
drug_id                   int(11),      
order_reason              int(11),      
drug_category             varchar(20),  
drug_short_name           varchar(255), 
drug_name                 varchar(255), 
dose                      double,
dose_unit_id              int(11),
dose_units                varchar(255),
duration                  varchar(255),
duration_unit_id          int(11),
duration_units            varchar(255),
prescribed_quantity       double,
qty_unit_id               int(11),
quantity_units            varchar(255),
route                     varchar(255),
route_id                  int(11),
frequency_id              int(11),
frequency                 varchar(255),
start_date                datetime,     
end_date                  datetime,     
end_reasons               varchar(255), 
ptme_or_prophylaxis       char(1),      
regimen_line_original     varchar(255), 
art_start_date            datetime,     
inh_primary_order_id      int(11),      
inh_completion_date       datetime,     
index_ascending_patient   int,          
index_descending_patient  int,          
index_ascending_category  int,          
index_descending_category int           
);

CREATE INDEX temp_HIV_regimens_patient_id ON temp_HIV_regimens (patient_id);
CREATE INDEX temp_HIV_regimens_drug_category ON temp_HIV_regimens (drug_category);
CREATE INDEX temp_HIV_regimens_date ON temp_HIV_regimens (start_date);
 
-- insert new orders
insert into temp_HIV_regimens (order_id, patient_id, order_action, encounter_id,drug_short_name,start_date, end_date, order_reason )
select order_id, patient_id, order_action, encounter_id, concept_name(concept_id, 'en'), date_activated, date_stopped, order_reason from orders o
where order_type_id = @drugOrder 
and order_reason in (@HIV, @pmtct, @prophylaxis, @sti, @tb, @tb_prophylaxis)
and order_action in ('NEW')
and voided = 0
;

-- insert revisions, discontinues
insert into temp_HIV_regimens (order_id, patient_id, previous_order_id,order_action, encounter_id,drug_short_name,start_date, end_date, order_reason )
select o.order_id, o.patient_id, o.previous_order_id,o.order_action, o.encounter_id, concept_name(o.concept_id, 'en'), o.date_activated, o.date_stopped, o2.order_reason from orders o
inner join orders o2 on o2.order_id = o.previous_order_id 
  and o2.order_type_id = @drugOrder 
  and o2.order_reason in (@HIV, @pmtct, @prophylaxis, @sti, @tb,@tb_prophylaxis)
  and o2.order_action in ('NEW')
  and o2.voided = 0
where o.voided = 0
;

CREATE INDEX temp_HIV_regimens_order_id ON temp_HIV_regimens (order_id);
CREATE INDEX temp_HIV_regimens_encounter_id ON temp_HIV_regimens (encounter_id);

-- update stop date for expirations
update temp_HIV_regimens t
inner join orders o on o.order_id = t.order_id and o.auto_expire_date  and o.order_action = 'NEW'
set end_date = o.auto_expire_date,
    end_reasons = 'expired'
where t.end_date is null
;
-- encounter datetime
update temp_HIV_regimens t
inner join encounter e on e.encounter_id = t.encounter_id 
left outer join users u on u.user_id = e.creator
set t.encounter_datetime = e.encounter_datetime, t.date_entered = e.date_created, t.user_entered = ifnull(u.username, u.system_id);

-- update drug info
update temp_HIV_regimens t
inner join drug_order do on do.order_id = t.order_id
set t.drug_id = do.drug_inventory_id,
	t.dose = do.dose,
	t.dose_unit_id = do.dose_units,
	t.prescribed_quantity = do.quantity,
	t.qty_unit_id = do.quantity_units,
	t.route_id = do.route,
	t.frequency_id = do.frequency,
	t.duration = do.duration,
	t.duration_unit_id = do.duration_units 
;

update temp_HIV_regimens t
inner join drug d on d.drug_id = t.drug_id 
set t.drug_name = d.name;

update temp_HIV_regimens t
set t.dose_units = concept_name(dose_unit_id, @locale);

update temp_HIV_regimens t
set t.quantity_units = concept_name(qty_unit_id, @locale);

update temp_HIV_regimens t
set t.route = concept_name(route_id, @locale);

update temp_HIV_regimens t
inner join order_frequency ofreq on ofreq.order_frequency_id = t.frequency_id
set t.frequency = concept_name(ofreq.concept_id, @locale);

update temp_HIV_regimens t
set t.duration_units = concept_name(duration_unit_id, @locale);


-- add art treatment line (the latest entered obs in the encounter)
set @c_ciel_166073 = concept_from_mapping('CIEL','166073');
update temp_HIV_regimens t
inner join (select encounter_id, max(obs_id) obs_id from obs where voided =0 and concept_id = @c_ciel_166073
  group by encounter_id) l on l.encounter_id = t.encounter_id
inner join obs o on o.obs_id = l.obs_id
set art_treatment_line = concept_name(o.value_coded,'en'); 

-- end reason for discontinues (the latest discontinue order, highest order_id)
update temp_HIV_regimens t
inner join (select previous_order_id, max(order_id) order_id from orders where voided = 0 and order_action = 'DISCONTINUE'
  group by previous_order_id) l on l.previous_order_id = t.order_id
inner join orders o on o.order_id = l.order_id
set t.end_reasons = concept_name(o.order_reason,'en')
where t.end_date is not null;

-- end reason for revisions
update temp_HIV_regimens t
inner join orders o on o.voided = 0 and o.previous_order_id = t.order_id and o.order_action = 'REVISE'
set t.end_reasons = 'Revised order'
where t.end_date is not null;

-- visit location: hivEncounterLocationId() inlined. The encounter's location, or for an encounter at the
-- unknown location, the location of the HIV program enrollment open on the encounter date (else unknown)
select location_id into @unknown_location from location l where uuid = '8d6c993e-c2cc-11de-8d13-0010c6dffd0f';
select program_id into @hiv_program from program where uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc';

drop temporary table if exists temp_regimen_enc_location;
create temporary table temp_regimen_enc_location
(encounter_id int primary key, patient_id int, encounter_date date, location_id int, patient_program_id int);
insert into temp_regimen_enc_location (encounter_id, patient_id, encounter_date, location_id)
select e.encounter_id, e.patient_id, date(e.encounter_datetime), e.location_id
from encounter e
inner join (select distinct encounter_id from temp_HIV_regimens) t on t.encounter_id = e.encounter_id;

drop temporary table if exists temp_regimen_enc_programs;
create temporary table temp_regimen_enc_programs
(encounter_id int, patient_program_id int, date_enrolled datetime, date_created datetime,
 index (encounter_id, date_enrolled, date_created, patient_program_id));
insert into temp_regimen_enc_programs (encounter_id, patient_program_id, date_enrolled, date_created)
select l.encounter_id, pp.patient_program_id, pp.date_enrolled, pp.date_created
from temp_regimen_enc_location l
inner join patient_program pp on pp.patient_id = l.patient_id
  and pp.program_id = @hiv_program
  and pp.date_enrolled <= l.encounter_date
  and (l.encounter_date <= pp.date_completed or pp.date_completed is null)
  and pp.voided = 0
where l.location_id = @unknown_location;

update temp_regimen_enc_location l
set l.patient_program_id =
    (select p.patient_program_id from temp_regimen_enc_programs p
     where p.encounter_id = l.encounter_id
     order by p.date_enrolled desc, p.date_created desc, p.patient_program_id desc limit 1)
where l.location_id = @unknown_location;

update temp_regimen_enc_location l
left outer join patient_program pp on pp.patient_program_id = l.patient_program_id
set l.location_id = ifnull(pp.location_id, @unknown_location)
where l.location_id = @unknown_location;

update temp_HIV_regimens t
inner join temp_regimen_enc_location l on l.encounter_id = t.encounter_id
inner join location loc on loc.location_id = l.location_id
set t.visit_location = loc.name;

-- drug category
update temp_HIV_regimens 
set drug_category =
  CASE order_reason
    WHEN @HIV THEN 'ART'
    WHEN @pmtct THEN 'PMTCT'
    WHEN @prophylaxis THEN 'HIV Prophylaxis'
    WHEN @sti THEN 'STI'
    WHEN @tb THEN 'TB'
    WHEN @tb_prophylaxis THEN 'TB Prophylaxis'
  END  ;

-- ptme or prophylaxis column
update temp_HIV_regimens t
set ptme_or_prophylaxis =
  CASE WHEN drug_category in ('PMTCT','HIV Prophylaxis','TB Prophylaxis') THEN '1' else '0' END;
  
-- art start date: the patient's first HIV order (OrderReasonStartDate(patient_id, 'CIEL','138405')), one grouped pass
drop temporary table if exists temp_regimen_art_start;
create temporary table temp_regimen_art_start (patient_id int primary key, art_start_date datetime);
insert into temp_regimen_art_start (patient_id, art_start_date)
select o.patient_id, min(ifnull(o.scheduled_date, o.date_activated))
from orders o
inner join (select distinct patient_id from temp_HIV_regimens) t on t.patient_id = o.patient_id
where o.order_reason = @HIV
and o.voided = 0
group by o.patient_id;

update temp_HIV_regimens t
inner join temp_regimen_art_start a on a.patient_id = t.patient_id
set t.art_start_date = date(a.art_start_date);
  
-- indexes by patient/category
-- The ascending/descending indexes are calculated ordering on start date
-- new temp tables are used to build them and then joined into the main temp table. 
/*
### index ascending
drop temporary table if exists temp_HIV_regimens_index_asc;
CREATE TEMPORARY TABLE temp_HIV_regimens_index_asc
(
    SELECT
            patient_id,
            order_id,
            drug_category,
            start_date,
            index_asc
FROM (SELECT
            @r:= IF(@u = patient_id and (@v = drug_category or drug_category is null), @r + 1,1) index_asc,
            drug_category,
            start_date,
            order_id,
            patient_id,  
            @u:= patient_id,
            @v:= drug_category
      FROM temp_HIV_regimens,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u,
                    (SELECT @v:= '') AS V
            ORDER BY patient_id, drug_category,start_date ASC, order_id ASC
        ) index_ascending_category );
        
CREATE INDEX tia_order_id ON temp_HIV_regimens_index_asc (order_id);        
update temp_HIV_regimens t
inner join temp_HIV_regimens_index_asc thia on thia.order_id = t.order_id
set index_ascending_category = thia.index_asc;
### index descending
drop temporary table if exists temp_HIV_regimens_index_desc;
CREATE TEMPORARY TABLE temp_HIV_regimens_index_desc
(
    SELECT
            patient_id,
            order_id,
            drug_category,
            start_date,
            index_desc
FROM (SELECT
            @r:= IF(@u = patient_id and (@v = drug_category or drug_category is null), @r + 1,1) index_desc,
            drug_category,
            start_date,
            order_id,
            patient_id,
            @u:= patient_id,
            @v:= drug_category
      FROM temp_HIV_regimens,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u,
                    (SELECT @v:= '') AS V
            ORDER BY patient_id, drug_category,start_date DESC, order_id DESC
        ) index_descending_category );
        
CREATE INDEX tid_order_id ON temp_HIV_regimens_index_desc (order_id);    
update temp_HIV_regimens t
inner join temp_HIV_regimens_index_desc thia on thia.order_id = t.order_id
set index_descending_category = thia.index_desc;
*/
-- indexes by patient
-- The ascending/descending indexes are calculated ordering on start date
-- new temp tables are us
/*
### index patient ascending
drop temporary table if exists temp_patient_index_asc;
CREATE TEMPORARY TABLE temp_patient_index_asc
(
    SELECT
            patient_id,
            order_id,
            start_date,
            index_asc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_asc,
            start_date,
            order_id,
            patient_id,
            @u:= patient_id
      FROM temp_HIV_regimens,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY patient_id, start_date ASC, order_id ASC
        ) index_ascending_patient );
CREATE INDEX tpia_order_id ON temp_patient_index_asc (order_id);   
update temp_HIV_regimens t
inner join temp_patient_index_asc tpia on tpia.order_id = t.order_id
set index_ascending_patient = tpia.index_asc;
-- The ascending/descending indexes are calculated ordering on the dispense date
-- new temp tables are used to build them and then joined into the main temp table. 
### index patient ascending
drop temporary table if exists temp_patient_index_desc;
CREATE TEMPORARY TABLE temp_patient_index_desc
(
    SELECT
            patient_id,
            order_id,
            start_date,
            index_desc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_desc,
            start_date,
            order_id,
            patient_id,
            @u:= patient_id
      FROM temp_HIV_regimens,
                    (SELECT @r:= 1) AS r,
                    (SELECT @u:= 0) AS u
            ORDER BY patient_id, start_date DESC, order_id DESC
        ) index_descending_patient );
CREATE INDEX tpid_order_id ON temp_patient_index_desc (order_id); 
update temp_HIV_regimens t
inner join temp_patient_index_desc tpid on tpid.order_id = t.order_id
set index_descending_patient = tpid.index_desc;
*/
-- regimen line original
-- for the most current ART order (latest start_date, then order_id) it uses the ART line of the patient's first ART
-- order (earliest start_date, then order_id). The index_*_category columns it used are only filled downstream, so
-- the first and latest orders are found here.
drop temporary table if exists temp_art_orders;
create temporary table temp_art_orders (patient_id int, start_date datetime, order_id int, art_treatment_line varchar(255),
  index (patient_id, start_date, order_id), index (order_id));
insert into temp_art_orders (patient_id, start_date, order_id, art_treatment_line)
select patient_id, start_date, order_id, art_treatment_line from temp_HIV_regimens where drug_category = 'ART';

drop temporary table if exists temp_art_first_last;
create temporary table temp_art_first_last (patient_id int primary key, first_order_id int, last_order_id int);
insert into temp_art_first_last (patient_id)
select distinct patient_id from temp_HIV_regimens where drug_category = 'ART';

update temp_art_first_last f
set f.first_order_id = (select a.order_id from temp_art_orders a where a.patient_id = f.patient_id
                        order by a.start_date asc, a.order_id asc limit 1);
update temp_art_first_last f
set f.last_order_id = (select a.order_id from temp_art_orders a where a.patient_id = f.patient_id
                       order by a.start_date desc, a.order_id desc limit 1);

update temp_HIV_regimens t
inner join temp_art_first_last f on f.last_order_id = t.order_id
inner join temp_art_orders a on a.order_id = f.first_order_id
set t.regimen_line_original = a.art_treatment_line
where t.drug_category = 'ART';

-- emr ids once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_emrids (patient_id)
select distinct patient_id from temp_HIV_regimens;

-- zlemr() inlined: the patients' ZL EMR IDs copied once, picked per patient
drop temporary table if exists temp_regimen_identifiers;
create temporary table temp_regimen_identifiers
(patient_id            int,
 preferred             tinyint,
 date_created          datetime,
 patient_identifier_id int,
 identifier            varchar(50),
 index temp_regimen_identifiers_p (patient_id, preferred, date_created, patient_identifier_id));
insert into temp_regimen_identifiers (patient_id, preferred, date_created, patient_identifier_id, identifier)
select i.patient_id, i.preferred, i.date_created, i.patient_identifier_id, i.identifier
from patient_identifier i
inner join patient_identifier_type it on it.patient_identifier_type_id = i.identifier_type
inner join temp_emrids e on e.patient_id = i.patient_id
where (it.name = 'ZL EMR ID' or it.uuid = 'ZL EMR ID')
  and i.voided = 0;

update temp_emrids e
set e.emr_id =
      (select i.identifier from temp_regimen_identifiers i
        where i.patient_id = e.patient_id
        order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- select output
select
order_id,    
previous_order_id,
(select e.emr_id from temp_emrids e where e.patient_id = temp_HIV_regimens.patient_id) as `zlemr(patient_id)`,
order_action,
concat(@partition,'-',encounter_id),
encounter_datetime,
visit_location,
date_entered,
user_entered,
drug_category,
art_treatment_line,
drug_id,
drug_short_name,
drug_name, 
dose,
dose_units,
prescribed_quantity,
quantity_units,
route,
frequency,
duration,
duration_units,
start_date,
end_date,
end_reasons,
ptme_or_prophylaxis,
regimen_line_original,
art_start_date,
inh_completion_date, 
index_ascending_category,
index_descending_category,
index_ascending_patient,
index_descending_patient
from temp_HIV_regimens
order by patient_id,  drug_category, encounter_datetime;
