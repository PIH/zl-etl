SELECT name  INTO @encounter_type_name FROM encounter_type et WHERE et.uuid ='fdee591e-78ba-11e9-8f9e-2a86e4085a59';
SELECT encounter_type_id  INTO @encounter_type_id FROM encounter_type et WHERE et.uuid ='fdee591e-78ba-11e9-8f9e-2a86e4085a59';
SELECT encounter_type_id INTO @dis_encounter_id FROM encounter_type et2 WHERE et2.uuid ='8ff50dea-18a1-4609-b4c9-3f8f2d611b84';

DROP TEMPORARY TABLE IF EXISTS echo_summary_table;
CREATE TEMPORARY TABLE echo_summary_table (
patient_id integer, 
emrid varchar(50), 
age int,
sex char(1),
department varchar(50),
commune varchar(50),
section_communal varchar(50),
locality varchar(50),
heart_failure bit,
echo_date_most_recent date,
echo_date_prior date,
total_echos int,
lvsf_most_recent varchar(50),
lvsf_prior varchar(50),
lvsf_change varchar(30),
mitral_stenosis bit,
nyha_class_most_recent varchar(50),
cardiomyopathy bit,
beta_blocker_atenolol bit,
beta_blocker_metoprolol bit,
beta_blocker_carvedilol bit,
ace_inhibitor bit,
penicillin bit,
spironolactone bit,
hydralazine_hydrochloride bit,
isosorbide_dinitrate bit,
diuretic bit,
calcium_channel_blocker bit,
follow_up_echo bit,
bp_systolic_most_recent int,
bp_diastolic_most_recent int,
ncd_comorbidity bit,
dm1 bit,
dm2 bit,
hypertension bit,
asthma bit,
sickle_cell bit,
copd bit
);

-- ################# Temp table Defintions ##############################################################3

-- patients with a non-voided echo encounter; emr_id is the ZL EMR ID (filled below)
DROP TEMPORARY TABLE IF EXISTS patient_list;
CREATE TEMPORARY TABLE patient_list (patient_id int primary key, emr_id varchar(50));

DROP TEMPORARY TABLE IF EXISTS patient_echo_encounters;
CREATE TEMPORARY TABLE  patient_echo_encounters AS 
SELECT patient_id, encounter_id , encounter_datetime , encounter_type, voided 
FROM encounter e 
WHERE encounter_type = @encounter_type_id
AND voided = 0
ORDER BY patient_id , encounter_datetime DESC;

DROP TEMPORARY TABLE IF EXISTS patient_echo_encounters2;
CREATE TEMPORARY TABLE  patient_echo_encounters2 AS
select * from patient_echo_encounters;
create index patient_echo_encounters2_pi on patient_echo_encounters2(patient_id, encounter_datetime, encounter_id);

DROP TEMPORARY TABLE IF EXISTS t_encounter_rank;
CREATE TEMPORARY TABLE t_encounter_rank AS 
SELECT t.*,(
    SELECT COUNT(*)
    FROM patient_echo_encounters2 AS x
    WHERE x.patient_id = t.patient_id
    AND (x.encounter_datetime > t.encounter_datetime
         OR (x.encounter_datetime = t.encounter_datetime AND x.encounter_id > t.encounter_id))
) + 1 AS erank
FROM patient_echo_encounters t
ORDER BY t.patient_id, erank;
create index t_encounter_rank_pe on t_encounter_rank(patient_id, erank);

-- each patient's latest non-voided echo encounter (as latestEnc)
DROP TEMPORARY TABLE IF EXISTS temp_echo_latest;
CREATE TEMPORARY TABLE temp_echo_latest (patient_id int primary key, encounter_id int, encounter_datetime datetime);
INSERT INTO temp_echo_latest(patient_id, encounter_id)
SELECT p.patient_id,
	(SELECT x.encounter_id FROM patient_echo_encounters2 x
	WHERE x.patient_id = p.patient_id AND x.voided = 0
	ORDER BY x.encounter_datetime DESC, x.encounter_id DESC LIMIT 1)
FROM (SELECT DISTINCT patient_id FROM patient_echo_encounters WHERE voided = 0) p;

UPDATE temp_echo_latest l
INNER JOIN encounter e ON e.encounter_id = l.encounter_id
SET l.encounter_datetime = e.encounter_datetime;

INSERT INTO patient_list(patient_id)
SELECT l.patient_id FROM temp_echo_latest l
INNER JOIN patient p ON p.patient_id = l.patient_id AND p.voided = 0;
-- candidate identifiers, picked per patient in patient_identifier()'s order
DROP TEMPORARY TABLE IF EXISTS temp_echo_pids;
CREATE TEMPORARY TABLE temp_echo_pids
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
WHERE i.voided = 0
AND i.identifier_type IN (SELECT patient_identifier_type_id FROM patient_identifier_type WHERE name = 'ZL EMR ID' OR uuid = 'ZL EMR ID')
AND i.patient_id IN (SELECT patient_id FROM patient_list);
CREATE INDEX temp_echo_pids_pi ON temp_echo_pids(patient_id);
UPDATE patient_list p SET p.emr_id = (SELECT i.identifier FROM temp_echo_pids i WHERE i.patient_id = p.patient_id
    ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

-- the preferred, then latest, non-voided address of each patient, picked from a copy of their addresses
DROP TEMPORARY TABLE IF EXISTS temp_echo_address_cand;
CREATE TEMPORARY TABLE temp_echo_address_cand
SELECT a.person_id, a.person_address_id, a.preferred, a.date_created
FROM person_address a
WHERE a.voided = 0
AND a.person_id IN (SELECT patient_id FROM patient_list);
CREATE INDEX temp_echo_address_cand_pi ON temp_echo_address_cand(person_id);
DROP TEMPORARY TABLE IF EXISTS temp_echo_address;
CREATE TEMPORARY TABLE temp_echo_address (patient_id int primary key, person_address_id int);
INSERT INTO temp_echo_address(patient_id, person_address_id)
SELECT p.patient_id,
	(SELECT a.person_address_id FROM temp_echo_address_cand a
	WHERE a.person_id = p.patient_id
	ORDER BY a.preferred DESC, a.date_created DESC, a.person_address_id DESC LIMIT 1)
FROM patient_list p;

-- ################# Insert Patients List ##################################################
INSERT INTO echo_summary_table (patient_id, emrid, age, sex, department, commune, locality, section_communal,heart_failure)
SELECT p.patient_id,emr_id ,
             TIMESTAMPDIFF(YEAR, pr.birthdate, le.encounter_datetime), 
             if(pr.voided = 0, pr.gender, null),
             pa.state_province,
             pa.city_village,
             pa.address1,pa.address3,
             FALSE AS heart_failure
FROM patient_list p
INNER JOIN temp_echo_latest le ON le.patient_id = p.patient_id
LEFT OUTER JOIN temp_echo_address ta ON ta.patient_id = p.patient_id
LEFT OUTER JOIN person_address pa ON pa.person_address_id = ta.person_address_id
LEFT OUTER JOIN person pr ON pr.person_id = p.patient_id;

create index echo_summary_table_pi on echo_summary_table(patient_id);

set @c_pih_3064 = concept_from_mapping('PIH','3064');
set @c_pih_3468 = concept_from_mapping('PIH','3468');
UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0 AND o.concept_id = @c_pih_3064 AND o.value_coded = @c_pih_3468) x ON x.person_id = t.patient_id
SET t.heart_failure = TRUE;

-- ############ Most recent encounter 1,2, and total encounters ##############################

UPDATE echo_summary_table t
SET t.echo_date_most_recent = (
SELECT cast(encounter_datetime AS date) FROM t_encounter_rank 
WHERE erank=1
AND patient_id = t.patient_id 
);

UPDATE echo_summary_table t
SET t.echo_date_prior = (
SELECT cast(encounter_datetime AS date) FROM t_encounter_rank 
WHERE erank=2
AND patient_id = t.patient_id 
ORDER BY encounter_id DESC
LIMIT 1
);

UPDATE echo_summary_table t
SET t.total_echos = (
SELECT count(*) AS total_echos FROM t_encounter_rank 
WHERE  patient_id = t.patient_id 
GROUP BY patient_id 
);

-- ################ obs of the latest two echo encounters ##########
set @c_pih_11994 = concept_from_mapping('PIH','11994');
set @c_pih_3139 = concept_from_mapping('PIH','3139');
set @c_pih_5085 = concept_from_mapping('PIH','5085');
set @c_pih_5086 = concept_from_mapping('PIH','5086');
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs AS
SELECT o.obs_id, o.voided, o.encounter_id, o.concept_id, o.value_coded, o.value_numeric, o.date_created
FROM obs o
INNER JOIN t_encounter_rank r ON r.encounter_id = o.encounter_id AND r.erank IN (1, 2)
WHERE o.voided = 0
AND o.concept_id IN (@c_pih_11994, @c_pih_3139, @c_pih_5085, @c_pih_5086);
create index temp_obs_ec on temp_obs(encounter_id, concept_id);

-- ################ lvsf data #####################################

UPDATE echo_summary_table t 
SET t.lvsf_most_recent =(
SELECT obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11994, 'en')
FROM t_encounter_rank ver  
WHERE erank = 1
AND patient_id=t.patient_id);

UPDATE echo_summary_table t 
SET t.lvsf_prior =(
SELECT obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_11994, 'en')
FROM t_encounter_rank ver  
WHERE erank = 2
AND patient_id=t.patient_id
ORDER BY encounter_id DESC
LIMIT 1);

UPDATE echo_summary_table t 
SET t.lvsf_change =(
			CASE WHEN lvsf_most_recent IS NULL OR lvsf_prior IS NULL THEN 'Not Available'
			WHEN lvsf_most_recent LIKE '%impossible%' OR lvsf_prior LIKE '%impossible%' THEN 'Impossible to evaluate'
			WHEN lvsf_most_recent = lvsf_prior THEN 'No Change'
			WHEN (lvsf_most_recent LIKE '%normal%' AND lvsf_prior like '%very%low%') OR
			(lvsf_most_recent LIKE '%normal%' AND lvsf_prior like '%mildly%depressed%') OR 
			(lvsf_most_recent LIKE '%mildly%depressed%' AND lvsf_prior like '%very%low%') 
			THEN 'Improved'
			WHEN (lvsf_most_recent  LIKE '%very%low%' AND lvsf_prior  like '%normal%') 
			OR  (lvsf_most_recent  LIKE '%mildly%depressed%' AND lvsf_prior  like '%normal%')
			OR 	(lvsf_most_recent LIKE '%very%low%' AND lvsf_prior like '%mildly%depressed%') 
			THEN 'Reduced'
			END);


-- ################# Mitral Valve ########################################

set @c_pih_11998 = concept_from_mapping('PIH','11998');
set @c_pih_3175 = concept_from_mapping('PIH','3175');
UPDATE echo_summary_table t 
SET t.mitral_stenosis = FALSE;

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0 AND o.concept_id = @c_pih_11998 AND o.value_coded = @c_pih_3175) x ON x.person_id = t.patient_id
SET t.mitral_stenosis = TRUE;

-- ################# NYHA ########################################
UPDATE echo_summary_table t 
SET t.nyha_class_most_recent =(
SELECT obs_value_coded_list_from_temp_using_concept_id(encounter_id, @c_pih_3139, 'en')
FROM t_encounter_rank ver  
WHERE erank=1
AND patient_id=t.patient_id);

-- ########## cardiomyopathy #############################################

set @c_pih_11499 = concept_from_mapping('PIH','11499');
set @c_pih_5016 = concept_from_mapping('PIH','5016');
UPDATE echo_summary_table t 
SET t.cardiomyopathy = FALSE;

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0 AND o.concept_id = @c_pih_11499 AND o.value_coded = @c_pih_5016) x ON x.person_id = t.patient_id
SET t.cardiomyopathy = TRUE;

-- ########### Dispensing (old form + new dispensing app) ##################
-- Drugs can be dispensed two ways:
--   Old: legacy "Medication Dispensed" form -> obs (PIH 1282 = drug concept) in a dispensing encounter
--   New: O3 dispensing app -> medication_dispense rows (concept = drug concept), completed only
-- Both are collected into one table of (patient, drug concept) for echo patients,
-- and each drug flag below checks that table.

set @med_name        = concept_from_mapping ('PIH','1282');
set @complete_status = concept_from_mapping ('PIH','1267');

DROP TEMPORARY TABLE IF EXISTS temp_echo_dispensed;
CREATE TEMPORARY TABLE temp_echo_dispensed
(patient_id   int(11),
 drug_concept int(11),
 PRIMARY KEY (patient_id, drug_concept));

-- old form
INSERT IGNORE INTO temp_echo_dispensed (patient_id, drug_concept)
SELECT DISTINCT o.person_id, o.value_coded
FROM obs o
INNER JOIN encounter e ON e.encounter_id = o.encounter_id
	AND e.encounter_type = @dis_encounter_id
	AND e.voided = 0
INNER JOIN echo_summary_table t ON t.patient_id = o.person_id
WHERE o.voided = 0
	AND o.concept_id = @med_name
	AND o.value_coded IS NOT NULL;

-- new dispensing app
INSERT IGNORE INTO temp_echo_dispensed (patient_id, drug_concept)
SELECT DISTINCT md.patient_id, md.concept
FROM medication_dispense md
INNER JOIN echo_summary_table t ON t.patient_id = md.patient_id
WHERE md.voided = 0
	AND md.status = @complete_status
	AND md.concept IS NOT NULL;

-- ########### beta blockers ###########
set @atenolol   = concept_from_mapping ('PIH','3186');
set @metoprolol = concept_from_mapping ('PIH','12491');
set @metoprolol_tartrate = concept_from_mapping ('PIH','9220'); -- formulary metoprolol tartrate drugs (UHM-9660)
set @carvedilol = concept_from_mapping ('PIH','3185');

UPDATE echo_summary_table t
SET t.beta_blocker_atenolol = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept = @atenolol);

UPDATE echo_summary_table t
SET t.beta_blocker_metoprolol = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept IN (@metoprolol, @metoprolol_tartrate));

UPDATE echo_summary_table t
SET t.beta_blocker_carvedilol = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept = @carvedilol);

-- ########### penicillin ###########
set @Phenoxymethylpenicillin = concept_from_mapping ('PIH','9185');
set @benzylpenicillin        = concept_from_mapping ('PIH','12345');
set @benzathine              = concept_from_mapping ('PIH','4034');
set @penicillin_g_benzathine = concept_from_mapping ('PIH','12855'); -- formulary benzathine benzylpenicillin (UHM-9660)

UPDATE echo_summary_table t
SET t.penicillin = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id
	AND d.drug_concept IN (@Phenoxymethylpenicillin, @benzylpenicillin, @benzathine, @penicillin_g_benzathine));

-- ########### ACE inhibitor (includes ARBs: losartan, losartan/HCTZ, valsartan) ###########
set @Enalapril_maleate           = concept_from_mapping ('PIH','9230');
set @Enalapril                   = concept_from_mapping ('PIH','1242');
set @Hydrochlorothiazide_Losartan = concept_from_mapping ('PIH','13740');
set @Losartan                    = concept_from_mapping ('PIH','6769');
set @Valsartan                   = concept_from_mapping ('PIH','10601');
set @Lisinopril                  = concept_from_mapping ('PIH','3183');

UPDATE echo_summary_table t
SET t.ace_inhibitor = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id
	AND d.drug_concept IN (@Enalapril_maleate, @Enalapril, @Hydrochlorothiazide_Losartan,
	                       @Losartan, @Valsartan, @Lisinopril));

-- ########### other heart failure drugs ###########
set @Spironolactone            = concept_from_mapping ('PIH','4061');
set @Hydralazine_hydrochloride = concept_from_mapping ('PIH','9084');
set @Isosorbide_dinitrate      = concept_from_mapping ('PIH','3428');

UPDATE echo_summary_table t
SET t.spironolactone = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept = @Spironolactone);

UPDATE echo_summary_table t
SET t.hydralazine_hydrochloride = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept = @Hydralazine_hydrochloride);

UPDATE echo_summary_table t
SET t.isosorbide_dinitrate = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id AND d.drug_concept = @Isosorbide_dinitrate);

-- ########### diuretic ###########
set @hydrochlorothiazide = concept_from_mapping ('PIH','1243');
set @LASIX               = concept_from_mapping ('PIH','99');

UPDATE echo_summary_table t
SET t.diuretic = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id
	AND d.drug_concept IN (@hydrochlorothiazide, @LASIX));

-- ########### calcium channel blocker ###########
set @Amlodipine_besylate = concept_from_mapping ('PIH','9083');
set @Nifedipine          = concept_from_mapping ('PIH','250');

UPDATE echo_summary_table t
SET t.calcium_channel_blocker = EXISTS (SELECT 1 FROM temp_echo_dispensed d
	WHERE d.patient_id = t.patient_id
	AND d.drug_concept IN (@Amlodipine_besylate, @Nifedipine));

-- ############## Follow Up Echo ################################

UPDATE echo_summary_table t 
SET t.follow_up_echo = CASE WHEN period_diff(date_format(echo_date_most_recent , '%Y%m'), date_format(echo_date_prior, '%Y%m')) < 24 THEN TRUE ELSE FALSE END;

-- ############## bp Symbolic most recent #######################################
UPDATE echo_summary_table t 
SET t.bp_systolic_most_recent =(
SELECT obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_5085)
FROM t_encounter_rank ver  
WHERE erank=1
AND patient_id=t.patient_id);

-- ############## bp diastolic most recent #######################################
UPDATE echo_summary_table t 
SET t.bp_diastolic_most_recent  =(
SELECT obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_5086)
FROM t_encounter_rank ver  
WHERE erank=1
AND patient_id=t.patient_id);

-- ############### dm1, dm2 #################################################################
set @type_1_diabetes = concept_from_mapping ('PIH','6691');
set @diagnosis = concept_from_mapping ('PIH','3064');
set @diabetes_set = concept_from_mapping ('PIH','11501');
set @type_2_diabetes = concept_from_mapping ('PIH','6692');
set @type_2_diabetes_oral_hypoglycemic = concept_from_mapping ('PIH','12228');
set @type_2_diabetes_insulin_dependant = concept_from_mapping ('PIH','11943');
set @type_2_diabetes_without_hypoglycemic = concept_from_mapping ('PIH','12227');
set @type_2_diabetes_requiring_insulin = concept_from_mapping ('PIH','12251');

-- diabetes diagnoses of these patients, copied once; members of the diabetes set and its member sets (as concept_in_set)
DROP TEMPORARY TABLE IF EXISTS temp_echo_diabetes_set;
CREATE TEMPORARY TABLE temp_echo_diabetes_set (concept_id int primary key);
INSERT IGNORE INTO temp_echo_diabetes_set(concept_id)
SELECT cs.concept_id FROM concept_set cs WHERE cs.concept_set = @diabetes_set;
INSERT IGNORE INTO temp_echo_diabetes_set(concept_id)
SELECT cs2.concept_id FROM concept_set cs INNER JOIN concept_set cs2 ON cs2.concept_set = cs.concept_id WHERE cs.concept_set = @diabetes_set;

DROP TEMPORARY TABLE IF EXISTS temp_echo_dm_obs;
CREATE TEMPORARY TABLE temp_echo_dm_obs AS
SELECT o.obs_id, o.person_id, o.value_coded, o.obs_datetime
FROM obs o
INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
INNER JOIN temp_echo_diabetes_set ds ON ds.concept_id = o.value_coded
WHERE o.voided = 0
AND o.concept_id = @diagnosis;
create index temp_echo_dm_obs_pi on temp_echo_dm_obs(person_id, obs_datetime, obs_id);

UPDATE echo_summary_table t 
SET t.dm1 =(
		SELECT 
		CASE WHEN value_coded =@type_1_diabetes THEN TRUE ELSE FALSE END
						from temp_echo_dm_obs o2
		            where o2.person_id =  t.patient_id
		                ORDER BY o2.obs_datetime DESC, o2.obs_id DESC
		                LIMIT 1
		                );
		               
UPDATE echo_summary_table t 
SET t.dm2 =(
		SELECT 
				CASE WHEN value_coded IN (@type_2_diabetes,
													@type_2_diabetes_oral_hypoglycemic,
													@type_2_diabetes_insulin_dependant,
													@type_2_diabetes_without_hypoglycemic,
													@type_2_diabetes_requiring_insulin
													) THEN TRUE ELSE FALSE END 
					from temp_echo_dm_obs o2
		            where o2.person_id =  t.patient_id
		                ORDER BY o2.obs_datetime DESC, o2.obs_id DESC
		                LIMIT 1
		           );

		          
UPDATE echo_summary_table 
SET dm1=FALSE
WHERE dm1 IS NULL ;

UPDATE echo_summary_table 
SET dm2=FALSE
WHERE dm2 IS NULL ;

-- ################# Hypertension ####################################################

set @pre_hypertension = concept_from_mapping('PIH','12697');
set @mild_hypertension = concept_from_mapping('PIH','12698');
set @hypertensive_crisis = concept_from_mapping('PIH','8885');
set @hypertension = concept_from_mapping('PIH','903');
set @uncontrolled_hypertension = concept_from_mapping('PIH','12629');
set @severe_uncontrolled_hypertension= concept_from_mapping('PIH','12634');

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0
	AND o.concept_id = @diagnosis
	AND o.value_coded in (@pre_hypertension,@mild_hypertension,@hypertensive_crisis,@hypertension,@uncontrolled_hypertension,@severe_uncontrolled_hypertension)) x ON x.person_id = t.patient_id
SET t.hypertension = TRUE;

UPDATE echo_summary_table 
SET hypertension=FALSE WHERE hypertension IS NULL;

-- ################# asthma ####################################################

set @intermittent_asthma = concept_from_mapping('PIH','7401');
set @moderate_persistent_asthma = concept_from_mapping('PIH','7400');
set @severe_persistent_asthma = concept_from_mapping('PIH','7402');
set @mild_persistent_asthma = concept_from_mapping('PIH','7403');
set @severe_uncontrolled_asthma = concept_from_mapping('PIH','7404');
set @asthma = concept_from_mapping('PIH','5');
set @severe_asthma = concept_from_mapping('PIH','13541');
set @asthma_exacerbation = concept_from_mapping('PIH','4');
set @mild_intermittent_asthma = concept_from_mapping('PIH','7953');
set @asthma_night_symptoms = concept_from_mapping('PIH','11731');

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0
	AND o.concept_id = @diagnosis
	AND o.value_coded in (@intermittent_asthma,	@moderate_persistent_asthma,	@severe_persistent_asthma,	@mild_persistent_asthma,	@severe_uncontrolled_asthma,	@asthma,	@severe_asthma,	@asthma_exacerbation,	@mild_intermittent_asthma,	@asthma_night_symptoms)) x ON x.person_id = t.patient_id
SET t.asthma = TRUE;

UPDATE echo_summary_table 
SET asthma=FALSE WHERE asthma IS NULL;


-- ################# sickle_cell ####################################################
set @sickle_cell_anemia = concept_from_mapping('PIH','7908');
set @sickle_cell_anemia_with_crisis = concept_from_mapping('PIH','8573');
set @sickle_cell_anemia_without_crisis = concept_from_mapping('PIH','8570');

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0
	AND o.concept_id = @diagnosis
	AND o.value_coded in (@sickle_cell_anemia,  @sickle_cell_anemia_with_crisis, @sickle_cell_anemia_without_crisis)) x ON x.person_id = t.patient_id
SET t.sickle_cell = TRUE;

UPDATE echo_summary_table 
SET sickle_cell=FALSE WHERE sickle_cell IS NULL;


-- ################# copd ####################################################
set @copd = concept_from_mapping('PIH','3716');

UPDATE echo_summary_table t
INNER JOIN (SELECT DISTINCT o.person_id FROM obs o
	INNER JOIN temp_echo_latest l ON l.patient_id = o.person_id
	WHERE o.voided = 0
	AND o.concept_id = @diagnosis
	AND o.value_coded = @copd) x ON x.person_id = t.patient_id
SET t.copd = TRUE;

UPDATE echo_summary_table 
SET copd=FALSE WHERE copd IS NULL;

-- ############ ncd_comorbidity ################################################
UPDATE echo_summary_table t
SET t.ncd_comorbidity = CASE WHEN (dm1 IS TRUE
                                   OR dm2 IS TRUE
                                   OR hypertension IS TRUE
                                   OR asthma IS TRUE
                                   OR sickle_cell IS TRUE
                                   OR copd IS TRUE)
                             THEN TRUE ELSE FALSE END;
DROP TABLE patient_echo_encounters;

SELECT 
patient_id , 
emrid , 
age ,
sex ,
department ,
commune ,
section_communal ,
locality ,
heart_failure ,
echo_date_most_recent ,
echo_date_prior ,
total_echos ,
lvsf_most_recent ,
lvsf_prior ,
lvsf_change ,
mitral_stenosis,
nyha_class_most_recent ,
cardiomyopathy ,
beta_blocker_atenolol ,
beta_blocker_metoprolol ,
beta_blocker_carvedilol ,
ace_inhibitor ,
penicillin ,
spironolactone ,
hydralazine_hydrochloride ,
isosorbide_dinitrate ,
diuretic ,
calcium_channel_blocker ,
follow_up_echo ,
bp_systolic_most_recent ,
bp_diastolic_most_recent ,
ncd_comorbidity ,
dm1,
dm2,
hypertension ,
asthma ,
sickle_cell ,
copd
FROM echo_summary_table;
