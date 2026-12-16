SET sql_safe_updates = 0;
set @partition = '${partitionNum}';
set @locale = 'en';
SET @hiv_intake = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'c31d306a-40c4-11e7-a919-92ebcb67fe33');
SET @hiv_followup = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'c31d3312-40c4-11e7-a919-92ebcb67fe33');
set @hiv_program = (select program_id from program WHERE uuid = 'b1cb1fc1-5190-4f7a-af08-48870975dafc');

DROP TEMPORARY TABLE IF EXISTS temp_hiv_visit;
CREATE TEMPORARY TABLE temp_hiv_visit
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
rif_and_inh_start_date               DATE,
rif_and_inh_end_date                 DATE,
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
index_asc                            INT,          
index_desc                           INT,  
index_program_asc                    INT,          
index_program_desc                   INT           
);

INSERT INTO temp_hiv_visit(patient_id, encounter_id, visit_id, visit_date, date_entered, creator, encounter_location_id, encounter_type_id)
SELECT patient_id, encounter_id, visit_id, encounter_datetime, date_created, creator, location_id, encounter_type  FROM encounter  WHERE voided = 0 AND encounter_type IN (@hiv_intake, @hiv_followup)
;

CREATE INDEX temp_hiv_visit_pid ON temp_hiv_visit (patient_id);
CREATE INDEX temp_hiv_visit_eid ON temp_hiv_visit (encounter_id);
	
DELETE FROM temp_hiv_visit 
WHERE patient_id IN (SELECT
        a.person_id
    FROM
        person_attribute a
            INNER JOIN
	        person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
	            AND a.value = 'true'
	            AND t.name = 'Test Patient');

	           
update temp_hiv_visit t	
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
select distinct patient_id from temp_hiv_visit;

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

update temp_hiv_visit thv 
inner join temp_identifiers ti on ti.patient_id = thv.patient_id
set thv.emr_id = ti.emr_id,
	thv.hivemr_v1 = ti.hivemr_v1;

create index temp_hiv_visit_li on temp_hiv_visit(encounter_location_id);
-- Sets visit_location from the encounter's location as a fallback when no visit is linked.
-- Sets site as the Visit Location ancestor of the encounter location.
update temp_hiv_visit t
inner join locations ls on ls.location_id = t.encounter_location_id
set t.visit_location = ls.location_name,
    t.site = ls.site;
update temp_hiv_visit t
inner join users u on u.user_id = t.creator
set t.user_entered = ifnull(u.username, u.system_id);


drop temporary table if exists temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments, o.date_created  
from obs o
inner join temp_hiv_visit t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_ci1 on temp_obs(concept_id, encounter_id);
create index temp_obs_ci2 on temp_obs(concept_id,obs_group_id);
create index temp_obs_oi on temp_obs(obs_id);

-- latest entered obs (highest obs_id) per encounter and concept, and per obs group and concept,
-- so each update below reads one obs
drop temporary table if exists temp_obs_latest;
create temporary table temp_obs_latest
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs where voided = 0 group by encounter_id, concept_id;
create index temp_obs_latest_ci on temp_obs_latest(concept_id, encounter_id);

drop temporary table if exists temp_obs_latest_group;
create temporary table temp_obs_latest_group
select obs_group_id, concept_id, max(obs_id) as obs_id from temp_obs where voided = 0 and obs_group_id is not null group by obs_group_id, concept_id;
create index temp_obs_latest_group_ci on temp_obs_latest_group(concept_id, obs_group_id);

set @chw = concept_from_mapping('PIH','11631');
update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @chw
inner join temp_obs o on o.obs_id = l.obs_id
set	chw = o.value_text;

set @who_stage = concept_from_mapping('PIH','5356');
update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @who_stage
inner join temp_obs o on o.obs_id = l.obs_id
set	who_stage = concept_name(o.value_coded,@locale);

set @pregStatus = concept_from_mapping('PIH','PREGNANCY STATUS') ;
set @yesID =concept_from_mapping('PIH','YES');
set @noID = concept_from_mapping('PIH','NO');
update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @pregStatus
inner join temp_obs o on o.obs_id = l.obs_id
set	pregnant =
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

set @returnVD = concept_from_mapping('PIH','RETURN VISIT DATE');
UPDATE temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @returnVD
inner join temp_obs o on o.obs_id = l.obs_id
set	next_visit_date = o.value_datetime;

-- transfers, referrals IN:
set @tranRefer = concept_from_mapping('PIH','13169');
UPDATE 	temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @tranRefer
set	rt_in_obs_group_id = l.obs_id;

set @tranReferIn = concept_from_mapping('PIH','13712');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @tranReferIn
inner join temp_obs o on o.obs_id = l.obs_id
set	referral_transfer_in = concept_name(o.value_coded,@locale);

set @inExIn = concept_from_mapping('PIH','6401');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @inExIn
inner join temp_obs o on o.obs_id = l.obs_id
set	internal_external_in = concept_name(o.value_coded, @locale);

set @tranReferLoc = concept_from_mapping('PIH','8621');
set @zlSite = concept_from_mapping('PIH','8855');
set @zlSite_name = concept_name(@zlSite, @locale);
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @tranReferLoc
inner join temp_obs o on o.obs_id = l.obs_id
left outer join location lo on lo.location_id = o.value_text
set referral_transfer_location_in = lo.name
where internal_external_in = @zlSite_name;

set @exLocName = concept_from_mapping('PIH','11483');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_in_obs_group_id and l.concept_id = @exLocName
inner join temp_obs o on o.obs_id = l.obs_id
set referral_transfer_location_in = o.value_text
where internal_external_in <> @zlSite_name;

set @refWomensHealth = concept_from_mapping('PIH','13679');
update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @refWomensHealth
inner join temp_obs o on o.obs_id = l.obs_id
set	referred_by_womens_health_in =
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

set @pepfarSite = concept_from_mapping('PIH','13168');
update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @pepfarSite
inner join temp_obs o on o.obs_id = l.obs_id
set referral_transfer_pepfar_partner_in =
	 CASE o.value_coded
		WHEN @yesID then 1
		WHEN @noID then 0
	END;

-- transfers, referrals OUT:
set @tranOtherLoc = concept_from_mapping('PIH','13170');
UPDATE 	temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @tranOtherLoc
set rt_out_obs_group_id = l.obs_id;

set @refTranOut = concept_from_mapping('PIH','13712');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @refTranOut
inner join temp_obs o on o.obs_id = l.obs_id
set	referral_transfer_out = concept_name(o.value_coded,	@locale);

set @inExOut = concept_from_mapping('PIH','8854');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @inExOut
inner join temp_obs o on o.obs_id = l.obs_id
set	internal_external_out = concept_name(o.value_coded,	@locale);

set @refTranLocOut = concept_from_mapping('PIH','8621');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_out_obs_group_id	and l.concept_id = @refTranLocOut
inner join temp_obs o on o.obs_id = l.obs_id
left outer join location lo on lo.location_id = o.value_text
set referral_transfer_location_out = lo.name
where
	internal_external_out = @zlSite_name;

set @exLocName = concept_from_mapping('PIH','11483');
UPDATE temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @exLocName
inner join temp_obs o on o.obs_id = l.obs_id
set	referral_transfer_location_out = o.value_text
where
	internal_external_out <> @zlSite_name;


update temp_hiv_visit t
inner join temp_obs_latest_group l on l.obs_group_id = t.rt_out_obs_group_id and l.concept_id = @pepfarSite
inner join temp_obs o on o.obs_id = l.obs_id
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

-- latest entered obs (highest obs_id) among the answers below
drop temporary table if exists temp_reason_not_on_arv;
create temporary table temp_reason_not_on_arv
select encounter_id, max(obs_id) as obs_id from temp_obs
where concept_id = @eligART
	and value_coded in
		(@refTreat,
		@treatPostponed,
		@assignART,
		@treatPostponed_nonmed,
		@denial)
group by encounter_id;
create index temp_reason_not_on_arv_ei on temp_reason_not_on_arv(encounter_id);

UPDATE temp_hiv_visit t
	inner join temp_reason_not_on_arv l on l.encounter_id = t.encounter_id
	inner join temp_obs tobs on tobs.obs_id = l.obs_id
set reason_not_on_ARV = concept_name(tobs.value_coded,@locale);

set @feedPlan = concept_from_mapping('PIH','13642');
-- breastfeeding data
UPDATE 	temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @feedPlan
inner join temp_obs o on o.obs_id = l.obs_id
set breastfeeding_status = concept_name(o.value_coded, @locale);

set @weanDate = concept_from_mapping('PIH','6889');
UPDATE 	temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @weanDate
inner join temp_obs o on o.obs_id = l.obs_id
set last_breastfeeding_date = o.value_datetime;

-- inh
drop temporary table if exists temp_hiv_inh;
create temporary table temp_hiv_inh
(obs_group_id int, 
encounter_id int, 
drug int,
inh_line varchar(50), 
inh_start_date date, 
inh_end_date date);

CREATE INDEX temp_hiv_inh_eid ON temp_hiv_inh(encounter_id);

set @isoniazid = concept_from_mapping('PIH', 'ISONIAZID');
set @rif_inh = concept_from_mapping('PIH','20468');
set @prevProphConstruct = concept_from_mapping('PIH', 'PREVIOUS TREATMENT PROPHYLAXIS CONSTRUCT');
set @currProphConstruct = concept_from_mapping('PIH', 'CURRENT PROPHYLAXIS TREATMENT CONSTRUCT');

insert into temp_hiv_inh(obs_group_id, encounter_id, drug)
select obs_group_id, encounter_id, value_coded from obs o where voided = 0 and 
value_coded in (@isoniazid, @rif_inh)
and o.obs_group_id in
((select obs_id from obs where voided = 0 and concept_id in (
	@prevProphConstruct,
	@currProphConstruct)
))
and encounter_id in (select encounter_id from temp_hiv_visit);
create index temp_hiv_inh_ogi on temp_hiv_inh(obs_group_id);

-- the latest entered INH line obs (highest obs_id) of each group, read once (P6)
set @inhLine = concept_from_mapping('PIH', '13786');
drop temporary table if exists temp_hiv_inh_groups;
create temporary table temp_hiv_inh_groups (obs_group_id int primary key)
select distinct obs_group_id from temp_hiv_inh;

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

-- latest entered start date obs (highest obs_id) per obs group
drop temporary table if exists temp_hiv_inh_date;
create temporary table temp_hiv_inh_date
select i.obs_group_id, max(o.obs_id) as obs_id
from temp_hiv_inh i
inner join obs o on i.encounter_id = o.encounter_id and o.obs_group_id = i.obs_group_id and o.voided = 0
and concept_id in (
	@drugStartDate,
	@treatmentStartDate)
group by i.obs_group_id;
create index temp_hiv_inh_date_ogi on temp_hiv_inh_date(obs_group_id);

update temp_hiv_inh i
inner join temp_hiv_inh_date l on l.obs_group_id = i.obs_group_id
inner join obs o on o.obs_id = l.obs_id
set i.inh_start_date = date(value_datetime);

set @drugStopDate = concept_from_mapping('PIH', 'HISTORICAL DRUG STOP DATE');
set @treatmentStopDate = concept_from_mapping('PIH', '12748');
-- latest entered stop date obs (highest obs_id) per obs group
drop temporary table if exists temp_hiv_inh_date;
create temporary table temp_hiv_inh_date
select i.obs_group_id, max(o.obs_id) as obs_id
from temp_hiv_inh i
join obs o on i.encounter_id = o.encounter_id and o.obs_group_id = i.obs_group_id and o.voided = 0 and concept_id in (
@drugStopDate,
@treatmentStopDate)
group by i.obs_group_id;
create index temp_hiv_inh_date_ogi on temp_hiv_inh_date(obs_group_id);

update temp_hiv_inh i join temp_hiv_inh_date l on l.obs_group_id = i.obs_group_id
join obs o on o.obs_id = l.obs_id
set i.inh_end_date = date(value_datetime);

-- latest entered prophylaxis group (highest obs_group_id) per encounter and drug
drop temporary table if exists temp_hiv_inh_latest;
create temporary table temp_hiv_inh_latest
select encounter_id, drug, max(obs_group_id) as obs_group_id from temp_hiv_inh group by encounter_id, drug;
create index temp_hiv_inh_latest_ei on temp_hiv_inh_latest(encounter_id, drug);

update temp_hiv_visit t inner join temp_hiv_inh_latest l on t.encounter_id = l.encounter_id
and l.drug = @isoniazid
inner join temp_hiv_inh i on i.obs_group_id = l.obs_group_id and i.drug = l.drug
set t.inh_line = i.inh_line,
	t.inh_start_date = i.inh_start_date,
    t.inh_end_date = i.inh_end_date;

update temp_hiv_visit t inner join temp_hiv_inh_latest l on t.encounter_id = l.encounter_id
and l.drug = @rif_inh
inner join temp_hiv_inh i on i.obs_group_id = l.obs_group_id and i.drug = l.drug
set t.rif_and_inh_start_date = i.inh_start_date,
    t.rif_and_inh_end_date = i.inh_end_date;

 -- HIV RISKS
set @hiv_risks = concept_from_mapping('PIH','11046');   
drop temporary table if exists temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.date_created  
from obs o
inner join temp_hiv_visit t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id = @hiv_risks;

create index temp_obs_ci1 on temp_obs(encounter_id,concept_id,value_coded);

set @sexuallyActiveWithMen = concept_from_mapping('PIH','10870');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @sexuallyActiveWithMen
set t.sexually_active_with_men = if(o.obs_id is null, null,1);

set @sexually_active_with_women = concept_from_mapping('PIH','10872');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @sexually_active_with_women
set t.sexually_active_with_women = if(o.obs_id is null, null,1);

set @intravenous_drug_use = concept_from_mapping('PIH','105');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @intravenous_drug_use
set t.intravenous_drug_use = if(o.obs_id is null, null,1);

set @blood_transfusion = concept_from_mapping('PIH','1063');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @blood_transfusion
set t.blood_transfusion = if(o.obs_id is null, null,1);

set @maternal_to_fetal_transmission = concept_from_mapping('PIH','11042');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @maternal_to_fetal_transmission
set t.maternal_to_fetal_transmission = if(o.obs_id is null, null,1);

set @accidental_exposure_to_blood = concept_from_mapping('PIH','11044');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @accidental_exposure_to_blood
set t.accidental_exposure_to_blood = if(o.obs_id is null, null,1);

set @sex_with_infected = concept_from_mapping('PIH','11060');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @sex_with_infected
set t.sex_with_infected = if(o.obs_id is null, null,1);

set @sex_with_drug_user = concept_from_mapping('PIH','11534');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @sex_with_drug_user
set t.sex_with_drug_user = if(o.obs_id is null, null,1);

set @heterosexual_sex_bisexual = concept_from_mapping('PIH','13001');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @heterosexual_sex_bisexual
set t.heterosexual_sex_bisexual = if(o.obs_id is null, null,1);

set @heterosexual_sex_blood_transfusion = concept_from_mapping('PIH','13000');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @heterosexual_sex_blood_transfusion
set t.heterosexual_sex_blood_transfusion = if(o.obs_id is null, null,1);

set @other_mode_of_transmission = concept_from_mapping('PIH','5622');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @other_mode_of_transmission
set t.other_mode_of_transmission = if(o.obs_id is null, null,1);

set @other_risk_factor = concept_from_mapping('PIH','11406');
update temp_hiv_visit t
inner join temp_obs o on o.encounter_id = t.encounter_id and o.value_coded = @other_risk_factor
set t.other_risk_factor = if(o.obs_id is null, null,1);

-- other risk factors
set @history_of_syphilis = concept_from_mapping('PIH','11050');
set @history_of_other_sti = concept_from_mapping('PIH','11047');
set @victim_of_gbv = concept_from_mapping('PIH','11049');
set @multiple_partners = concept_from_mapping('PIH','5567');
set @without_condom = concept_from_mapping('PIH','11048');
set @anal_sex = concept_from_mapping('PIH','11051');
set @with_sex_worker = concept_from_mapping('PIH','11045');

drop temporary table if exists temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.date_created  
from obs o
inner join temp_hiv_visit t on t.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id IN 
	(@history_of_syphilis,
	@history_of_other_sti,
	@victim_of_gbv,
	@multiple_partners,
	@without_condom,
	@anal_sex,
	@with_sex_worker);

create index temp_obs_ci on temp_obs(concept_id); 
create index temp_obs_oi on temp_obs(obs_id);

-- latest entered obs (highest obs_id) per encounter and concept
drop temporary table if exists temp_obs_latest;
create temporary table temp_obs_latest
select encounter_id, concept_id, max(obs_id) as obs_id from temp_obs group by encounter_id, concept_id;
create index temp_obs_latest_ci on temp_obs_latest(concept_id, encounter_id);

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @history_of_syphilis
inner join temp_obs o on o.obs_id = l.obs_id
set t.history_of_syphilis = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @history_of_other_sti
inner join temp_obs o on o.obs_id = l.obs_id
set t.history_of_other_sti = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @victim_of_gbv
inner join temp_obs o on o.obs_id = l.obs_id
set t.victim_of_gbv = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @multiple_partners
inner join temp_obs o on o.obs_id = l.obs_id
set t.multiple_partners = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @without_condom
inner join temp_obs o on o.obs_id = l.obs_id
set t.without_condom = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @anal_sex
inner join temp_obs o on o.obs_id = l.obs_id
set t.anal_sex = case o.value_coded when @yesID then 1 when @noID then 0 end;

update temp_hiv_visit t
inner join temp_obs_latest l on l.encounter_id = t.encounter_id and l.concept_id = @with_sex_worker
inner join temp_obs o on o.obs_id = l.obs_id
set t.with_sex_worker = case o.value_coded when @yesID then 1 when @noID then 0 end;

-- the HIV enrollment open on the encounter date (latest enrolled), from one pass over patient_program (P6)
drop temporary table if exists temp_hiv_visit_pp;
create temporary table temp_hiv_visit_pp (encounter_id int, patient_program_id int, date_enrolled datetime,
  index (encounter_id, date_enrolled, patient_program_id));
insert into temp_hiv_visit_pp (encounter_id, patient_program_id, date_enrolled)
select t.encounter_id, pp.patient_program_id, pp.date_enrolled
from temp_hiv_visit t
inner join patient_program pp on pp.patient_id = t.patient_id and pp.program_id = @hiv_program
where date(pp.date_enrolled) <= date(t.visit_date)
and (date(pp.date_completed) >= date(t.visit_date) or pp.date_completed is null);

update temp_hiv_visit t
set hiv_program_id = (select p.patient_program_id from temp_hiv_visit_pp p where p.encounter_id = t.encounter_id
                      order by p.date_enrolled desc, p.patient_program_id desc limit 1);

create index temp_hiv_visit_vi on temp_hiv_visit(visit_id);
-- Overrides visit_location and site from the visit's location when a visit exists.
-- Uses the visit's location directly — more accurate than the ancestor walk.
update temp_hiv_visit t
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
	rif_and_inh_start_date,
	rif_and_inh_end_date,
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
	index_asc,
	index_desc,
	index_program_asc,
	index_program_desc
FROM
	temp_hiv_visit t;
