SET sql_safe_updates = 0;
set @partition = '${partitionNum}';
set @locale = 'en';
SET @hiv_intake = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'c31d306a-40c4-11e7-a919-92ebcb67fe33');
SET @hiv_followup = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'c31d3312-40c4-11e7-a919-92ebcb67fe33');

SET @initial_pmtct_encounter = ENCOUNTER_TYPE('584124b9-1f10-4757-ba09-91fc9075af92');
SET @followup_pmtct_encounter =  ENCOUNTER_TYPE('95e03e7d-9aeb-4a99-bd7a-94e8591ec2c5');

set @hiv_program = (select program_id from program WHERE uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc');

DROP TEMPORARY TABLE IF EXISTS temp_hiv_pmtct_visit;
CREATE TEMPORARY TABLE temp_hiv_pmtct_visit
(
encounter_id                         INT(11),      
visit_id                             INT(11),      
patient_id                           INT(11),      
emr_id                               VARCHAR(25),  
hiv_program_id                       INT(11),
hivemr_v1                            VARCHAR(25),  
encounter_type_id                    INT(11),      
encounter_type                       VARCHAR(255), 
date_entered                         DATETIME,     
creator                              INT(11),      
user_entered                         VARCHAR(50),  
chw                                  VARCHAR(255), 
who_stage                            VARCHAR(255), 
pregnant                             BIT,          
visit_date                           DATETIME,     
rt_in_obs_group_id                   INT(11),      
referral_transfer_in                 VARCHAR(255), 
internal_external_in                 VARCHAR(255), 
referral_transfer_location_in        VARCHAR(255), 
referred_by_womens_health_in         BIT,          
referral_transfer_pepfar_partner_in  BIT,          
rt_out_obs_group_id                  INT(11),      
referral_transfer_out                VARCHAR(255), 
internal_external_out                VARCHAR(255), 
referral_transfer_location_out       VARCHAR(255), 
referral_transfer_pepfar_partner_out BIT,          
reason_not_on_ARV                    VARCHAR(255), 
breastfeeding_status                 VARCHAR(255), 
last_breastfeeding_date              DATETIME,     
next_visit_date                      DATE,         
encounter_location_id                INT(11),
visit_location                       VARCHAR(255),
site                             VARCHAR(255),
inh_line                             VARCHAR(50),  
inh_start_date                       DATE,         
inh_end_date                         DATE,         
sexually_active_with_men             BIT,          
sexually_active_with_women           BIT,          
intravenous_drug_use                 BIT,          
blood_transfusion                    BIT,          
maternal_to_fetal_transmission       BIT,          
accidental_exposure_to_blood         BIT,          
sex_with_infected                    BIT,          
sex_with_drug_user                   BIT,          
heterosexual_sex_bisexual            BIT,          
heterosexual_sex_blood_transfusion   BIT,          
other_mode_of_transmission           BIT,          
history_of_syphilis                  BIT,          
history_of_other_sti                 BIT,          
victim_of_gbv                        BIT,          
multiple_partners                    BIT,          
without_condom                       BIT,          
anal_sex                             BIT,          
with_sex_worker                      BIT,          
other_risk_factor                    BIT,        
hiv_test_date           DATE,         
expected_delivery_date  DATE,         
tb_screening_date       DATE,         
has_provided_contact    BIT,                 
delivery                BOOLEAN,      
delivery_datetime       DATETIME,    
index_asc                            INT,          
index_desc                           INT,
index_program_asc                    INT,          
index_program_desc                   INT            
);

INSERT INTO temp_hiv_pmtct_visit(patient_id, encounter_id, visit_id, visit_date, date_entered, creator, encounter_location_id, encounter_type_id)
SELECT patient_id, encounter_id, visit_id, encounter_datetime, date_created, creator, location_id, encounter_type  FROM encounter  WHERE voided = 0 AND encounter_type IN (@hiv_intake, @hiv_followup,@initial_pmtct_encounter,@followup_pmtct_encounter)
;

CREATE INDEX temp_hiv_pmtct_visit_pid ON temp_hiv_pmtct_visit (patient_id);
CREATE INDEX temp_hiv_pmtct_visit_eid ON temp_hiv_pmtct_visit (encounter_id);

	
DELETE FROM temp_hiv_pmtct_visit 
WHERE patient_id IN (SELECT
        a.person_id
    FROM
        person_attribute a
            INNER JOIN
	        person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
	            AND a.value = 'true'
	            AND t.name = 'Test Patient');

	           
update temp_hiv_pmtct_visit t	
inner join encounter_type et on et.encounter_type_id = t.encounter_type_id  
set encounter_type = et.name ;	           
	           

DROP TEMPORARY TABLE IF EXISTS temp_identifiers;
CREATE TEMPORARY TABLE temp_identifiers
(
patient_id						INT(11),
emr_id							VARCHAR(25),
hivemr_v1						VARCHAR(25)
);

INSERT INTO temp_identifiers(patient_id)
select distinct patient_id from temp_hiv_pmtct_visit;

-- identifiers, picked as patient_identifier() and zlemr() do
drop temporary table if exists temp_identifier_rows;
create temporary table temp_identifier_rows (patient_id int, type_name varchar(50), type_uuid char(38), identifier varchar(50), preferred tinyint,
  date_created datetime, patient_identifier_id int, index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, pit.name as type_name, pit.uuid as type_uuid, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
inner join temp_identifiers t on t.patient_id = i.patient_id
where i.voided = 0
and (pit.name in ('ZL EMR ID', '139766e8-15f5-102d-96e4-000c29c2a5d7') or pit.uuid in ('ZL EMR ID', '139766e8-15f5-102d-96e4-000c29c2a5d7'));

update temp_identifiers t set hivemr_v1 = (select i.identifier from temp_identifier_rows i where i.patient_id = t.patient_id
    and (i.type_name = '139766e8-15f5-102d-96e4-000c29c2a5d7' or i.type_uuid = '139766e8-15f5-102d-96e4-000c29c2a5d7')
    order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);
update temp_identifiers t set emr_id = (select i.identifier from temp_identifier_rows i where i.patient_id = t.patient_id
    and (i.type_name = 'ZL EMR ID' or i.type_uuid = 'ZL EMR ID')
    order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

CREATE INDEX temp_identifiers_p ON temp_identifiers (patient_id);

update temp_hiv_pmtct_visit thv 
inner join temp_identifiers ti on ti.patient_id = thv.patient_id
set thv.emr_id = ti.emr_id,
	thv.hivemr_v1 = ti.hivemr_v1;

create index temp_hiv_pmtct_visit_li on temp_hiv_pmtct_visit(encounter_location_id);
-- Sets visit_location from the encounter's location as a fallback when no visit is linked.
-- Sets site as the Visit Location ancestor of the encounter location.
update temp_hiv_pmtct_visit t
inner join locations ls on ls.location_id = t.encounter_location_id
set t.visit_location = ls.location_name,
    t.site = ls.site;
update temp_hiv_pmtct_visit t
inner join users u on u.user_id = t.creator
set t.user_entered = ifnull(u.username, u.system_id);


drop temporary table if exists temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments, o.date_created  
from obs o
inner join temp_hiv_pmtct_visit t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_ci1 on temp_obs(concept_id, encounter_id);
create index temp_obs_ci2 on temp_obs(concept_id,obs_group_id);
create index temp_obs_oi on temp_obs(obs_id);

-- the latest entered obs (highest obs_id) of each concept per encounter and per obs group, so each update below
-- matches one row (P10)
drop temporary table if exists temp_obs_latest;
create temporary table temp_obs_latest
select encounter_id, concept_id, max(obs_id) obs_id from temp_obs group by encounter_id, concept_id;
create index temp_obs_latest_i on temp_obs_latest(encounter_id, concept_id);

drop temporary table if exists temp_obs_group_latest;
create temporary table temp_obs_group_latest
select obs_group_id, concept_id, max(obs_id) obs_id from temp_obs where obs_group_id is not null group by obs_group_id, concept_id;
create index temp_obs_group_latest_i on temp_obs_group_latest(obs_group_id, concept_id);

set @chw = concept_from_mapping('PIH','11631');
update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @chw
inner join obs o on o.obs_id = l.obs_id
set	chw = o.value_text;

set @who_stage = concept_from_mapping('PIH','5356');
update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @who_stage
inner join obs o on o.obs_id = l.obs_id
set	who_stage = concept_name(o.value_coded,@locale);

set @pregStatus = concept_from_mapping('PIH','PREGNANCY STATUS') ;
set @yesID =concept_from_mapping('PIH','YES');
set @noID = concept_from_mapping('PIH','NO');
update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @pregStatus
inner join obs o on o.obs_id = l.obs_id
set	pregnant =	
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

set @returnVD = concept_from_mapping('PIH','RETURN VISIT DATE');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @returnVD
inner join obs o on o.obs_id = l.obs_id
set	next_visit_date = o.value_datetime;

-- transfers, referrals IN:
set @tranRefer = concept_from_mapping('PIH','13169');
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @tranRefer
inner join obs o on o.obs_id = l.obs_id
set	rt_in_obs_group_id = o.obs_id;

set @tranReferIn = concept_from_mapping('PIH','13712');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @tranReferIn
inner join obs o on o.obs_id = l.obs_id
set	referral_transfer_in = concept_name(o.value_coded,@locale);

set @inExIn = concept_from_mapping('PIH','6401');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @inExIn
inner join obs o on o.obs_id = l.obs_id
set	internal_external_in = concept_name(o.value_coded, @locale);

set @tranReferLoc = concept_from_mapping('PIH','8621');
set @zlSite = concept_from_mapping('PIH','8855');
set @zlSite_name = concept_name(@zlSite, @locale);
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @tranReferLoc
inner join obs o on o.obs_id = l.obs_id
left outer join location lo on lo.location_id = o.value_text
set referral_transfer_location_in = lo.name
where internal_external_in = @zlSite_name;

set @exLocName = concept_from_mapping('PIH','11483');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @exLocName
inner join obs o on o.obs_id = l.obs_id
set referral_transfer_location_in = o.value_text
where internal_external_in <> @zlSite_name;

set @refWomensHealth = concept_from_mapping('PIH','13679');
update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @refWomensHealth
inner join obs o on o.obs_id = l.obs_id
set	referred_by_womens_health_in =	
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

set @pepfarSite = concept_from_mapping('PIH','13168');
update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @pepfarSite
inner join obs o on o.obs_id = l.obs_id
set referral_transfer_pepfar_partner_in =	
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

-- transfers, referrals OUT:
set @tranOtherLoc = concept_from_mapping('PIH','13170');
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @tranOtherLoc
inner join obs o on o.obs_id = l.obs_id
set rt_out_obs_group_id = o.obs_id;

set @refTranOut = concept_from_mapping('PIH','13712');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @refTranOut
inner join obs o on o.obs_id = l.obs_id
set	referral_transfer_out = concept_name(o.value_coded,	@locale);

set @inExOut = concept_from_mapping('PIH','8854');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @inExOut
inner join obs o on o.obs_id = l.obs_id
set	internal_external_out = concept_name(o.value_coded,	@locale);

set @refTranLocOut = concept_from_mapping('PIH','8621');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @refTranLocOut
inner join obs o on o.obs_id = l.obs_id
left outer join location lo on lo.location_id = o.value_text
set referral_transfer_location_out = lo.name
where
	internal_external_out = @zlSite_name;

set @exLocName = concept_from_mapping('PIH','11483');
UPDATE temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @exLocName
inner join obs o on o.obs_id = l.obs_id
set	referral_transfer_location_out = o.value_text
where
	internal_external_out <> @zlSite_name;


update temp_hiv_pmtct_visit t
inner join temp_obs_group_latest l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @pepfarSite
inner join obs o on o.obs_id = l.obs_id
set	referral_transfer_pepfar_partner_out =	
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

set @eligART = concept_from_mapping('PIH','11337');
set @refTreat = concept_from_mapping('PIH','3580');
set @treatPostponed = concept_from_mapping('PIH','7262');
set @assignART = concept_from_mapping('PIH','2222');
set @denial = concept_from_mapping('PIH','14666');
set @treatPostponed_nonmed = concept_from_mapping('PIH','14842');

-- the latest entered of these answers (P10)
UPDATE temp_hiv_pmtct_visit t 
	inner join (select encounter_id, max(obs_id) obs_id from temp_obs
	where concept_id = @eligART
	and value_coded in 
		(@refTreat,
		@treatPostponed,
		@assignART,
		@treatPostponed_nonmed,
		@denial)
	group by encounter_id) l on l.encounter_id = t.encounter_id
	inner join obs tobs on tobs.obs_id = l.obs_id
set reason_not_on_ARV = concept_name(tobs.value_coded,@locale);

set @feedPlan = concept_from_mapping('PIH','13642');
-- breastfeeding data
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @feedPlan
inner join obs o on o.obs_id = l.obs_id
set breastfeeding_status = concept_name(o.value_coded, @locale);

set @weanDate = concept_from_mapping('PIH','6889');
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @weanDate
inner join obs o on o.obs_id = l.obs_id
set last_breastfeeding_date = o.value_datetime;

-- inh
drop temporary table if exists temp_hiv_inh;
create temporary table temp_hiv_inh
(obs_group_id int, 
encounter_id int, 
inh_line varchar(50), 
inh_start_date date, 
inh_end_date date);

CREATE INDEX temp_hiv_inh_eid ON temp_hiv_inh(encounter_id);

set @isoniazid = concept_from_mapping('PIH', 'ISONIAZID');
set @prevProphConstruct = concept_from_mapping('PIH', 'PREVIOUS TREATMENT PROPHYLAXIS CONSTRUCT');
set @currProphConstruct = concept_from_mapping('PIH', 'CURRENT PROPHYLAXIS TREATMENT CONSTRUCT');

insert into temp_hiv_inh(obs_group_id, encounter_id)
select obs_group_id, encounter_id from obs o where voided = 0 and 
value_coded = @isoniazid
and o.obs_group_id in
((select obs_id from obs where voided = 0 and concept_id in (
	@prevProphConstruct,
	@currProphConstruct)
))
and encounter_id in (select encounter_id from temp_hiv_pmtct_visit);
create index temp_hiv_inh_ogi on temp_hiv_inh(obs_group_id);

drop temporary table if exists temp_hiv_inh_groups;
create temporary table temp_hiv_inh_groups (obs_group_id int primary key)
select distinct obs_group_id from temp_hiv_inh;

-- the latest entered INH line obs (highest obs_id) of each group, read once (P6)
set @inhLine = concept_from_mapping('PIH', '13786');
drop temporary table if exists temp_hiv_inh_line;
create temporary table temp_hiv_inh_line (obs_group_id int, obs_id int, index (obs_group_id))
select o.obs_group_id, max(o.obs_id) obs_id from obs o
inner join temp_hiv_inh_groups g on g.obs_group_id = o.obs_group_id
where o.voided = 0 and o.concept_id = @inhLine
group by o.obs_group_id;

update temp_hiv_inh i
inner join temp_hiv_inh_line l on l.obs_group_id = i.obs_group_id
inner join obs o on o.obs_id = l.obs_id
set i.inh_line = concept_name(o.value_coded, @locale);

set @drugStartDate = concept_from_mapping('PIH', 'HISTORICAL DRUG START DATE');
set @treatmentStartDate = concept_from_mapping('PIH', '11131');

-- the latest entered start date in the group (P10)
update temp_hiv_inh i 
inner join (select o.encounter_id, o.obs_group_id, max(o.obs_id) obs_id from obs o
inner join temp_hiv_inh_groups g on g.obs_group_id = o.obs_group_id
where o.voided = 0 and o.concept_id in (
	@drugStartDate,
	@treatmentStartDate)
group by o.encounter_id, o.obs_group_id) l on l.encounter_id = i.encounter_id and l.obs_group_id = i.obs_group_id
inner join obs o on o.obs_id = l.obs_id
set i.inh_start_date = date(value_datetime);

set @drugStopDate = concept_from_mapping('PIH', 'HISTORICAL DRUG STOP DATE');
set @treatmentStopDate = concept_from_mapping('PIH', '12748');
-- the latest entered stop date in the group (P10)
update temp_hiv_inh i join (select o.encounter_id, o.obs_group_id, max(o.obs_id) obs_id from obs o
inner join temp_hiv_inh_groups g on g.obs_group_id = o.obs_group_id
where o.voided = 0 and o.concept_id in (
@drugStopDate,
@treatmentStopDate)
group by o.encounter_id, o.obs_group_id) l on l.encounter_id = i.encounter_id and l.obs_group_id = i.obs_group_id
join obs o on o.obs_id = l.obs_id
set i.inh_end_date = date(value_datetime);

-- an encounter can have more than one isoniazid group: take the latest entered (highest obs_group_id) (P10)
drop temporary table if exists temp_hiv_inh_latest;
create temporary table temp_hiv_inh_latest
select encounter_id, max(obs_group_id) obs_group_id from temp_hiv_inh group by encounter_id;
create index temp_hiv_inh_latest_eid on temp_hiv_inh_latest(encounter_id);

update temp_hiv_pmtct_visit t  join temp_hiv_inh_latest l on l.encounter_id = t.encounter_id
join temp_hiv_inh i on i.encounter_id = l.encounter_id and i.obs_group_id = l.obs_group_id
set t.inh_line = i.inh_line,
	t.inh_start_date = i.inh_start_date,
    t.inh_end_date = i.inh_end_date;

 -- HIV RISKS
-- read from temp_obs (all obs of the encounters), which the columns after this section also need
set @hiv_risks = concept_from_mapping('PIH','11046');   

set @sexuallyActiveWithMen = concept_from_mapping('PIH','10870');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @sexuallyActiveWithMen
set t.sexually_active_with_men = if(o.obs_id is null, null,1);

set @sexually_active_with_women = concept_from_mapping('PIH','10872');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @sexually_active_with_women
set t.sexually_active_with_women = if(o.obs_id is null, null,1);

set @intravenous_drug_use = concept_from_mapping('PIH','105');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @intravenous_drug_use
set t.intravenous_drug_use = if(o.obs_id is null, null,1);

set @blood_transfusion = concept_from_mapping('PIH','1063');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @blood_transfusion
set t.blood_transfusion = if(o.obs_id is null, null,1);

set @maternal_to_fetal_transmission = concept_from_mapping('PIH','11042');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @maternal_to_fetal_transmission
set t.maternal_to_fetal_transmission = if(o.obs_id is null, null,1);

set @accidental_exposure_to_blood = concept_from_mapping('PIH','11044');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @accidental_exposure_to_blood
set t.accidental_exposure_to_blood = if(o.obs_id is null, null,1);

set @sex_with_infected = concept_from_mapping('PIH','11060');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @sex_with_infected
set t.sex_with_infected = if(o.obs_id is null, null,1);

set @sex_with_drug_user = concept_from_mapping('PIH','11534');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @sex_with_drug_user
set t.sex_with_drug_user = if(o.obs_id is null, null,1);

set @heterosexual_sex_bisexual = concept_from_mapping('PIH','13001');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @heterosexual_sex_bisexual
set t.heterosexual_sex_bisexual = if(o.obs_id is null, null,1);

set @heterosexual_sex_blood_transfusion = concept_from_mapping('PIH','13000');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @heterosexual_sex_blood_transfusion
set t.heterosexual_sex_blood_transfusion = if(o.obs_id is null, null,1);

set @other_mode_of_transmission = concept_from_mapping('PIH','5622');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @other_mode_of_transmission
set t.other_mode_of_transmission = if(o.obs_id is null, null,1);

set @other_risk_factor = concept_from_mapping('PIH','11406');
update temp_hiv_pmtct_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.concept_id = @hiv_risks and o.value_coded = @other_risk_factor
set t.other_risk_factor = if(o.obs_id is null, null,1);

-- other risk factors
set @history_of_syphilis = concept_from_mapping('PIH','11050');
set @history_of_other_sti = concept_from_mapping('PIH','11047');
set @victim_of_gbv = concept_from_mapping('PIH','11049');
set @multiple_partners = concept_from_mapping('PIH','5567');
set @without_condom = concept_from_mapping('PIH','11048');
set @anal_sex = concept_from_mapping('PIH','11051');
set @with_sex_worker = concept_from_mapping('PIH','11045');

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @history_of_syphilis
inner join obs o on o.obs_id = l.obs_id
set t.history_of_syphilis = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @history_of_other_sti
inner join obs o on o.obs_id = l.obs_id
set t.history_of_other_sti = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @victim_of_gbv
inner join obs o on o.obs_id = l.obs_id
set t.victim_of_gbv = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @multiple_partners
inner join obs o on o.obs_id = l.obs_id
set t.multiple_partners = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @without_condom
inner join obs o on o.obs_id = l.obs_id
set t.without_condom = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @anal_sex
inner join obs o on o.obs_id = l.obs_id
set t.anal_sex = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @with_sex_worker
inner join obs o on o.obs_id = l.obs_id
set t.with_sex_worker = case o.value_coded when @yesID then 1 when @noID then 0 end;


-- expected delivery date
SET @expected_delivery_date_ci = concept_from_mapping('PIH', '5596');
UPDATE  temp_hiv_pmtct_visit t SET expected_delivery_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @expected_delivery_date_ci);

-- Hiv test date
SET @hiv_test_cate_ci = concept_from_mapping('PIH', 'HIV TEST DATE');
UPDATE  temp_hiv_pmtct_visit t SET hiv_test_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @hiv_test_cate_ci);


-- contacts
SET @relationship = CONCEPT_FROM_MAPPING('PIH', '13265');
SET @first_name = CONCEPT_FROM_MAPPING('PIH', 'FIRST NAME');
SET @last_name = CONCEPT_FROM_MAPPING('PIH', 'LAST NAME');
SET @phone = CONCEPT_FROM_MAPPING('PIH', 'TELEPHONE NUMBER OF CONTACT');
UPDATE temp_hiv_pmtct_visit t SET has_provided_contact = (SELECT 1 FROM temp_obs o WHERE voided = 0 AND o.encounter_id = t.encounter_id AND 
o.concept_id IN (@relationship, @first_name, @last_name, @phone) GROUP BY o.encounter_id); 


-- tb screening date
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_tb_visits;
CREATE TEMPORARY TABLE temp_pmtct_tb_visits
(
patient_id INT(11),
encounter_id INT(11),
obs_date DATETIME,
cough_result_concept INT(11),
fever_result_concept INT(11),
weight_loss_result_concept INT(11),
tb_contact_result_concept INT(11),
lymph_pain_result_concept INT(11),
bloody_cough_result_concept INT(11),
dyspnea_result_concept INT(11),
chest_pain_result_concept INT(11),
tb_screening_date DATETIME
);

INSERT INTO temp_pmtct_tb_visits (patient_id, encounter_id)
SELECT patient_id, encounter_id FROM temp_hiv_pmtct_visit;

SET @present = CONCEPT_FROM_MAPPING('PIH','11563'); 
SET @fever_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11565');
SET @weight_loss_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11566');
SET @cough_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11567');
SET @tb_contact_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11568');
SET @lymph_pain_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '11569');
SET @bloody_cough_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '970');
SET @dyspnea_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '5960');
SET @chest_pain_result_concept_id = CONCEPT_FROM_MAPPING('PIH', '136');

create index temp_pmtct_tb_visits_ei on temp_pmtct_tb_visits(encounter_id);

-- the latest entered of these obs (P10)
UPDATE temp_pmtct_tb_visits t
INNER JOIN (SELECT encounter_id, MAX(obs_id) obs_id FROM temp_obs WHERE value_coded IN 
(
@fever_result_concept_id,
@weight_loss_result_concept_id,
@cough_result_concept_id,
@tb_contact_result_concept_id,
@lymph_pain_result_concept_id,
@bloody_cough_result_concept_id,
@dyspnea_result_concept_id,
@chest_pain_result_concept_id
)
GROUP BY encounter_id) l ON l.encounter_id = t.encounter_id
INNER JOIN obs o ON o.obs_id = l.obs_id
SET t.obs_date = o.obs_datetime;

-- the latest entered obs (highest obs_id) with each symptom as its answer; its question says whether the symptom is present
DROP TEMPORARY TABLE IF EXISTS temp_obs_latest_answer;
create temporary table temp_obs_latest_answer (encounter_id int, value_coded int, obs_id int, index (encounter_id, value_coded))
select encounter_id, value_coded, max(obs_id) as obs_id from temp_obs where value_coded is not null group by encounter_id, value_coded;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @fever_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET fever_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @weight_loss_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET weight_loss_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @cough_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET cough_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @tb_contact_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET tb_contact_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @lymph_pain_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET lymph_pain_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @bloody_cough_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET bloody_cough_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @dyspnea_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET dyspnea_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t
INNER JOIN temp_obs_latest_answer l ON l.encounter_id = t.encounter_id AND l.value_coded = @chest_pain_result_concept_id
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET chest_pain_result_concept = o.concept_id;

UPDATE temp_pmtct_tb_visits t SET tb_screening_date = IF(cough_result_concept = @present, t.obs_date,
  IF(fever_result_concept = @present, t.obs_date,
    IF(weight_loss_result_concept = @present, t.obs_date,
      IF(tb_contact_result_concept = @present, t.obs_date,
        IF(lymph_pain_result_concept = @present, t.obs_date,
          IF(bloody_cough_result_concept = @present, t.obs_date,
            IF(dyspnea_result_concept = @present, t.obs_date,
              IF(chest_pain_result_concept = @present, t.obs_date,
                NULL)))))))); 

UPDATE temp_hiv_pmtct_visit t SET tb_screening_date = (SELECT tb_screening_date FROM temp_pmtct_tb_visits tp WHERE tp.encounter_id = t.encounter_id); 

set @yes = concept_from_mapping('PIH','1065');
set @no = concept_from_mapping('PIH','1066');
set @c_pih_14990 = concept_from_mapping('PIH','14990');
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_14990
inner join obs o on o.obs_id = l.obs_id
set delivery = 
	CASE  o.value_coded
		when @yes then 1
		when @no then 0
	END;
	

set @c_pih_5599 = concept_from_mapping('PIH','5599');
UPDATE 	temp_hiv_pmtct_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @c_pih_5599
inner join obs o on o.obs_id = l.obs_id
set delivery_datetime = o.value_datetime;

-- the HIV enrollment open on the encounter date (latest enrolled), from one pass over patient_program (P6)
drop temporary table if exists temp_hiv_pmtct_visit_pp;
create temporary table temp_hiv_pmtct_visit_pp (encounter_id int, patient_program_id int, date_enrolled datetime,
  index (encounter_id, date_enrolled, patient_program_id));
insert into temp_hiv_pmtct_visit_pp (encounter_id, patient_program_id, date_enrolled)
select t.encounter_id, pp.patient_program_id, pp.date_enrolled
from temp_hiv_pmtct_visit t
inner join patient_program pp on pp.patient_id = t.patient_id and pp.program_id = @hiv_program
where date(pp.date_enrolled) <= date(t.visit_date)
and (date(pp.date_completed) >= date(t.visit_date) or pp.date_completed is null);

update temp_hiv_pmtct_visit t
set hiv_program_id = (select p.patient_program_id from temp_hiv_pmtct_visit_pp p where p.encounter_id = t.encounter_id
                      order by p.date_enrolled desc, p.patient_program_id desc limit 1);

create index temp_hiv_pmtct_visit_vi on temp_hiv_pmtct_visit(visit_id);
-- Overrides visit_location and site from the visit's location when a visit exists.
-- Uses the visit's location directly — more accurate than the ancestor walk.
update temp_hiv_pmtct_visit t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
	concat(@partition, '-', encounter_id),
	concat(@partition, '-', visit_id),
	concat(@partition, '-', hiv_program_id),
	emr_id,
	hivemr_v1,
	encounter_type,
	date_entered,
	user_entered,
	chw,
	who_stage,
	pregnant,
	referral_transfer_in,
	internal_external_in,
	referral_transfer_location_in,
	referred_by_womens_health_in,
	referral_transfer_pepfar_partner_in,
	referral_transfer_out,
	internal_external_out,
	referral_transfer_location_out,
	referral_transfer_pepfar_partner_out,
	reason_not_on_ARV,
	breastfeeding_status,
	last_breastfeeding_date,
	inh_line,
	inh_start_date,
	inh_end_date,
	DATE(visit_date),
	next_visit_date,
	visit_location,
	site,
	sexually_active_with_men,
	sexually_active_with_women,
	intravenous_drug_use,
	blood_transfusion,
	maternal_to_fetal_transmission,
	accidental_exposure_to_blood,
	sex_with_infected,
	sex_with_drug_user,
	heterosexual_sex_bisexual,
	heterosexual_sex_blood_transfusion,
	other_mode_of_transmission,
	history_of_syphilis,
	history_of_other_sti,
	victim_of_gbv,
	multiple_partners,
	without_condom,
	anal_sex,
	with_sex_worker,
	other_risk_factor,
	hiv_test_date,         
	expected_delivery_date,         
	tb_screening_date,         
	has_provided_contact,                 
	delivery,      
	delivery_datetime,
	index_asc,
	index_desc,
	index_program_asc,
	index_program_desc
FROM
	temp_hiv_pmtct_visit t;
