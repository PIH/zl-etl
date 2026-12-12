SET sql_safe_updates = 0;
set @partition = '${partitionNum}';
SET @mch_encounter = (SELECT encounter_type_id FROM encounter_type WHERE uuid = 'd83e98fd-dc7b-420f-aa3f-36f648b4483d');
set @mch_program = (select program_id from program where uuid = '41a2715e-8a14-11e8-9a94-a6cf71072f73');

DROP TEMPORARY TABLE IF EXISTS temp_mch_pregnancy;
CREATE TEMPORARY TABLE temp_mch_pregnancy(
    pregnancy_id                    INT AUTO_INCREMENT PRIMARY KEY,
    encounter_id                    INT,
    patient_id                      INT,
    emr_id                          VARCHAR(25),
    mch_program_id                  INT(11),
    encounter_date                  DATE,    
    date_entered                    DATETIME,
    user_entered                    VARCHAR(50),
    visit_id                        int(11),
    visit_location                  varchar(255),
    site                        varchar(255),
    gravidity                       INT,
    parity                          INT,
    num_abortions                   INT,
    num_living_children             INT,
    last_period_date                DATE,
    expected_delivery_date          DATE,
    calculated_gestational_age      DOUBLE,
    pregnancy_1_birth_order         INT,
    pregnancy_1_delivery_type       VARCHAR(150),
    pregnancy_1_outcome             TEXT,
    pregnancy_2_birth_order         INT,
    pregnancy_2_delivery_type       VARCHAR(150),
    pregnancy_2_outcome             TEXT,
    pregnancy_3_birth_order         INT,
    pregnancy_3_delivery_type       VARCHAR(150),
    pregnancy_3_outcome             TEXT,
    pregnancy_4_birth_order         INT,
    pregnancy_4_delivery_type       VARCHAR(150),
    pregnancy_4_outcome             TEXT,
    pregnancy_5_birth_order         INT,
    pregnancy_5_delivery_type       VARCHAR(150),
    pregnancy_5_outcome             TEXT,
    pregnancy_6_birth_order         INT,
    pregnancy_6_delivery_type       VARCHAR(150),
    pregnancy_6_outcome             TEXT,
    pregnancy_7_birth_order         INT,
    pregnancy_7_delivery_type       VARCHAR(150),
    pregnancy_7_outcome             TEXT,
    pregnancy_8_birth_order         INT,
    pregnancy_8_delivery_type       VARCHAR(150),
    pregnancy_8_outcome             TEXT,
    pregnancy_9_birth_order         INT,
    pregnancy_9_delivery_type       VARCHAR(150),
    pregnancy_9_outcome             TEXT,
    pregnancy_10_birth_order        INT,
    pregnancy_10_delivery_type      VARCHAR(150),
    pregnancy_10_outcome            TEXT,
    pmtct_club                      VARCHAR(5),
    delivery_location_plan          VARCHAR(15)
);

-- Return latest encounters for antenatal visit
-- pregnancy_id numbers the rows 1..n (auto increment), in the order of the insert: encounter_id, then obs_id
INSERT INTO temp_mch_pregnancy (encounter_id, patient_id, emr_id)
SELECT
    o.encounter_id,
    o.person_id,
    ZLEMR(o.person_id)
-- The latest encounters are a join, not "encounter_id IN (...)": MySQL 8 runs that IN as a dependent
-- subquery, grouping all the MCH encounters again for each obs row (minutes on Hinche instead of seconds).
FROM obs o
INNER JOIN (
    SELECT MAX(encounter_id) AS encounter_id
    FROM encounter
    WHERE encounter_type = @mch_encounter AND voided = 0
    GROUP BY patient_id
) latest ON latest.encounter_id = o.encounter_id
WHERE o.concept_id = CONCEPT_FROM_MAPPING('PIH', 'Type of HUM visit')
  AND o.voided = 0
  AND o.value_coded = CONCEPT_FROM_MAPPING('PIH', 'ANC VISIT')
ORDER BY o.encounter_id, o.obs_id;

CREATE INDEX temp_mch_pregnancy_eid ON temp_mch_pregnancy(encounter_id);
CREATE INDEX temp_mch_pregnancy_pid ON temp_mch_pregnancy(patient_id);

UPDATE temp_mch_pregnancy t 
SET mch_program_id = patient_program_id_from_encounter(patient_id, @mch_program, encounter_id);


UPDATE  temp_mch_pregnancy t inner join encounter e on t.encounter_id = e.encounter_id
    SET     t.encounter_date = date(e.encounter_datetime), t.date_entered = e.date_created, t.user_entered = username(e.creator);

UPDATE temp_mch_pregnancy t SET gravidity = OBS_VALUE_NUMERIC(encounter_id, 'PIH', 'GRAVIDITY');

UPDATE temp_mch_pregnancy t SET parity = OBS_VALUE_NUMERIC(encounter_id, 'PIH', 'PARITY');

UPDATE temp_mch_pregnancy t SET num_abortions = OBS_VALUE_NUMERIC(encounter_id, 'PIH', 'NUMBER OF ABORTIONS');

UPDATE temp_mch_pregnancy t SET num_living_children = OBS_VALUE_NUMERIC(encounter_id, 'CIEL', '1825');

UPDATE temp_mch_pregnancy t SET last_period_date = OBS_VALUE_DATETIME(encounter_id, 'PIH', 'DATE OF LAST MENSTRUAL PERIOD');

UPDATE temp_mch_pregnancy t SET expected_delivery_date = OBS_VALUE_DATETIME(encounter_id, 'PIH', 'ESTIMATED DATE OF CONFINEMENT');

UPDATE temp_mch_pregnancy t SET calculated_gestational_age = ROUND(DATEDIFF(t.encounter_date, t.last_period_date)/7, 0);

-- update temp_mch_pregnancy t set calculated_expected_delivery_date =  DATE_ADD(t.last_period_date, INTERVAL 280 DAY);

# Pregnancy history construct
UPDATE temp_mch_pregnancy t SET pregnancy_1_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',0),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_1_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',0),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_1_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',0),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_2_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',1),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_2_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',1),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_2_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',1),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_3_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',2),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_3_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',2),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_3_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',2),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_4_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',3),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_4_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',3),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_4_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',3),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_5_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',4),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_5_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',4),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_5_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',4),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_6_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',5),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_6_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',5),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_6_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',5),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_7_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',6),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_7_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',6),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_7_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',6),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_8_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',7),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_8_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',7),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_8_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',7),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_9_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',8),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_9_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',8),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_9_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',8),'CIEL','161033', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_10_birth_order = OBS_FROM_GROUP_ID_VALUE_NUMERIC(OBS_ID(t.encounter_id,'CIEL','163588',9),'CIEL','163460');
UPDATE temp_mch_pregnancy t SET pregnancy_10_delivery_type = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',9),'PIH','11663', 'en');
UPDATE temp_mch_pregnancy t SET pregnancy_10_outcome = OBS_FROM_GROUP_ID_VALUE_CODED_LIST(OBS_ID(t.encounter_id,'CIEL','163588',9),'CIEL','161033', 'en');

UPDATE temp_mch_pregnancy t SET pmtct_club = OBS_VALUE_CODED_LIST(t.encounter_id, 'PIH', '13262', 'en');
UPDATE temp_mch_pregnancy t SET  delivery_location_plan = OBS_VALUE_CODED_LIST(t.encounter_id, 'CIEL', '159758', 'en');

-- Sets visit_id from the encounter.
update temp_mch_pregnancy t
inner join encounter e on e.encounter_id = t.encounter_id
set t.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_mch_pregnancy t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
update temp_mch_pregnancy t
inner join visit v on v.visit_id = t.visit_id
inner join locations l on l.location_id = v.location_id
set t.visit_location = l.location_name,
    t.site = l.location_name;

SELECT
pregnancy_id,
concat(@partition,'-',encounter_id),
concat(@partition, '-', mch_program_id),
emr_id,
encounter_date,
date_entered,
user_entered,
site,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
visit_location,
gravidity,
parity,
num_abortions,
num_living_children,
last_period_date,
expected_delivery_date,
calculated_gestational_age,
pregnancy_1_birth_order,
pregnancy_1_delivery_type,
pregnancy_1_outcome,
pregnancy_2_birth_order,
pregnancy_2_delivery_type,
pregnancy_2_outcome,
pregnancy_3_birth_order,
pregnancy_3_delivery_type,
pregnancy_3_outcome,
pregnancy_4_birth_order,
pregnancy_4_delivery_type,
pregnancy_4_outcome,
pregnancy_5_birth_order,
pregnancy_5_delivery_type,
pregnancy_5_outcome,
pregnancy_6_birth_order,
pregnancy_6_delivery_type,
pregnancy_6_outcome,
pregnancy_7_birth_order,
pregnancy_7_delivery_type,
pregnancy_7_outcome,
pregnancy_8_birth_order,
pregnancy_8_delivery_type,
pregnancy_8_outcome,
pregnancy_9_birth_order,
pregnancy_9_delivery_type,
pregnancy_9_outcome,
pregnancy_10_birth_order,
pregnancy_10_delivery_type,
pregnancy_10_outcome,
pmtct_club,
delivery_location_plan
FROM temp_mch_pregnancy;
