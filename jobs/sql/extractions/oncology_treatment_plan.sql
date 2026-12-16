SELECT encounter_type_id  INTO @enc_type FROM encounter_type et WHERE uuid='f9cfdf8b-d086-4658-9b9d-45a62896da03';
SELECT program_id  INTO @prog_id FROM program p WHERE uuid='5bdbf9f6-690c-11e8-adc0-fa7ae01bbebc';
SET @partition = '${partitionNum}';


DROP TEMPORARY TABLE IF EXISTS oncology_treatment_plan;
CREATE TEMPORARY TABLE oncology_treatment_plan (
patient_id int,
emr_id varchar(50),
encounter_id int,
visit_id int,
location_id int,
visit_location varchar(255),
encounter_datetime datetime,
encounter_location varchar(100),
site varchar(255),
date_entered date,
user_entered varchar(30),
encounter_provider varchar(30),
date_enrolled date,
treatment_intent varchar(30),
cancer_stage varchar(30),
plan_details text,
creator int);

INSERT INTO oncology_treatment_plan(patient_id,encounter_id,visit_id,encounter_datetime,location_id,date_entered,creator)
SELECT
patient_id,
encounter_id,
visit_id ,
encounter_datetime ,
location_id,
date_created,
creator
FROM encounter e
WHERE encounter_type = @enc_type
AND voided = 0;

create index oncology_treatment_plan_ei on oncology_treatment_plan(encounter_id);
create index oncology_treatment_plan_pi on oncology_treatment_plan(patient_id);
create index oncology_treatment_plan_ci on oncology_treatment_plan(creator);

-- emr_id, once per patient
drop temporary table if exists temp_emrids;
create temporary table temp_emrids (patient_id int primary key, emr_id varchar(50));
insert into temp_emrids(patient_id) select distinct patient_id from oncology_treatment_plan;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
drop temporary table if exists temp_emrids_candidates;
create temporary table temp_emrids_candidates (index (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
from temp_emrids t
inner join patient_identifier i on i.patient_id = t.patient_id and i.voided = 0
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type and pit.name = 'ZL EMR ID';
update temp_emrids t set emr_id = (select c.identifier from temp_emrids_candidates c where c.patient_id = t.patient_id
                           order by c.preferred desc, c.date_created desc, c.patient_identifier_id desc limit 1);
update oncology_treatment_plan t inner join temp_emrids i on i.patient_id = t.patient_id set t.emr_id = i.emr_id;

-- user_entered (as encounter_creator()), once per user
drop temporary table if exists temp_users;
create temporary table temp_users (creator int primary key, creator_name text);
insert into temp_users(creator) select distinct creator from oncology_treatment_plan;
-- as person_name_of_user(): preferred, then latest date_created, then highest id, of the user's non-voided names
drop temporary table if exists temp_users_names;
create temporary table temp_users_names (index (user_id, preferred, date_created, person_name_id))
select u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
from temp_users t
inner join users u on u.user_id = t.creator
inner join person_name pn on pn.person_id = u.person_id and pn.voided = 0;
update temp_users t set creator_name = (select concat(n.given_name, ' ', n.family_name) from temp_users_names n where n.user_id = t.creator
                           order by n.preferred desc, n.date_created desc, n.person_name_id desc limit 1);
update oncology_treatment_plan t inner join temp_users u on u.creator = t.creator set t.user_entered = u.creator_name;

-- encounter_provider: as provider(): the first non-voided encounter_provider (by id) whose provider has a
-- non-voided name, named by that person's first non-voided name
drop temporary table if exists temp_onc_provider;
create temporary table temp_onc_provider (encounter_id int primary key, encounter_provider_id int, provider_name varchar(255));
insert into temp_onc_provider(encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from oncology_treatment_plan t
inner join encounter_provider ep on ep.encounter_id = t.encounter_id and ep.voided = 0
inner join provider pv on pv.provider_id = ep.provider_id
where exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;
update temp_onc_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join (select person_id, min(person_name_id) person_name_id from person_name
            where voided = 0 and person_id in (select person_id from provider) group by person_id) f on f.person_id = pv.person_id
inner join person_name pn on pn.person_name_id = f.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);
update oncology_treatment_plan t inner join temp_onc_provider p on p.encounter_id = t.encounter_id set t.encounter_provider = p.provider_name;

create index oncology_treatment_plan_li on oncology_treatment_plan(location_id);
-- Sets encounter_location from the encounter's location.
-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update oncology_treatment_plan t
inner join locations ls on ls.location_id = t.location_id
set t.encounter_location = ls.location_name,
    t.site = ls.site;


SET @cancer_stage = concept_from_mapping('PIH','10373');
SET @plan_details = concept_from_mapping('PIH','2881');

-- each question's latest entered obs in the encounter (highest obs_id), so each UPDATE below matches one row (P10)
DROP TEMPORARY TABLE IF EXISTS temp_onc_plan_obs;
CREATE TEMPORARY TABLE temp_onc_plan_obs (encounter_id int, concept_id int, obs_id int, index (encounter_id, concept_id))
SELECT o.encounter_id, o.concept_id, max(o.obs_id) AS obs_id
FROM obs o
INNER JOIN oncology_treatment_plan oi ON o.encounter_id =oi.encounter_id
WHERE o.concept_id in (@cancer_stage, @plan_details)
AND o.voided =0
GROUP BY o.encounter_id, o.concept_id;

-- Cancer Stage
UPDATE oncology_treatment_plan oi INNER JOIN temp_onc_plan_obs l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @cancer_stage
INNER JOIN obs o ON o.obs_id = l.obs_id
SET cancer_stage= concept_name(o.value_coded, @locale);


-- plan_details
UPDATE oncology_treatment_plan oi INNER JOIN temp_onc_plan_obs l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @plan_details
INNER JOIN obs o ON o.obs_id = l.obs_id
SET plan_details= o.value_text;

DROP TEMPORARY TABLE IF EXISTS p_date_enrolled;
CREATE TEMPORARY TABLE p_date_enrolled
SELECT max(date_enrolled) date_enrolled, patient_id
FROM patient_program pp 
WHERE program_id = @prog_id
AND date_completed IS NULL 
AND voided = 0
GROUP BY patient_id;
create index p_date_enrolled_pi on p_date_enrolled(patient_id);

UPDATE oncology_treatment_plan oi INNER JOIN p_date_enrolled pd 
ON pd.patient_id =oi.patient_id
SET oi.date_enrolled= pd.date_enrolled;

-- treatment_intent, once per patient: as currentProgramState(patientProgramId(patient_id, @prog_id, date_enrolled), 5, 'en')
drop temporary table if exists temp_onc_intent;
create temporary table temp_onc_intent (patient_id int primary key, date_enrolled date, patient_program_id int, treatment_intent varchar(255));
insert into temp_onc_intent(patient_id, date_enrolled) select distinct patient_id, date_enrolled from oncology_treatment_plan;

-- the patients' non-voided enrollments in the program
drop temporary table if exists temp_onc_enrollments;
create temporary table temp_onc_enrollments
select pp.patient_id, pp.patient_program_id, pp.date_enrolled, pp.date_completed, pp.date_created
from temp_onc_intent i
inner join patient_program pp on pp.patient_id = i.patient_id
where pp.program_id = @prog_id
and pp.voided = 0;
create index temp_onc_enrollments_pi on temp_onc_enrollments(patient_id, date_enrolled, date_created, patient_program_id);

-- as patientProgramId(): the latest enrollment open on date_enrolled
update temp_onc_intent i set patient_program_id = (
    select e.patient_program_id from temp_onc_enrollments e
    where e.patient_id = i.patient_id
    and (e.date_enrolled <= i.date_enrolled and (i.date_enrolled <= e.date_completed or e.date_completed is null))
    order by e.date_enrolled desc, e.date_created desc, e.patient_program_id desc limit 1);

-- as currentProgramState(): the latest current state of workflow 5
drop temporary table if exists temp_onc_states;
create temporary table temp_onc_states
select ps.patient_program_id, ps.start_date, ps.patient_state_id, pws.concept_id
from temp_onc_enrollments e
inner join patient_state ps on ps.patient_program_id = e.patient_program_id
inner join program_workflow_state pws on ps.state = pws.program_workflow_state_id and pws.program_workflow_id = 5
where (ps.end_date is null or ps.end_date = e.date_completed)
and ps.voided = 0;
create index temp_onc_states_ppi on temp_onc_states(patient_program_id, start_date, patient_state_id);

update temp_onc_intent i set treatment_intent = (
    select concept_name(s.concept_id, 'en') from temp_onc_states s
    where s.patient_program_id = i.patient_program_id
    order by s.start_date desc, s.patient_state_id desc limit 1);

UPDATE oncology_treatment_plan t INNER JOIN temp_onc_intent i ON i.patient_id = t.patient_id
SET t.treatment_intent = i.treatment_intent;

create index oncology_treatment_plan_vi on oncology_treatment_plan(visit_id);
-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update oncology_treatment_plan t
inner join visit v on v.visit_id = t.visit_id
inner join locations ls on ls.location_id = v.location_id
set t.visit_location = ls.location_name,
    t.site = ls.location_name;

SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
encounter_datetime,
encounter_location,
site,
date_entered,
user_entered,
encounter_provider,
treatment_intent,
cancer_stage ,
plan_details
FROM oncology_treatment_plan;
