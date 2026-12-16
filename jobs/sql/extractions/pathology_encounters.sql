-- set @startDate = '2000-03-28';
-- set @endDate = '2022-07-01';


CALL initialize_global_metadata();
set @partition = '${partitionNum}';

select encounter_role_id into @ordering_provider from encounter_role where uuid = 'c458d78e-8374-4767-ad58-9f8fe276e01c';
select encounter_role_id into @assisting_surgeon from encounter_role where uuid = '6e630e03-5182-4cb3-9a82-a5b1a85c09a7';
select encounter_role_id into @attending_surgeon from encounter_role where uuid = '9b135b19-7ebe-4a51-aea2-69a53f9383af';

DROP TEMPORARY TABLE IF EXISTS temp_pathology;
CREATE TEMPORARY TABLE temp_pathology
(
patient_id					INT(11),
emr_id						VARCHAR(50),
age_at_enc					INT,
gender						VARCHAR(50),
order_id					INT(11),
order_number 				VARCHAR(50),
encounter_id				INT(11),
location_id				INT(11),
encounter_location			VARCHAR(255),
site				VARCHAR(255),
order_datetime				DATETIME,
order_entered_datetime		DATETIME,
order_user_entered			VARCHAR(100),
ordering_provider			VARCHAR(255),
attending_surgeon			VARCHAR(255),
resident					VARCHAR(255),
md_to_notify				TEXT,
clinician_telephone			TEXT,
prepath_dx					VARCHAR(255),
clinical_history			TEXT,
post_op_diagnosis			VARCHAR(255),	
specimen_details_1			TEXT,
specimen_details_2			TEXT,
specimen_details_3			TEXT,
specimen_details_4			TEXT,
specimen_details_5			TEXT,
specimen_details_6			TEXT,
specimen_details_7			TEXT,
specimen_details_8			TEXT,
urgent_review				BIT,
suspected_cancer			BIT,
immunohistochemistry_needed	BIT,
immunohistochemistry_sent	BIT,
immunohistochemistry_sent_date	DATETIME,
latest_processed_obs_id		INT(11),
process_date				DATETIME,
process_date_entered		DATETIME,	
process_user_entered		VARCHAR(50),
specimen_accession_number	TEXT,
specimen_to_boston			BIT,
specimen_to_boston_date		DATETIME,
specimen_to_pop_obs_groupid	INT(11),
specimen_to_pap				BIT,
specimen_to_pap_date		DATETIME,
specimen_returned_pap_date	DATETIME,
latest_results_obs_id		INT(11),
results_date				DATETIME,
result_date_entered			DATETIME,
result_user_entered			VARCHAR(255),
results_note				TEXT,
file_uploaded				BIT,
cancer_confirmed			BIT,
post_result_dx_obs_group_id	INT(11),
post_op_dx_obs_group_id		INT(11),
creator						INT(11),
post_result_diagnosis		VARCHAR(255)
);

insert into temp_pathology (order_id,encounter_id, order_number, patient_id, prepath_dx)
select o.order_id , o.encounter_id, o.order_number, patient_id, concept_name(order_reason,@locale)  from orders o
where o.order_type_id = @pathologyTestOrder
AND o.voided = 0
AND ((date(o.date_activated) >= @startDate) or  @startDate is null)
AND ((date(o.date_activated) <= @endDate) or @endDate is null)
;

set @c_pih_10142 = concept_from_mapping('PIH','10142');
set @c_pih_10782 = concept_from_mapping('PIH','10782');
set @c_pih_3064 = concept_from_mapping('PIH','3064');
set @c_pih_10775 = concept_from_mapping('PIH','10775');
set @c_pih_10776 = concept_from_mapping('PIH','10776');
set @c_pih_10777 = concept_from_mapping('PIH','10777');
set @c_pih_10778 = concept_from_mapping('PIH','10778');
set @c_pih_14317 = concept_from_mapping('PIH','14317');
set @c_pih_14318 = concept_from_mapping('PIH','14318');
set @c_pih_14319 = concept_from_mapping('PIH','14319');
set @c_pih_14320 = concept_from_mapping('PIH','14320');
set @c_pih_10779 = concept_from_mapping('PIH','10779');
set @c_pih_6589 = concept_from_mapping('PIH','6589');
set @c_pih_7813 = concept_from_mapping('PIH','7813');
set @c_pih_14111 = concept_from_mapping('PIH','14111');
set @c_pih_14209 = concept_from_mapping('PIH','14209');
set @c_pih_7818 = concept_from_mapping('PIH','7818');
set @c_pih_14239 = concept_from_mapping('PIH','14239');
set @c_pih_10485 = concept_from_mapping('PIH','10485');
set @c_pih_10840 = concept_from_mapping('PIH','10840');
set @c_pih_14315 = concept_from_mapping('PIH','14315');
set @c_pih_6110 = concept_from_mapping('PIH','6110');
set @c_pih_10783 = concept_from_mapping('PIH','10783');
set @c_pih_7907 = concept_from_mapping('PIH','7907');
set @c_pih_10785 = concept_from_mapping('PIH','10785');
set @c_pih_14313 = concept_from_mapping('PIH','14313');
set @c_pih_14314 = concept_from_mapping('PIH','14314');
set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');

create index temp_pathology_ei on temp_pathology(encounter_id);
create index temp_pathology_pi on temp_pathology(patient_id);

DROP TEMPORARY TABLE IF EXISTS temp_obs;
create temporary table temp_obs 
select o.obs_id, o.voided ,o.obs_group_id , o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric, o.value_text,o.value_datetime, o.comments,o.date_created , o.creator  
from obs o
inner join (select distinct encounter_id from temp_pathology) t on t.encounter_id = o.encounter_id
where o.voided = 0;

create index temp_obs_oi on temp_obs(obs_id);
create index temp_obs_ci1 on temp_obs(encounter_id, concept_id);
create index temp_obs_ci2 on temp_obs(obs_group_id, concept_id);
-- emr_id, once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_emrids(patient_id) select distinct patient_id from temp_pathology;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
drop temporary table if exists temp_emrids_candidates;
create temporary table temp_emrids_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_emrids t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type and pit.name = 'ZL EMR ID';
update temp_emrids t set emr_id = (select c.identifier from temp_emrids_candidates c where c.patient_id = t.patient_id
                           order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);
update temp_pathology t inner join temp_emrids i on i.patient_id = t.patient_id set t.emr_id = i.emr_id;

-- gender (as gender(): non-voided person)
update temp_pathology t
inner join person p on p.person_id = t.patient_id and p.voided = 0
set t.gender = p.gender;

-- encounter location, date, date created, creator; age at the encounter (as age_at_enc())
update temp_pathology t
inner join encounter e on e.encounter_id = t.encounter_id
set t.location_id = e.location_id,
    t.order_entered_datetime = e.date_created,
    t.order_datetime = e.encounter_datetime,
    t.creator = e.creator;

update temp_pathology t
inner join encounter e on e.encounter_id = t.encounter_id and e.patient_id = t.patient_id
inner join person p on p.person_id = t.patient_id
set t.age_at_enc = TIMESTAMPDIFF(YEAR, p.birthdate, e.encounter_datetime);

create index temp_pathology_li on temp_pathology(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_pathology t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;

-- order_user_entered (as encounter_creator_name()), once per user
drop temporary table if exists temp_users;
create temporary table temp_users (creator int primary key, creator_name text);
insert into temp_users(creator) select distinct creator from temp_pathology where creator is not null;
-- as person_name_of_user(): preferred, then latest date_created, then highest id, of the user's non-voided names
drop temporary table if exists temp_users_names;
create temporary table temp_users_names (index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
from temp_users t
inner join users u on u.user_id = t.creator
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0;
update temp_users t set creator_name = (select concat(n.given_name, ' ', n.family_name) from temp_users_names n where n.user_id = t.creator
                           order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);
update temp_pathology t inner join temp_users u on u.creator = t.creator set t.order_user_entered = u.creator_name;

-- providers by role (as provider_name_of_type(encounter, role, 0)): the latest (date_created, id) non-voided
-- encounter_provider of the role whose provider has a non-voided name, named by that person's first name
drop temporary table if exists temp_path_providers;
create temporary table temp_path_providers
select ep.encounter_id, ep.encounter_role_id, ep.date_created, ep.encounter_provider_id, pv.person_id
from (select distinct encounter_id from temp_pathology) t
inner join encounter_provider ep on ep.encounter_id = t.encounter_id and ep.voided = 0
inner join provider pv on pv.provider_id = ep.provider_id
where ep.encounter_role_id in (@ordering_provider, @attending_surgeon, @assisting_surgeon)
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0);
create index temp_path_providers_er on temp_path_providers(encounter_id, encounter_role_id, date_created, encounter_provider_id);

drop temporary table if exists temp_path_provider_names;
create temporary table temp_path_provider_names (person_id int primary key, provider_name varchar(255));
insert into temp_path_provider_names(person_id, provider_name)
select pn.person_id, concat(pn.given_name, ' ', pn.family_name)
from (select person_id, min(person_name_id) person_name_id from person_name
      where voided = 0 and person_id in (select person_id from temp_path_providers) group by person_id) f
inner join person_name pn on pn.person_name_id = f.person_name_id;

update temp_pathology t
set ordering_provider = (select n.provider_name from temp_path_providers p inner join temp_path_provider_names n on n.person_id = p.person_id
                         where p.encounter_id = t.encounter_id and p.encounter_role_id = @ordering_provider
                         order by p.date_created desc, p.encounter_provider_id desc limit 1);

update temp_pathology t
set clinical_history  =  obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10142); 

update temp_pathology t
set post_op_dx_obs_group_id = obs_id_from_temp_using_concept_id(t.encounter_id, @c_pih_10782, 0);

update temp_pathology t
inner join (select obs_group_id,
                   group_concat(distinct concept_name(value_coded, @locale) order by concept_name(value_coded, @locale) separator ' | ') dx
            from temp_obs where concept_id = @c_pih_3064 and obs_group_id is not null group by obs_group_id) d
        on d.obs_group_id = t.post_op_dx_obs_group_id
set t.post_op_diagnosis = d.dx;

update temp_pathology t
set specimen_details_1 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10775); 

update temp_pathology t
set specimen_details_2 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10776); 

update temp_pathology t
set specimen_details_3 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10777); 

update temp_pathology t
set specimen_details_4 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10778);  

update temp_pathology t
set specimen_details_5 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_14317);  

update temp_pathology t
set specimen_details_6 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_14318); 

update temp_pathology t
set specimen_details_7 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_14319); 

update temp_pathology t
set specimen_details_8 = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_14320); 

update temp_pathology t
set attending_surgeon = (select n.provider_name from temp_path_providers p inner join temp_path_provider_names n on n.person_id = p.person_id
                         where p.encounter_id = t.encounter_id and p.encounter_role_id = @attending_surgeon
                         order by p.date_created desc, p.encounter_provider_id desc limit 1);

update temp_pathology t
set resident = (select n.provider_name from temp_path_providers p inner join temp_path_provider_names n on n.person_id = p.person_id
                         where p.encounter_id = t.encounter_id and p.encounter_role_id = @assisting_surgeon
                         order by p.date_created desc, p.encounter_provider_id desc limit 1);

update temp_pathology t
set md_to_notify  = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10779); 

update temp_pathology t
set clinician_telephone  = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_6589); 

update temp_pathology t
set urgent_review = (select case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end from temp_obs o
    where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_7813 order by o.date_created desc, o.obs_id desc limit 1);

update temp_pathology t
set suspected_cancer = (select case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end from temp_obs o
    where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_14111 order by o.date_created desc, o.obs_id desc limit 1);

update temp_pathology t
set immunohistochemistry_needed = (select case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end from temp_obs o
    where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_14209 order by o.date_created desc, o.obs_id desc limit 1);

update temp_pathology t
set immunohistochemistry_sent = (select case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end from temp_obs o
    where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_7818 order by o.date_created desc, o.obs_id desc limit 1);

update temp_pathology t
set immunohistochemistry_sent_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @c_pih_14239);
									 

update temp_pathology t
set process_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @c_pih_10485);

set @process_date_id = concept_from_mapping('PIH','10485');
set @accession_number_id = concept_from_mapping('PIH','10840');
set @specimen_sent_id = concept_from_mapping('PIH','7818');
set @specimen_sent_date_id = concept_from_mapping('PIH','14239');
set @specimen_returned_date_id = concept_from_mapping('PIH','6110');

update temp_pathology t
set t.process_date_entered = 
	(select max(o.date_created) from temp_obs o 
	where o.encounter_id = t.encounter_id
	and o.voided= 0
	and o.concept_id in (@process_date_id , @accession_number_id,  @specimen_sent_id,  @specimen_sent_date_id, @specimen_returned_date_id) );

update temp_pathology t
set t.latest_processed_obs_id = 
	(select obs_id from temp_obs o 
	where o.encounter_id = t.encounter_id
	and o.voided= 0
	and o.concept_id in (@process_date_id , @accession_number_id,  @specimen_sent_id,  @specimen_sent_date_id, @specimen_returned_date_id)
	and o.date_created =t.process_date_entered
order by o.obs_id desc
limit 1);

create index temp_pathology_latest_processed_obs_id on temp_pathology(latest_processed_obs_id);
update temp_pathology t
inner join temp_obs o on o.obs_id = t.latest_processed_obs_id
inner join users u on o.creator  = u.user_id 
inner join (select pn.person_id, max(pn.person_name_id) person_name_id from person_name pn
	inner join users pu on pu.person_id = pn.person_id group by pn.person_id) lpn on lpn.person_id = u.person_id -- latest name (P10)
inner join person_name pn on pn.person_name_id = lpn.person_name_id
set process_user_entered = concat(given_name, ' ', family_name);

update temp_pathology t
set specimen_accession_number = obs_value_text_from_temp_using_concept_id(t.encounter_id, @c_pih_10840); 

set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');
update temp_pathology t
inner join (select encounter_id, max(obs_id) obs_id from temp_obs
	where voided = 0
	and concept_id = @c_pih_7818
	group by encounter_id) l on l.encounter_id = t.encounter_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set t.specimen_to_boston = 
	CASE o.value_coded
		WHEN @c_pih_yes then 1
		WHEN @c_pih_no then 0
	END  ;

update temp_pathology t
inner join (select encounter_id, max(obs_id) obs_id from temp_obs
	where voided = 0
	and obs_group_id is null -- the "sent to Boston" data is not in a construct, like "sent to PAP" data is 
	and concept_id = @c_pih_14239
	group by encounter_id) l on l.encounter_id = t.encounter_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set t.specimen_to_boston_date = o.value_datetime  ;

update temp_pathology t
set specimen_to_pop_obs_groupid = obs_id_from_temp_using_concept_id(t.encounter_id, @c_pih_14315, 0);

create index temp_pathology_pop on temp_pathology(specimen_to_pop_obs_groupid);
set @c_pih_7817 = concept_from_mapping('PIH','7817');
set @c_pih_yes = concept_from_mapping('PIH','YES');
set @c_pih_no = concept_from_mapping('PIH','NO');
update temp_pathology t
inner join (select obs_group_id, max(obs_id) obs_id from temp_obs
	where concept_id = @c_pih_7817
	group by obs_group_id) l on l.obs_group_id = t.specimen_to_pop_obs_groupid -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set specimen_to_pap =
	CASE o.value_coded
		WHEN @c_pih_yes then 1
		WHEN @c_pih_no then 0
	END
;

update temp_pathology t
set specimen_to_pap_date = (select o.value_datetime from temp_obs o where o.obs_group_id = t.specimen_to_pop_obs_groupid and o.concept_id = @c_pih_14239
                            order by o.obs_id desc limit 1);

update temp_pathology t
set specimen_returned_pap_date = (select o.value_datetime from temp_obs o where o.obs_group_id = t.specimen_to_pop_obs_groupid and o.concept_id = @c_pih_6110
                            order by o.obs_id desc limit 1);

set @results_note_id = concept_from_mapping('PIH','7907');
set @results_date_id = concept_from_mapping('PIH','10783');
set @post_result_dx_id = concept_from_mapping('PIH','14314'); 
set @file_uploaded_id = concept_from_mapping('PIH','10785');
set @confirmed_cancer_id = concept_from_mapping('PIH','14313');

update temp_pathology t
set t.result_date_entered = 
	(select max(o.date_created) from temp_obs o 
	where o.encounter_id = t.encounter_id
	and o.voided= 0
	and o.concept_id in (@results_note_id , @results_date_id,  @post_result_dx_id,  @file_uploaded_id, @confirmed_cancer_id) );

update temp_pathology t
set t.latest_results_obs_id = 
	(select obs_id from temp_obs o 
	where o.encounter_id = t.encounter_id
	and o.voided= 0
	and o.concept_id in (@results_note_id , @results_date_id,  @post_result_dx_id,  @file_uploaded_id, @confirmed_cancer_id)
	and o.date_created =t.result_date_entered
	order by o.obs_id desc
	limit 1);

create index temp_pathology_latest_results_obs_id on temp_pathology(latest_results_obs_id);
update temp_pathology t
inner join temp_obs o on o.obs_id = t.latest_results_obs_id
inner join users u on o.creator  = u.user_id 
inner join (select pn.person_id, max(pn.person_name_id) person_name_id from person_name pn
	inner join users pu on pu.person_id = pn.person_id group by pn.person_id) lpn on lpn.person_id = u.person_id -- latest name (P10)
inner join person_name pn on pn.person_name_id = lpn.person_name_id
set result_user_entered = concat(given_name, ' ', family_name);

update temp_pathology t
set results_date = obs_value_datetime_from_temp_using_concept_id(t.encounter_id, @c_pih_10783);

update temp_pathology t
inner join (select encounter_id, max(obs_id) obs_id from temp_obs
	where voided = 0
	and concept_id = @c_pih_7907
	group by encounter_id) l on l.encounter_id = t.encounter_id -- latest entered (P10)
inner join obs o on o.obs_id = l.obs_id
set t.results_note = o.value_text ;

update temp_pathology t
set file_uploaded = if(obs_id_from_temp_using_concept_id(t.encounter_id, @c_pih_10785, 0) is null,0,1 );

update temp_pathology t
set cancer_confirmed = (select case o.value_coded when @c_pih_yes then 1 when @c_pih_no then 0 end from temp_obs o
    where o.encounter_id = t.encounter_id and o.concept_id = @c_pih_14313 order by o.date_created desc, o.obs_id desc limit 1);

update temp_pathology t
set post_result_dx_obs_group_id = obs_id_from_temp_using_concept_id(t.encounter_id, @c_pih_14314, 0);

update temp_pathology t
inner join (select obs_group_id,
                   group_concat(distinct concept_name(value_coded, @locale) order by concept_name(value_coded, @locale) separator ' | ') dx
            from temp_obs where concept_id = @c_pih_3064 and obs_group_id is not null group by obs_group_id) d
        on d.obs_group_id = t.post_result_dx_obs_group_id
set t.post_result_diagnosis = d.dx;

select 
emr_id,
age_at_enc,
gender,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',order_id),order_id) "order_id",
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',order_number),order_number) "order_number",
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',encounter_id),encounter_id) "encounter_id",
encounter_location,
site,
order_datetime,
order_entered_datetime,
order_user_entered,
ordering_provider,
attending_surgeon,
resident,
md_to_notify,
clinician_telephone,
prepath_dx,
clinical_history,
post_op_diagnosis,
specimen_details_1,
specimen_details_2,
specimen_details_3,
specimen_details_4,
specimen_details_5,
specimen_details_6,
specimen_details_7,
specimen_details_8,
urgent_review,
suspected_cancer,
immunohistochemistry_needed,
immunohistochemistry_sent,
immunohistochemistry_sent_date,
process_date,
process_date_entered,
process_user_entered,
specimen_accession_number,
specimen_to_boston,
specimen_to_boston_date,
specimen_to_pap,
specimen_to_pap_date,
specimen_returned_pap_date,
results_date,
result_date_entered,
result_user_entered,
results_note,
file_uploaded,
cancer_confirmed,
post_result_diagnosis
from temp_pathology;
