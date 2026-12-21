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
set t.encounter_datetime = e.encounter_datetime, t.date_entered = e.date_created, t.user_entered = username(e.creator);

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

-- visit location
update temp_HIV_regimens t set visit_location = location_name(hivEncounterLocationId(encounter_id));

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
  
-- art start date
update temp_HIV_regimens 
set art_start_date = date(OrderReasonStartDate(patient_id, 'CIEL','138405'));
  
-- regimen line original
-- for the most current ART order (latest start_date, order_id) it uses the ART line from the first ART order
-- (the index_*_category columns are only filled downstream)
drop temporary table if exists dup_HIV_regimens;
CREATE TEMPORARY TABLE dup_HIV_regimens (index (patient_id)) SELECT * FROM temp_HIV_regimens where drug_category = 'ART';
drop temporary table if exists dup_HIV_regimens2;
CREATE TEMPORARY TABLE dup_HIV_regimens2 (index (patient_id)) SELECT * FROM dup_HIV_regimens;

update temp_HIV_regimens t
set t.regimen_line_original = (select d.art_treatment_line from dup_HIV_regimens d where d.patient_id = t.patient_id
  order by d.start_date, d.order_id limit 1)
where t.drug_category = 'ART'
and t.order_id = (select d2.order_id from dup_HIV_regimens2 d2 where d2.patient_id = t.patient_id
  order by d2.start_date desc, d2.order_id desc limit 1);

-- select output
select
order_id,    
previous_order_id,
zlemr(patient_id),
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
