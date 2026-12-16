-- ---------------------- Variables ---------------------------------------------------
SELECT 'en' INTO @locale;
SET @ncd_init_enc = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'ae06d311-1866-455b-8a64-126a9bd74171');
SET @ncd_follow_enc = (SELECT encounter_type_id FROM encounter_type e WHERE uuid = '5cbfd6a2-92d9-4ad0-b526-9d29bfe1d10c');
select program_id into @ncd_program_id from program where uuid = '515796ec-bf3a-11e7-abc4-cec278b6b50a';
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

DROP TEMPORARY TABLE IF EXISTS ncd_patient_table;
CREATE TEMPORARY TABLE ncd_patient_table (
patient_id int,
emr_id varchar(50),
birthdate date,
sex char(1),
department varchar(50),
commune varchar(50),
ncd_enrollment_date date,
ncd_first_encounter_date date,
ncd_latest_encounter_date date,
ncd_enrollment_location varchar(50),
ncd_current_location varchar(50), 
htn bit,
diabetes bit,
respiratory bit,
epilepsy bit,
heart_failure bit,
cerebrovascular_accident bit,
renal_failure bit,
liver_failure bit,
rehabilitation bit,
sickle_cell bit,
other_ncd bit,
dm_type varchar(50),
heart_failure_category varchar(50),
cardiomyopathy varchar(50),
nyha_class varchar(50),
heart_failure_improbable bit,
ncd_status varchar(50),
ncd_status_date date,
deceased bit,
date_of_death date,
health_center varchar(255),
site varchar(255)
);

-- -------------------- INSERT patients IN SCOPE OF NCD -----------------------------------------------------
insert into ncd_patient_table (patient_id)
SELECT patient_id  FROM (
	SELECT e2.patient_id , max(e2.encounter_id) encounter_id
	FROM encounter e2 INNER JOIN ( 
	SELECT patient_id, max(encounter_datetime) encounter_datetime
				from encounter e 
				WHERE
				encounter_type in (@ncd_init_enc,@ncd_follow_enc)
				AND e.voided = 0
				GROUP BY patient_id) tmp ON tmp.patient_id=e2.patient_id AND tmp.encounter_datetime=e2.encounter_datetime
				WHERE e2.encounter_type in (@ncd_init_enc,@ncd_follow_enc) 
				AND e2.voided = 0
	GROUP BY  e2.patient_id
) x
;

CREATE INDEX ncd_patient_table_pid ON ncd_patient_table(patient_id);

-- -------------------------------------------------------- birth date, gender, state, city-----------------------

UPDATE ncd_patient_table tt
INNER JOIN person p ON p.person_id = tt.patient_id
SET tt.birthdate = p.birthdate,
tt.sex = if(p.voided = 0, p.gender, null);

-- the preferred, then latest, address of each patient, picked once from a copy of their addresses
drop temporary table if exists temp_ncd_address_cand;
create temporary table temp_ncd_address_cand
select a.person_id, a.person_address_id, a.preferred, a.date_created
from person_address a
where a.voided = 0
and a.person_id in (select patient_id from ncd_patient_table);
create index temp_ncd_address_cand_pi on temp_ncd_address_cand(person_id);
drop temporary table if exists temp_ncd_address;
create temporary table temp_ncd_address (patient_id int primary key, person_address_id int);
insert into temp_ncd_address(patient_id, person_address_id)
select tt.patient_id,
	(select a.person_address_id from temp_ncd_address_cand a
	where a.person_id = tt.patient_id
	order by a.preferred desc, a.date_created desc, a.person_address_id desc limit 1)
from ncd_patient_table tt;

UPDATE ncd_patient_table tt
INNER JOIN temp_ncd_address ta ON ta.patient_id = tt.patient_id
INNER JOIN person_address a ON a.person_address_id = ta.person_address_id
SET tt.department = a.state_province,
tt.commune = a.city_village;

-- -------------------------------------------------------- Enrolled date, location of enrollment  and ncd_current_location -----------------------
drop table if exists temp_ncd_encounters;

create temporary table temp_ncd_encounters
(select encounter_id, patient_id, encounter_datetime from encounter e 
where e.voided = 0
and e.encounter_type in (@ncd_init_enc, @ncd_follow_enc));

create index temp_ncd_encounters_pi on temp_ncd_encounters(patient_id);
CREATE INDEX temp_ncd_encounters_eid ON temp_ncd_encounters(encounter_id);

update ncd_patient_table t 
set  t.ncd_first_encounter_date =
	(select date(min(encounter_datetime)) from temp_ncd_encounters e 
	where e.patient_id = t.patient_id);

update ncd_patient_table t 
set  t.ncd_latest_encounter_date =
	(select date(max(encounter_datetime)) from temp_ncd_encounters e 
	where e.patient_id = t.patient_id);
	
-- NCD enrollments of these patients, copied once
drop temporary table if exists temp_ncd_programs;
create temporary table temp_ncd_programs
select pp.patient_program_id, pp.patient_id, pp.date_enrolled, pp.date_completed, pp.location_id
from patient_program pp
inner join ncd_patient_table t on t.patient_id = pp.patient_id
where pp.program_id = @ncd_program_id
and pp.voided = 0;
create index temp_ncd_programs_pi on temp_ncd_programs(patient_id);

update ncd_patient_table t
inner join (select patient_id, min(date(date_enrolled)) as date_enrolled from temp_ncd_programs group by patient_id) pp
	on pp.patient_id = t.patient_id
set t.ncd_enrollment_date = pp.date_enrolled;

update ncd_patient_table t
set ncd_enrollment_date = ncd_first_encounter_date where ncd_enrollment_date is null;

 
-- first and latest enrollment, as initialProgramLocation / currentProgramLocation order them
UPDATE ncd_patient_table tt
set ncd_enrollment_location = (select l.name from temp_ncd_programs pp left outer join location l on l.location_id = pp.location_id
	where pp.patient_id = tt.patient_id
	order by pp.date_enrolled asc, ifnull(pp.date_completed,'9999-12-31') asc, pp.patient_program_id asc limit 1);
UPDATE ncd_patient_table tt
set ncd_current_location = (select l.name from temp_ncd_programs pp left outer join location l on l.location_id = pp.location_id
	where pp.patient_id = tt.patient_id
	order by pp.date_enrolled desc, ifnull(pp.date_completed,'9999-12-31') desc, pp.patient_program_id desc limit 1);

-- -------------------------------------------------------- death flag, death date -----------------------
UPDATE ncd_patient_table tt INNER JOIN (
SELECT person_id, dead , death_date FROM person p WHERE voided=0) st on  st.person_id =tt.patient_id
SET tt.deceased = dead,
	tt.date_of_death = CAST(st.death_date AS date);

-- Sets health_center (and site for backwards compatibility) from the patient's registered Health Center person attribute (stored as a location reference).
-- Latest entered attribute (highest person_attribute_id), if there is more than one.
-- The health center values are copied first, so the location join only compares health center values
-- (joined directly, MySQL 8 can compare location_id with other attributes' values, e.g. phone numbers, and fail).
drop temporary table if exists temp_ncd_health_center;
create temporary table temp_ncd_health_center (person_id int primary key, value varchar(255))
select pa.person_id, pa.value
from (select person_id, max(person_attribute_id) as person_attribute_id from person_attribute
    where voided = 0
    and person_attribute_type_id = @healthCenterAttr
    group by person_id) lpa -- the latest attribute (P10)
inner join person_attribute pa on pa.person_attribute_id = lpa.person_attribute_id;

update ncd_patient_table tt
inner join temp_ncd_health_center h on h.person_id = tt.patient_id
inner join location l on l.location_id = h.value
set tt.health_center = l.name,
    tt.site = l.name;

-- -------------------------------------------------------- program state, last status date -----------------------

-- NCD program states of these patients, copied once
drop temporary table if exists temp_ncd_states;
create temporary table temp_ncd_states
SELECT pp.patient_id, ps.patient_state_id, ps.start_date, concept_name(pws.concept_id , 'en') AS state_name
from patient_state ps
INNER JOIN patient_program pp ON pp.patient_program_id =ps.patient_program_id 
inner join program_workflow_state pws on pws.program_workflow_state_id = ps.state 
inner join ncd_patient_table t on t.patient_id = pp.patient_id
WHERE  pp.program_id =@ncd_program_id
AND ps.voided = 0
AND pp.voided = 0;
create index temp_ncd_states_pi on temp_ncd_states(patient_id, start_date);

UPDATE ncd_patient_table tt 
SET tt.ncd_status = (
	SELECT s.state_name
	from temp_ncd_states s
	WHERE s.patient_id = tt.patient_id 
	ORDER BY s.start_date DESC, s.state_name ASC, s.patient_state_id DESC
	LIMIT 1
)
;

UPDATE ncd_patient_table tt 
SET tt.ncd_status_date = (
	SELECT s.start_date
	from temp_ncd_states s
	WHERE s.patient_id = tt.patient_id 
	ORDER BY s.start_date DESC, s.patient_state_id DESC
	LIMIT 1
) 
;
-- -------------------- Views Preparation ---------------------------------------------------------------------
DROP TABLE IF EXISTS ncd_encounters;
CREATE TEMPORARY TABLE ncd_encounters AS 
SELECT encounter_id FROM encounter e WHERE patient_id  IN (
SELECT DISTINCT patient_id FROM ncd_patient_table npt)
AND  encounter_type IN (@ncd_init_enc,@ncd_follow_enc)
AND e.voided = 0
;
create index ncd_encounters_ei on ncd_encounters(encounter_id);

-- -------------- NCD Flags ----------------------------------------------

set @c_pih_903 = concept_from_mapping('PIH','903');
set @c_pih_3720 = concept_from_mapping('PIH','3720');
set @c_pih_6768 = concept_from_mapping('PIH','6768');
set @c_pih_155 = concept_from_mapping('PIH','155');
set @c_pih_3468 = concept_from_mapping('PIH','3468');
set @c_pih_7314 = concept_from_mapping('PIH','7314');
set @c_pih_3681 = concept_from_mapping('PIH','3681');
set @c_pih_3682 = concept_from_mapping('PIH','3682');
set @c_pih_7263 = concept_from_mapping('PIH','7263');
set @c_pih_7908 = concept_from_mapping('PIH','7908');
set @c_pih_5622 = concept_from_mapping('PIH','5622');
set @c_pih_10529 = concept_from_mapping('PIH','10529');

DROP TABLE IF EXISTS ncd_obs;
CREATE TEMPORARY TABLE ncd_obs  AS
			select   person_id  AS patient_id,
			MAX(CASE WHEN value_coded=@c_pih_903  THEN TRUE ELSE FALSE END) AS 'Hypertension',
			MAX(CASE WHEN value_coded=@c_pih_3720 THEN TRUE ELSE FALSE END) AS 'Diabetes',
			MAX(CASE WHEN value_coded=@c_pih_6768 THEN TRUE ELSE FALSE END) AS 'respiratory',
			MAX(CASE WHEN value_coded=@c_pih_155 THEN TRUE ELSE FALSE END) AS 'Epilepsy',
			MAX(CASE WHEN value_coded=@c_pih_3468 THEN TRUE ELSE FALSE END) AS 'Heart_failure',
			MAX(CASE WHEN value_coded=@c_pih_7314 THEN TRUE ELSE FALSE END) AS 'Cerebrovascular_accident',
			MAX(CASE WHEN value_coded=@c_pih_3681 THEN TRUE ELSE FALSE END) AS 'Renal_failure',
			MAX(CASE WHEN value_coded=@c_pih_3682 THEN TRUE ELSE FALSE END) AS 'Liver_failure',
			MAX(CASE WHEN value_coded=@c_pih_7263 THEN TRUE ELSE FALSE END) AS 'Rehabilitation',
			MAX(CASE WHEN value_coded=@c_pih_7908 THEN TRUE ELSE FALSE END) AS 'Sickle_cell',
			MAX(CASE WHEN value_coded=@c_pih_5622 THEN TRUE ELSE FALSE END) AS 'Other'
			from obs o
			where  o.voided = 0
		  AND o.encounter_id IN (SELECT encounter_id FROM ncd_encounters )
			AND o.concept_id = @c_pih_10529
			GROUP BY person_id;

CREATE INDEX ncd_obs_pid ON ncd_obs(patient_id);

UPDATE ncd_patient_table tt inner  JOIN (
	SELECT patient_id,Hypertension,
	Diabetes ,
	respiratory,
	Epilepsy,
	Heart_failure ,
	Cerebrovascular_accident ,
	Renal_failure ,
	Liver_failure ,
	Rehabilitation ,
	Sickle_cell ,
	Other
	FROM ncd_obs
			) st ON tt.patient_id = st.patient_id	
	
SET tt.htn=st.Hypertension,
tt.diabetes=st.Diabetes ,
tt.respiratory=st.respiratory,
tt.epilepsy=st.Epilepsy,
tt.heart_failure=st.Heart_failure ,
tt.cerebrovascular_accident = st.Cerebrovascular_accident ,
tt.renal_failure = st.Renal_failure ,
tt.liver_failure =st.Liver_failure ,
tt.rehabilitation = st.Rehabilitation ,
tt.sickle_cell=st.Sickle_cell ,
tt.other_ncd=st.Other
;

-- diagnosis (PIH 3064) and NYHA (PIH 3139) obs of these patients, copied once
set @c_pih_3064 = concept_from_mapping('PIH','3064');
set @c_pih_3139 = concept_from_mapping('PIH','3139');
set @c_pih_11501 = concept_from_mapping('PIH','11501');
set @c_pih_11499 = concept_from_mapping('PIH','11499');
drop temporary table if exists temp_ncd_dx_obs;
create temporary table temp_ncd_dx_obs
select o.obs_id, o.person_id, o.encounter_id, o.concept_id, o.value_coded, o.obs_datetime,
	if(ne.encounter_id is null, 0, 1) as ncd_encounter
from obs o
inner join ncd_patient_table t on t.patient_id = o.person_id
left outer join ncd_encounters ne on ne.encounter_id = o.encounter_id
where o.voided = 0
and o.concept_id in (@c_pih_3064, @c_pih_3139);
create index temp_ncd_dx_obs_pc on temp_ncd_dx_obs(person_id, concept_id, obs_datetime, obs_id);

-- members of the diabetes and heart failure sets, and of their member sets (as concept_in_set)
drop temporary table if exists temp_ncd_set_members;
create temporary table temp_ncd_set_members (concept_set int, concept_id int, primary key (concept_set, concept_id));
insert ignore into temp_ncd_set_members(concept_set, concept_id)
select cs.concept_set, cs.concept_id from concept_set cs where cs.concept_set in (@c_pih_11501, @c_pih_11499);
insert ignore into temp_ncd_set_members(concept_set, concept_id)
select cs.concept_set, cs2.concept_id from concept_set cs
inner join concept_set cs2 on cs2.concept_set = cs.concept_id
where cs.concept_set in (@c_pih_11501, @c_pih_11499);

set @c_pih_3071 = concept_from_mapping('PIH','3071');
set @c_pih_3129 = concept_from_mapping('PIH','3129');
set @c_pih_3130 = concept_from_mapping('PIH','3130');
set @c_pih_3131 = concept_from_mapping('PIH','3131');
set @c_pih_3135 = concept_from_mapping('PIH','3135');
set @c_pih_3136 = concept_from_mapping('PIH','3136');
set @c_pih_3137 = concept_from_mapping('PIH','3137');
set @c_pih_3138 = concept_from_mapping('PIH','3138');
set @c_pih_3307 = concept_from_mapping('PIH','3307');
set @c_pih_4000 = concept_from_mapping('PIH','4000');
set @c_pih_4002 = concept_from_mapping('PIH','4002');
set @c_pih_5016 = concept_from_mapping('PIH','5016');
set @c_pih_6691 = concept_from_mapping('PIH','6691');
set @c_pih_6692 = concept_from_mapping('PIH','6692');
set @c_pih_6693 = concept_from_mapping('PIH','6693');
set @c_pih_7138 = concept_from_mapping('PIH','7138');
set @c_pih_7497 = concept_from_mapping('PIH','7497');
set @c_pih_7940 = concept_from_mapping('PIH','7940');
set @c_pih_7955 = concept_from_mapping('PIH','7955');
set @c_pih_11943 = concept_from_mapping('PIH','11943');
set @c_pih_12227 = concept_from_mapping('PIH','12227');
set @c_pih_12228 = concept_from_mapping('PIH','12228');
set @c_pih_12251 = concept_from_mapping('PIH','12251');
-- ----------------------------------------------------- Diabetes TYPE  ----------------------------------------------------------------------------------------------------
UPDATE ncd_patient_table tt 
SET  tt.dm_type =( 
		SELECT 
		CASE WHEN value_coded =@c_pih_6691 THEN 'Type-1'
				WHEN value_coded IN (@c_pih_6692,
													@c_pih_12228,
													@c_pih_11943,
													@c_pih_12227,
													@c_pih_12251
													) THEN  'Type-2'
				WHEN value_coded =@c_pih_7138 THEN 'hyperglycemia without diabetes'
				WHEN value_coded =@c_pih_6693 THEN 'Gestational diabetes'
		END AS 'dm_type'
						from temp_ncd_dx_obs o2
		            where o2.person_id =  tt.patient_id
		           AND o2.ncd_encounter = 1
		            and o2.concept_id = @c_pih_3064  -- diagnosis question
		                and o2.value_coded in (select m.concept_id from temp_ncd_set_members m where m.concept_set = @c_pih_11501) -- answer in diabetes set 
		order by o2.obs_datetime desc, o2.obs_id desc limit 1);

-- --------------------------------------------------  Heart Failure TYPE ------------------------------------------------------------------------------------------------------------------
UPDATE ncd_patient_table tt 
SET  tt.heart_failure_category =( 
select CASE WHEN value_coded=@c_pih_5016  THEN 'cardiomyopathy' 
					WHEN value_coded=@c_pih_7955  THEN 'mitral valve stenosis' 
					WHEN value_coded=@c_pih_3071  THEN 'hypertensive heart disease' 
					WHEN value_coded=@c_pih_7497 OR  
					value_coded=@c_pih_3131 THEN 'other heart valve disease/congenital heart disease ' 
					WHEN value_coded=@c_pih_4000  THEN 'isolated right heart failure'
					WHEN value_coded=@c_pih_3307  THEN 'pericardial effusion'
					ELSE 'other' END AS 'heart_failure_category'
				from temp_ncd_dx_obs o2				
               -- value_coded, concept_name(value_coded,@locale) AS 'heart_failure_category'
            where o2.person_id =tt.patient_id 
             AND o2.ncd_encounter = 1
            and o2.concept_id = @c_pih_3064  -- diagnosis question
            and o2.value_coded in (select m.concept_id from temp_ncd_set_members m where m.concept_set = @c_pih_11499) -- answer in heart failure diagnosis set 
order by o2.obs_datetime desc, o2.obs_id desc limit 1);

-- ----------------------------------------------------------- NYHA ----------------------------------------------------------
UPDATE ncd_patient_table tt 
SET  tt.nyha_class =( 
select 
CASE WHEN value_coded =@c_pih_3135 THEN 'NYHA Class I'
WHEN value_coded =@c_pih_3137 THEN 'NYHA Class III'
WHEN value_coded =@c_pih_3136 THEN 'NYHA Class II'
WHEN value_coded =@c_pih_3138 THEN 'NYHA Class IV'
ELSE null
END AS 'nyha_class'
				from temp_ncd_dx_obs o2
            where o2.ncd_encounter = 1
            AND o2.person_id =  tt.patient_id 
            and o2.concept_id = @c_pih_3139  -- diagnosis question
order by o2.obs_datetime desc, o2.obs_id desc limit 1);



-- ------------------------------------- heart failure imoerdable ------------------------------------------------------------------------------------
-- true if any of the patient's NCD encounters records PIH 11926
set @c_pih_11926 = concept_from_mapping('PIH','11926');
UPDATE ncd_patient_table tt 
SET  tt.heart_failure_improbable = FALSE;

UPDATE ncd_patient_table tt
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN ncd_encounters ne ON ne.encounter_id = o.encounter_id
	WHERE o.voided = 0 AND o.concept_id = @c_pih_11926) hfi ON hfi.person_id = tt.patient_id
SET  tt.heart_failure_improbable = TRUE;

UPDATE ncd_patient_table tt 
SET  tt.heart_failure_improbable=FALSE 
WHERE tt.heart_failure=FALSE;
 
 -- ---------------------------------------------- Cardiomyopathy ------------------------------------------------------------------------------------------------
 UPDATE ncd_patient_table tt 
SET  tt.cardiomyopathy =( 
		select -- obs_id,value_coded ,value_text,concept_id,
		CASE 
		WHEN value_coded=@c_pih_7940 THEN 'Ischemic cardiomyopathy'
		WHEN value_coded =@c_pih_3129 THEN 'Peripartum cardiomyopathy'
		WHEN value_coded =@c_pih_4002 THEN 'Alcoholic cardiomyopathy'
		WHEN value_coded =@c_pih_3130 THEN 'Cardiomyopathy due to HIV'
		WHEN value_coded =@c_pih_5016 THEN 'Other Cardiomyopathy'
		ELSE  concept_name(value_coded,@locale) 
		END AS cardiomyopathy
						from temp_ncd_dx_obs o2
		            where o2.person_id = tt.patient_id 
		            and o2.concept_id = @c_pih_3064 
		            AND value_coded IN (@c_pih_7940, @c_pih_3129, @c_pih_4002, @c_pih_3130, @c_pih_5016)
		            ORDER BY person_id,encounter_id DESC, o2.obs_id DESC
		            LIMIT 1 
           );
          
          
-- candidate identifiers, picked per patient in patient_identifier()'s order
DROP TEMPORARY TABLE IF EXISTS temp_ncd_pids;
CREATE TEMPORARY TABLE temp_ncd_pids
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
WHERE i.voided = 0
AND i.identifier_type IN (SELECT patient_identifier_type_id FROM patient_identifier_type WHERE name = 'ZL EMR ID' OR uuid = 'ZL EMR ID')
AND i.patient_id IN (SELECT patient_id FROM ncd_patient_table);
CREATE INDEX temp_ncd_pids_pi ON temp_ncd_pids(patient_id);
UPDATE ncd_patient_table tt SET tt.emr_id = (SELECT i.identifier FROM temp_ncd_pids i WHERE i.patient_id = tt.patient_id
    ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

SELECT
emr_id,
birthdate ,
sex,
department,
commune,
ncd_enrollment_date,
ncd_first_encounter_date,
ncd_latest_encounter_date,
ncd_enrollment_location,
ncd_current_location,
htn ,
diabetes ,
respiratory ,
epilepsy ,
heart_failure ,
cerebrovascular_accident ,
renal_failure ,
liver_failure ,
rehabilitation ,
sickle_cell ,
other_ncd ,
dm_type ,
heart_failure_category ,
cardiomyopathy ,
nyha_class ,
heart_failure_improbable ,
ncd_status ,
ncd_status_date ,
deceased ,
date_of_death ,
health_center ,
site
FROM ncd_patient_table
WHERE (diabetes IS NOT NULL AND  respiratory IS NOT NULL AND htn IS NOT NULL AND epilepsy IS NOT NULL AND heart_failure IS NOT NULL 
AND cerebrovascular_accident IS NOT NULL AND renal_failure IS NOT NULL
AND liver_failure IS NOT NULL AND rehabilitation IS NOT NULL AND sickle_cell IS NOT NULL AND other_ncd IS NOT NULL);
