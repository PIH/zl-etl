-- set @startDate = '2024-02-14';
-- set @endDate = '2024-02-16';
SET sql_safe_updates = 0;
set @locale = 'en';
set @partition = '${partitionNum}';

SET @socioeconomics_enc_id = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'de844e58-11e1-11e8-b642-0ed5f89f718b');

DROP TEMPORARY TABLE IF EXISTS temp_soc;
CREATE TEMPORARY TABLE temp_soc
(
 patient_id                            int(11),      
 emr_id                                VARCHAR(25),  
 encounter_id                          int(11),      
 visit_id                              int(11),
 location_id                           int(11),
 visit_location                        varchar(255),
 encounter_location                    varchar(255),
 site                              varchar(255),
 encounter_datetime                    datetime,     
 encounter_provider                    VARCHAR(255), 
 date_entered                          datetime,     
 user_entered                          varchar(255), 
 education                             varchar(255), 
 read_and_write                        boolean,      
 people_living_in_house                double,       
 number_of_children_living             double,       
 number_of_rooms                       double,       
 radio                                 boolean,      
 television                            boolean,      
 fridge                                boolean,      
 bank_account                          boolean,      
 toilet                                boolean,      
 latrine                               boolean,      
 floor                                 varchar(255), 
 roof                                  varchar(255), 
 walls                                 varchar(255), 
 money_avail_transport                 boolean,      
 transport_method_to_clinic            varchar(255), 
 cost_of_transport                     double,       
 travel_time_to_clinic                 varchar(255), 
 transportation_comment                text,         
 main_daily_activities                 text,         
 ability_to_perform_activity           text,         
 currently_employed                    varchar(255), 
 receive_alternate_care                boolean,
 alternate_care_source                 varchar(255),
 provides_financial_support            varchar(255),
 provides_nonfinancial_support         varchar(255),
 transport_assistance_received         boolean,      
 transport_assistance_recommended      boolean,      
 nutritional_assistance_received       boolean,      
 nutritional_assistance_recommended    boolean,      
 food_package_received                 boolean,      
 food_package_recommended              boolean,      
 school_assistance_received            boolean,      
 school_assistance_recommended         boolean,      
 housing_assistance_received           boolean,      
 housing_assistance_recommended        boolean,      
 home_care_kit_received                boolean,      
 home_care_kit_recommended             boolean,      
 cash_transfer_received                boolean,      
 cash_transfer_recommended             boolean,      
 other_assistance_received             boolean,      
 other_assistance_recommended          boolean,      
 other_assistance                      text,         
 socio_economic_assistance_comment     text,
 family_support_received               boolean,
 household_supports_anc                boolean,
 undernourishment                      varchar(255), 
 infant_mortality                      varchar(255), 
 less_than_6yrs_school                 varchar(255), 
 not_attending_school                  varchar(255), 
 cooks_with_dung_wood_charcoal_or_coal varchar(255), 
 no_sanitation_improvement             varchar(255), 
 no_water                              varchar(255), 
 no_electricity                        varchar(255), 
 inadequate_housing_materials          varchar(255), 
 household_no_assets                   varchar(255)  
);
   
insert into temp_soc(patient_id, encounter_id, visit_id, location_id, encounter_datetime, date_entered)
select e.patient_id,  e.encounter_id, e.visit_id, e.location_id, e.encounter_datetime, e.date_created from encounter e
where e.encounter_type = @socioeconomics_enc_id
AND ((date(e.encounter_datetime) >=@startDate) or @startDate is null)
AND ((date(e.encounter_datetime) <=@endDate)  or @endDate is null)
and e.voided = 0;

create index temp_soc_ei on temp_soc(encounter_id);

create index temp_soc_pi on temp_soc(patient_id);

-- emr_id (as zlemr(): preferred, then latest date_created, then highest id, of the non-voided ZL EMR IDs)
DROP TEMPORARY TABLE IF EXISTS temp_identifiers;
CREATE TEMPORARY TABLE temp_identifiers
(
patient_id						INT(11) PRIMARY KEY,
emr_id							VARCHAR(25)
);

INSERT INTO temp_identifiers(patient_id)
select distinct patient_id from temp_soc;

DROP TEMPORARY TABLE IF EXISTS temp_identifier_candidates;
CREATE TEMPORARY TABLE temp_identifier_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_identifiers t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID';

update temp_identifiers t set emr_id = (select c.identifier from temp_identifier_candidates c where c.patient_id = t.patient_id
                                        order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);

update temp_soc tv 
inner join temp_identifiers ti on ti.patient_id = tv.patient_id
set tv.emr_id = ti.emr_id;

-- encounter_provider: as provider(): the first non-voided encounter_provider (by id) whose provider has a
-- non-voided name, named by that person's first non-voided name
DROP TEMPORARY TABLE IF EXISTS temp_soc_provider;
CREATE TEMPORARY TABLE temp_soc_provider (encounter_id int PRIMARY KEY, encounter_provider_id int, person_id int, provider_name varchar(255));
INSERT INTO temp_soc_provider(encounter_id, encounter_provider_id)
SELECT ep.encounter_id, min(ep.encounter_provider_id)
FROM temp_soc t
INNER JOIN encounter_provider ep ON ep.encounter_id = t.encounter_id AND ep.voided = 0
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;
UPDATE temp_soc_provider p
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = p.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
SET p.person_id = pv.person_id;
DROP TEMPORARY TABLE IF EXISTS temp_soc_provider_name;
CREATE TEMPORARY TABLE temp_soc_provider_name (person_id int PRIMARY KEY, person_name_id int);
INSERT INTO temp_soc_provider_name(person_id, person_name_id)
SELECT pn.person_id, min(pn.person_name_id)
FROM person_name pn
WHERE pn.voided = 0 AND pn.person_id IN (SELECT person_id FROM temp_soc_provider)
GROUP BY pn.person_id;
UPDATE temp_soc_provider p
INNER JOIN temp_soc_provider_name f ON f.person_id = p.person_id
INNER JOIN person_name pn ON pn.person_name_id = f.person_name_id
SET p.provider_name = CONCAT(pn.given_name, ' ', pn.family_name);
update temp_soc tv inner join temp_soc_provider p on p.encounter_id = tv.encounter_id set tv.encounter_provider = p.provider_name;

create index temp_soc_li on temp_soc(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_soc t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- user_entered (as encounter_creator_name()/person_name_of_user(): preferred, then latest date_created,
-- then highest id, of the creator's non-voided names)
DROP TEMPORARY TABLE IF EXISTS temp_soc_users;
CREATE TEMPORARY TABLE temp_soc_users (creator int PRIMARY KEY, creator_name varchar(100));
INSERT INTO temp_soc_users(creator)
select distinct e.creator from temp_soc t inner join encounter e on e.encounter_id = t.encounter_id;
DROP TEMPORARY TABLE IF EXISTS temp_soc_user_names;
CREATE TEMPORARY TABLE temp_soc_user_names (index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
from temp_soc_users t
inner join users u on u.user_id = t.creator
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0;
update temp_soc_users t set creator_name = (select concat(n.given_name, ' ', n.family_name) from temp_soc_user_names n where n.user_id = t.creator
                                            order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);
update temp_soc tv
inner join encounter e on e.encounter_id = tv.encounter_id
inner join temp_soc_users u on u.creator = e.creator
set tv.user_entered = u.creator_name;

-- observations
set @c_pih_1065 = concept_from_mapping('PIH','1065');
set @c_pih_1066 = concept_from_mapping('PIH','1066');
set @c_ciel_1712 = concept_from_mapping('CIEL','1712');
set @c_pih_13736 = concept_from_mapping('PIH','13736');
set @c_ciel_1474 = concept_from_mapping('CIEL','1474');
set @c_ciel_1825 = concept_from_mapping('CIEL','1825');
set @c_ciel_1475 = concept_from_mapping('CIEL','1475');
set @c_pih_1318 = concept_from_mapping('PIH','1318');
set @c_ciel_159746 = concept_from_mapping('CIEL','159746');
set @c_ciel_159745 = concept_from_mapping('CIEL','159745');
set @c_pih_11936 = concept_from_mapping('PIH','11936');
set @c_ciel_159389 = concept_from_mapping('CIEL','159389');
set @c_pih_latrine = concept_from_mapping('PIH','Latrine');
set @c_ciel_159387 = concept_from_mapping('CIEL','159387');
set @c_ciel_1290 = concept_from_mapping('CIEL','1290');
set @c_pih_1668 = concept_from_mapping('PIH','1668');
set @c_pih_13746 = concept_from_mapping('PIH','13746');
set @c_pih_975 = concept_from_mapping('PIH','975');
set @c_ciel_159470 = concept_from_mapping('CIEL','159470');
set @c_pih_clinic_travel_time = concept_from_mapping('PIH','CLINIC TRAVEL TIME');
set @c_pih_1301 = concept_from_mapping('PIH','1301');
set @c_pih_1402 = concept_from_mapping('PIH','1402');
set @c_pih_11543 = concept_from_mapping('PIH','11543');
set @c_pih_3395 = concept_from_mapping('PIH','3395');
set @c_pih_2156 = concept_from_mapping('PIH','2156');
set @c_pih_2157 = concept_from_mapping('PIH','2157');
set @c_pih_990 = concept_from_mapping('PIH','990');
set @c_pih_1400 = concept_from_mapping('PIH','1400');
set @c_pih_1847 = concept_from_mapping('PIH','1847');
set @c_pih_2863 = concept_from_mapping('PIH','2863');
set @c_pih_2864 = concept_from_mapping('PIH','2864');
set @c_pih_12886 = concept_from_mapping('PIH','12886');
set @c_pih_12885 = concept_from_mapping('PIH','12885');
set @c_pih_5622 = concept_from_mapping('PIH','5622');
set @c_pih_10642 = concept_from_mapping('PIH','10642');
set @c_pih_2923 = concept_from_mapping('PIH','2923');
set @c_pih_1399 = concept_from_mapping('PIH','1399');
set @c_pih_3315 = concept_from_mapping('PIH','3315');
set @c_pih_13781 = concept_from_mapping('PIH','13781');
set @c_pih_13967 = concept_from_mapping('PIH','13967');
set @c_pih_13969 = concept_from_mapping('PIH','13969');
set @c_pih_13747 = concept_from_mapping('PIH','13747');
set @c_ciel_165491 = concept_from_mapping('CIEL','165491');
set @c_ciel_165492 = concept_from_mapping('CIEL','165492');
set @c_ciel_165493 = concept_from_mapping('CIEL','165493');
set @c_ciel_165494 = concept_from_mapping('CIEL','165494');
set @c_ciel_165495 = concept_from_mapping('CIEL','165495');
set @c_ciel_165496 = concept_from_mapping('CIEL','165496');
set @c_ciel_165497 = concept_from_mapping('CIEL','165497');
set @c_ciel_165498 = concept_from_mapping('CIEL','165498');
set @c_ciel_165499 = concept_from_mapping('CIEL','165499');
set @c_ciel_165500 = concept_from_mapping('CIEL','165500');

-- the encounters' non-voided obs, read once
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs
select o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text, o.date_created
from temp_soc t
inner join obs o on o.encounter_id = t.encounter_id and o.voided = 0;
create index temp_obs_ec on temp_obs(encounter_id, concept_id);

-- yes/no answers (as obs_value_coded_as_boolean(): the latest entered answer, 1 = yes, 0 = no)
DROP TEMPORARY TABLE IF EXISTS temp_soc_boolean;
CREATE TEMPORARY TABLE temp_soc_boolean (encounter_id int, concept_id int, obs_id int, answer int, PRIMARY KEY (encounter_id, concept_id));
INSERT INTO temp_soc_boolean(encounter_id, concept_id)
select distinct o.encounter_id, o.concept_id from temp_obs o
where o.concept_id in (@c_pih_13736, @c_pih_1318, @c_ciel_159746, @c_ciel_159745, @c_pih_11936, @c_ciel_159389, @c_pih_latrine,
                       @c_pih_13746, @c_pih_3395, @c_pih_3315, @c_pih_13747);
update temp_soc_boolean b set obs_id = (select o.obs_id from temp_obs o where o.encounter_id = b.encounter_id and o.concept_id = b.concept_id
                                        order by o.date_created desc, o.obs_id desc limit 1);
update temp_soc_boolean b inner join temp_obs o on o.obs_id = b.obs_id
set b.answer = case o.value_coded when @c_pih_1065 then 1 when @c_pih_1066 then 0 end;

update temp_soc tv
inner join (select b.encounter_id,
                   max(case when b.concept_id = @c_pih_13736 then b.answer end) read_and_write,
                   max(case when b.concept_id = @c_pih_1318 then b.answer end) radio,
                   max(case when b.concept_id = @c_ciel_159746 then b.answer end) television,
                   max(case when b.concept_id = @c_ciel_159745 then b.answer end) fridge,
                   max(case when b.concept_id = @c_pih_11936 then b.answer end) bank_account,
                   max(case when b.concept_id = @c_ciel_159389 then b.answer end) toilet,
                   max(case when b.concept_id = @c_pih_latrine then b.answer end) latrine,
                   max(case when b.concept_id = @c_pih_13746 then b.answer end) money_avail_transport,
                   max(case when b.concept_id = @c_pih_3395 then b.answer end) currently_employed,
                   max(case when b.concept_id = @c_pih_3315 then b.answer end) receive_alternate_care,
                   max(case when b.concept_id = @c_pih_13747 then b.answer end) household_supports_anc
            from temp_soc_boolean b group by b.encounter_id) x on x.encounter_id = tv.encounter_id
set tv.read_and_write = x.read_and_write,
    tv.radio = x.radio,
    tv.television = x.television,
    tv.fridge = x.fridge,
    tv.bank_account = x.bank_account,
    tv.toilet = x.toilet,
    tv.latrine = x.latrine,
    tv.money_avail_transport = x.money_avail_transport,
    tv.currently_employed = x.currently_employed,
    tv.receive_alternate_care = x.receive_alternate_care,
    tv.household_supports_anc = x.household_supports_anc;

update  temp_soc tv 
set education = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_1712, @locale);

update  temp_soc tv 
set people_living_in_house = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_1474);

update  temp_soc tv 
set number_of_children_living = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_1825);

update  temp_soc tv 
set number_of_rooms = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_1475);

update  temp_soc tv 
set floor = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_159387, @locale);

update  temp_soc tv 
set roof = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_1290, @locale);

update  temp_soc tv 
set walls = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_1668, @locale);

update  temp_soc tv 
set transport_method_to_clinic = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_975, @locale);

update  temp_soc tv 
set cost_of_transport = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_159470);

update  temp_soc tv 
set travel_time_to_clinic = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_clinic_travel_time, @locale);

update  temp_soc tv 
set transportation_comment = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1301);

update  temp_soc tv 
set main_daily_activities = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1402);

update  temp_soc tv 
set ability_to_perform_activity = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_11543);

-- assistance received (PIH 2156) / recommended (PIH 2157), in one grouped pass (as answer_exists_in_encounter(): 0 when absent)
update temp_soc tv
left outer join (select o.encounter_id,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_990) transport_assistance_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_990) transport_assistance_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_1400) nutritional_assistance_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_1400) nutritional_assistance_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_1847) food_package_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_1847) food_package_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_2863) school_assistance_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_2863) school_assistance_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_2864) housing_assistance_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_2864) housing_assistance_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_12886) home_care_kit_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_12886) home_care_kit_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_12885) cash_transfer_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_12885) cash_transfer_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_5622) other_assistance_received,
                        max(o.concept_id = @c_pih_2157 and o.value_coded = @c_pih_5622) other_assistance_recommended,
                        max(o.concept_id = @c_pih_2156 and o.value_coded = @c_pih_10642) family_support_received
                 from temp_obs o
                 where o.concept_id in (@c_pih_2156, @c_pih_2157)
                 group by o.encounter_id) x on x.encounter_id = tv.encounter_id
set tv.transport_assistance_received = coalesce(x.transport_assistance_received, 0),
    tv.transport_assistance_recommended = coalesce(x.transport_assistance_recommended, 0),
    tv.nutritional_assistance_received = coalesce(x.nutritional_assistance_received, 0),
    tv.nutritional_assistance_recommended = coalesce(x.nutritional_assistance_recommended, 0),
    tv.food_package_received = coalesce(x.food_package_received, 0),
    tv.food_package_recommended = coalesce(x.food_package_recommended, 0),
    tv.school_assistance_received = coalesce(x.school_assistance_received, 0),
    tv.school_assistance_recommended = coalesce(x.school_assistance_recommended, 0),
    tv.housing_assistance_received = coalesce(x.housing_assistance_received, 0),
    tv.housing_assistance_recommended = coalesce(x.housing_assistance_recommended, 0),
    tv.home_care_kit_received = coalesce(x.home_care_kit_received, 0),
    tv.home_care_kit_recommended = coalesce(x.home_care_kit_recommended, 0),
    tv.cash_transfer_received = coalesce(x.cash_transfer_received, 0),
    tv.cash_transfer_recommended = coalesce(x.cash_transfer_recommended, 0),
    tv.other_assistance_received = coalesce(x.other_assistance_received, 0),
    tv.other_assistance_recommended = coalesce(x.other_assistance_recommended, 0),
    tv.family_support_received = coalesce(x.family_support_received, 0);

update  temp_soc tv 
set other_assistance = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_2923);

update  temp_soc tv 
set socio_economic_assistance_comment = obs_value_text_from_temp_using_concept_id(encounter_id, @c_pih_1399);

-- prenatal columns

update  temp_soc tv 
set alternate_care_source = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_13781, @locale);

update  temp_soc tv 
set provides_financial_support = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_13967, @locale);

update  temp_soc tv 
set provides_nonfinancial_support = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_13969, @locale);
 
-- GMPI columns
update  temp_soc tv 
set undernourishment = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165491, @locale);

update  temp_soc tv 
set infant_mortality = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165492, @locale);

update  temp_soc tv 
set less_than_6yrs_school = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165493, @locale);

update  temp_soc tv 
set not_attending_school = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165494, @locale);

update  temp_soc tv 
set cooks_with_dung_wood_charcoal_or_coal = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165495, @locale);

update  temp_soc tv 
set no_sanitation_improvement = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165496, @locale);

update  temp_soc tv 
set no_water = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165497, @locale);

update  temp_soc tv 
set no_electricity = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165498, @locale);

update  temp_soc tv 
set inadequate_housing_materials = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165499, @locale);

update  temp_soc tv 
set household_no_assets = obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_ciel_165500, @locale);

create index temp_soc_vi on temp_soc(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_soc t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

select
	emr_id,
	if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',encounter_id),encounter_id) "encounter_id",
	if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
	visit_location,
	encounter_location,
	site,
	encounter_datetime,
	encounter_provider,
	date_entered,
	user_entered,
	education,
	read_and_write,
	people_living_in_house,
	number_of_children_living,
	number_of_rooms,
	radio,
	television,
	fridge,
	bank_account,
	toilet,
	latrine,
	floor,
	roof,
	walls,
	money_avail_transport,
	transport_method_to_clinic,
	cost_of_transport,
	travel_time_to_clinic,
	transportation_comment,
	main_daily_activities,
	ability_to_perform_activity,
	currently_employed,
	receive_alternate_care,
	alternate_care_source,
	provides_financial_support,
	provides_nonfinancial_support,
	transport_assistance_received,
	transport_assistance_recommended,
	nutritional_assistance_received,
	nutritional_assistance_recommended,
	food_package_received,
	food_package_recommended,
	school_assistance_received,
	school_assistance_recommended,
	housing_assistance_received,
	housing_assistance_recommended,
	home_care_kit_received,
	home_care_kit_recommended,
	cash_transfer_received,
	cash_transfer_recommended,
	other_assistance_received,
	other_assistance_recommended,
	other_assistance,
	socio_economic_assistance_comment,
    family_support_received,
    household_supports_anc,
	undernourishment,
	infant_mortality,
	less_than_6yrs_school,
	not_attending_school,
	cooks_with_dung_wood_charcoal_or_coal,
	no_sanitation_improvement,
	no_water,
	no_electricity,
	inadequate_housing_materials,
	household_no_assets
from temp_soc;
