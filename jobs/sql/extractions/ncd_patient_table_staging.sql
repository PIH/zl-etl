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
SET tt.birthdate= birthdate(tt.patient_id),
tt.sex=gender(tt.patient_id),
tt.department = person_address_state_province(tt.patient_id),
tt.commune =person_address_city_village(tt.patient_id);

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
	
UPDATE 
ncd_patient_table tt INNER JOIN (
  SELECT patient_id,min(date_enrolled) date_enrolled
  FROM patient_program pp
  WHERE program_id=@ncd_program_id
  GROUP BY patient_id 
  ORDER BY date_enrolled ASC) st on st.patient_id = tt.patient_id
SET tt.ncd_enrollment_date=CAST(st.date_enrolled AS date);


update ncd_patient_table t
set ncd_enrollment_date = 
	(select min(date(date_enrolled)) from patient_program pp 
	where pp.patient_id  = t.patient_id 
	and voided = 0
	and pp.program_id = @ncd_program_id);

update ncd_patient_table t
set ncd_enrollment_date = ncd_first_encounter_date where ncd_enrollment_date is null;

 
UPDATE ncd_patient_table tt set ncd_enrollment_location = initialProgramLocation(patient_id, @ncd_program_id);
UPDATE ncd_patient_table tt set ncd_current_location = currentProgramLocation(patient_id, @ncd_program_id);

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

UPDATE ncd_patient_table tt 
SET tt.ncd_status = (
	SELECT concept_name(pws.concept_id , 'en') AS ncd_status
	from patient_state ps
	INNER JOIN patient_program pp ON pp.patient_program_id =ps.patient_program_id 
	inner join program_workflow_state pws on pws.program_workflow_state_id = ps.state 
	WHERE  pp.program_id =@ncd_program_id
	AND pp.patient_id = tt.patient_id 
	AND ps.voided = 0
	AND pp.voided = 0
	ORDER BY ps.start_date DESC , concept_name(pws.concept_id , 'en')   ASC, ps.patient_state_id DESC
	LIMIT 1
)
;

UPDATE ncd_patient_table tt 
SET tt.ncd_status_date = (
	SELECT  ps.start_date AS ncd_status_date
	from patient_state ps
	INNER JOIN patient_program pp ON pp.patient_program_id =ps.patient_program_id 
	inner join program_workflow_state pws on pws.program_workflow_state_id = ps.state 
	WHERE  pp.program_id =@ncd_program_id
	AND pp.patient_id = tt.patient_id 
	AND ps.voided = 0
	AND pp.voided = 0
	ORDER BY ps.start_date  DESC, ps.patient_state_id DESC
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
-- -------------- NCD Flags ----------------------------------------------

DROP TABLE IF EXISTS ncd_obs;
CREATE TEMPORARY TABLE ncd_obs  AS
			select   person_id  AS patient_id,
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','903')  THEN TRUE ELSE FALSE END) AS 'Hypertension',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','3720') THEN TRUE ELSE FALSE END) AS 'Diabetes',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','6768') THEN TRUE ELSE FALSE END) AS 'respiratory',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','155') THEN TRUE ELSE FALSE END) AS 'Epilepsy',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','3468') THEN TRUE ELSE FALSE END) AS 'Heart_failure',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','7314') THEN TRUE ELSE FALSE END) AS 'Cerebrovascular_accident',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','3681') THEN TRUE ELSE FALSE END) AS 'Renal_failure',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','3682') THEN TRUE ELSE FALSE END) AS 'Liver_failure',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','7263') THEN TRUE ELSE FALSE END) AS 'Rehabilitation',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','7908') THEN TRUE ELSE FALSE END) AS 'Sickle_cell',
			MAX(CASE WHEN value_coded=concept_from_mapping('PIH','5622') THEN TRUE ELSE FALSE END) AS 'Other'
			from obs o
			where  o.voided = 0
		  AND o.encounter_id IN (SELECT encounter_id FROM ncd_encounters )
			AND o.concept_id = concept_from_mapping('PIH','10529')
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

-- ----------------------------------------------------- Diabetes TYPE  ----------------------------------------------------------------------------------------------------
set @c_pih_6692 = concept_from_mapping('PIH','6692');
set @c_pih_12228 = concept_from_mapping('PIH','12228');
set @c_pih_11943 = concept_from_mapping('PIH','11943');
set @c_pih_12227 = concept_from_mapping('PIH','12227');
set @c_pih_12251 = concept_from_mapping('PIH','12251');
UPDATE ncd_patient_table tt 
SET  tt.dm_type =( 
		SELECT 
		CASE WHEN value_coded =concept_from_mapping ('PIH','6691') THEN 'Type-1'
				WHEN value_coded IN (@c_pih_6692,
													@c_pih_12228,
													@c_pih_11943,
													@c_pih_12227,
													@c_pih_12251
													) THEN  'Type-2'
				WHEN value_coded =concept_from_mapping('PIH','7138') THEN 'hyperglycemia without diabetes'
				WHEN value_coded =concept_from_mapping('PIH','6693') THEN 'Gestational diabetes'
		END AS 'dm_type'
						from obs o2
		            where o2.voided = 0
		          AND o2.person_id =  tt.patient_id
		           AND o2.encounter_id IN (SELECT encounter_id FROM ncd_encounters )
		            and o2.concept_id = concept_from_mapping('PIH','3064')  -- diagnosis question
		                and concept_in_set(o2.value_coded, concept_from_mapping('PIH','11501'))=1 -- answer in diabetes set 
		order by o2.obs_datetime desc, o2.obs_id desc limit 1);

-- --------------------------------------------------  Heart Failure TYPE ------------------------------------------------------------------------------------------------------------------
UPDATE ncd_patient_table tt 
SET  tt.heart_failure_category =( 
select CASE WHEN value_coded=concept_from_mapping('PIH','5016')  THEN 'cardiomyopathy' 
					WHEN value_coded=concept_from_mapping('PIH','7955')  THEN 'mitral valve stenosis' 
					WHEN value_coded=concept_from_mapping('PIH','3071')  THEN 'hypertensive heart disease' 
					WHEN value_coded=concept_from_mapping('PIH','7497') OR  
					value_coded=concept_from_mapping('PIH','3131') THEN 'other heart valve disease/congenital heart disease ' 
					WHEN value_coded=concept_from_mapping('PIH','4000')  THEN 'isolated right heart failure'
					WHEN value_coded=concept_from_mapping('PIH','3307')  THEN 'pericardial effusion'
					ELSE 'other' END AS 'heart_failure_category'
				from obs o2				
               -- value_coded, concept_name(value_coded,@locale) AS 'heart_failure_category'
            where o2.voided = 0
            AND o2.person_id =tt.patient_id 
             AND o2.encounter_id IN (SELECT encounter_id FROM ncd_encounters )
            and o2.concept_id = concept_from_mapping('PIH','3064')  -- diagnosis question
            and concept_in_set(o2.value_coded, concept_from_mapping('PIH','11499'))=1 -- answer in heart failure diagnosis set 
order by o2.obs_datetime desc, o2.obs_id desc limit 1);

-- ----------------------------------------------------------- NYHA ----------------------------------------------------------
UPDATE ncd_patient_table tt 
SET  tt.nyha_class =( 
select 
CASE WHEN value_coded =concept_from_mapping('PIH','3135') THEN 'NYHA Class I'
WHEN value_coded =concept_from_mapping('PIH','3137') THEN 'NYHA Class III'
WHEN value_coded =concept_from_mapping('PIH','3136') THEN 'NYHA Class II'
WHEN value_coded =concept_from_mapping('PIH','3138') THEN 'NYHA Class IV'
ELSE null
END AS 'nyha_class'
				from obs o2
            where o2.voided = 0
            AND o2.encounter_id IN (SELECT encounter_id FROM ncd_encounters )
            AND o2.person_id =  tt.patient_id 
            and o2.concept_id = concept_from_mapping('PIH','3139')  -- diagnosis question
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
set @c_pih_7940 = concept_from_mapping('PIH','7940');
set @c_pih_3129 = concept_from_mapping('PIH','3129');
set @c_pih_4002 = concept_from_mapping('PIH','4002');
set @c_pih_3130 = concept_from_mapping('PIH','3130');
set @c_pih_5016 = concept_from_mapping('PIH','5016');
 UPDATE ncd_patient_table tt 
SET  tt.cardiomyopathy =( 
		select -- obs_id,value_coded ,value_text,concept_id,
		CASE 
		WHEN value_coded=concept_from_mapping('PIH','7940') THEN 'Ischemic cardiomyopathy'
		WHEN value_coded =concept_from_mapping('PIH','3129') THEN 'Peripartum cardiomyopathy'
		WHEN value_coded =concept_from_mapping('PIH','4002') THEN 'Alcoholic cardiomyopathy'
		WHEN value_coded =concept_from_mapping('PIH','3130') THEN 'Cardiomyopathy due to HIV'
		WHEN value_coded =concept_from_mapping('PIH','5016') THEN 'Other Cardiomyopathy'
		ELSE  concept_name(value_coded,@locale) 
		END AS cardiomyopathy
						from obs o2
		            where o2.voided = 0
		            AND o2.person_id = tt.patient_id 
		            and o2.concept_id = concept_from_mapping('PIH','3064') 
		            AND value_coded IN (
		            @c_pih_7940, @c_pih_3129 , @c_pih_4002 , @c_pih_3130 ,
		            @c_pih_5016 
		            )
		            ORDER BY person_id,encounter_id DESC, o2.obs_id DESC
		            LIMIT 1 
           );
          
          
SELECT
zlemr(patient_id) emr_id,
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
