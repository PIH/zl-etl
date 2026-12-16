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

set @c_pih_type_of_hum_visit = concept_from_mapping('PIH', 'Type of HUM visit');
set @c_pih_anc_visit = concept_from_mapping('PIH', 'ANC VISIT');

-- Return latest encounters for antenatal visit
-- pregnancy_id numbers the rows 1..n (auto increment), in the order of the insert: encounter_id, then obs_id
INSERT INTO temp_mch_pregnancy (encounter_id, patient_id)
SELECT
    o.encounter_id,
    o.person_id
-- The latest encounters are a join, not "encounter_id IN (...)": MySQL 8 runs that IN as a dependent
-- subquery, grouping all the MCH encounters again for each obs row (minutes on Hinche instead of seconds).
FROM obs o
INNER JOIN (
    SELECT MAX(encounter_id) AS encounter_id
    FROM encounter
    WHERE encounter_type = @mch_encounter AND voided = 0
    GROUP BY patient_id
) latest ON latest.encounter_id = o.encounter_id
WHERE o.concept_id = @c_pih_type_of_hum_visit
  AND o.voided = 0
  AND o.value_coded = @c_pih_anc_visit
ORDER BY o.encounter_id, o.obs_id;

CREATE INDEX temp_mch_pregnancy_eid ON temp_mch_pregnancy(encounter_id);
CREATE INDEX temp_mch_pregnancy_pid ON temp_mch_pregnancy(patient_id);

-- ZL EMR ID as zlemr() picks it, once per patient
-- (candidate rows copied once into an indexed temp table, one picked per key with the function's order)
drop temporary table if exists temp_mch_pregnancy_emrids;
create temporary table temp_mch_pregnancy_emrids
select b.patient_id as pick_key, b.patient_identifier_id as pick_id, b.preferred, b.date_created
from patient_identifier b
inner join patient_identifier_type pit on pit.patient_identifier_type_id = b.identifier_type
inner join (select distinct patient_id as pick_key from temp_mch_pregnancy) t on t.pick_key = b.patient_id
where b.voided = 0 and (pit.name = 'ZL EMR ID' or pit.uuid = 'ZL EMR ID');
create index temp_mch_pregnancy_emrids_k on temp_mch_pregnancy_emrids(pick_key, preferred, date_created, pick_id);

drop temporary table if exists temp_mch_pregnancy_emrids_pick;
create temporary table temp_mch_pregnancy_emrids_pick (pick_key int primary key, pick_id int);
insert into temp_mch_pregnancy_emrids_pick (pick_key, pick_id)
select t.pick_key,
    (select c.pick_id from temp_mch_pregnancy_emrids c where c.pick_key = t.pick_key
     order by c.preferred desc, c.date_created desc, c.pick_id desc limit 1)
from (select distinct patient_id as pick_key from temp_mch_pregnancy where patient_id is not null) t;

update temp_mch_pregnancy x
inner join temp_mch_pregnancy_emrids_pick p on p.pick_key = x.patient_id
inner join patient_identifier b on b.patient_identifier_id = p.pick_id
set x.emr_id = b.identifier;

-- the MCH enrollment active on the encounter date, as patient_program_id_from_encounter() picks it:
-- candidate enrollments once, then the latest enrolled per encounter
DROP TEMPORARY TABLE IF EXISTS temp_mch_pregnancy_programs;
CREATE TEMPORARY TABLE temp_mch_pregnancy_programs
SELECT DISTINCT t.encounter_id, pp.patient_program_id, pp.date_enrolled
FROM temp_mch_pregnancy t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN patient_program pp ON pp.patient_id = t.patient_id
    AND pp.program_id = @mch_program
    AND date(pp.date_enrolled) <= date(e.encounter_datetime)
    AND (date(pp.date_completed) >= date(e.encounter_datetime) or pp.date_completed is null);
CREATE INDEX temp_mch_pregnancy_programs_ei ON temp_mch_pregnancy_programs(encounter_id, date_enrolled, patient_program_id);

UPDATE temp_mch_pregnancy t
SET mch_program_id =
    (SELECT p.patient_program_id FROM temp_mch_pregnancy_programs p
     WHERE p.encounter_id = t.encounter_id
     ORDER BY p.date_enrolled DESC, p.patient_program_id DESC LIMIT 1);

UPDATE  temp_mch_pregnancy t inner join encounter e on t.encounter_id = e.encounter_id
    left outer join users u on u.user_id = e.creator
    SET     t.encounter_date = date(e.encounter_datetime), t.date_entered = e.date_created, t.user_entered = ifnull(u.username, u.system_id);

-- the obs of these encounters, read once
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs
SELECT o.obs_id, o.voided, o.obs_group_id, o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric,
       o.value_text, o.value_datetime, o.comments, o.date_created, o.obs_datetime
FROM obs o
INNER JOIN (SELECT DISTINCT encounter_id FROM temp_mch_pregnancy) t ON t.encounter_id = o.encounter_id
WHERE o.voided = 0;

CREATE INDEX temp_obs_ci1 ON temp_obs(encounter_id, concept_id);
CREATE INDEX temp_obs_ci2 ON temp_obs(obs_group_id, concept_id);

set @c_pih_gravidity = concept_from_mapping('PIH', 'GRAVIDITY');
set @c_pih_parity = concept_from_mapping('PIH', 'PARITY');
set @c_pih_number_of_abortions = concept_from_mapping('PIH', 'NUMBER OF ABORTIONS');
set @c_ciel_1825 = concept_from_mapping('CIEL', '1825');
set @c_pih_date_of_last_menstrual_period = concept_from_mapping('PIH', 'DATE OF LAST MENSTRUAL PERIOD');
set @c_pih_estimated_date_of_confinement = concept_from_mapping('PIH', 'ESTIMATED DATE OF CONFINEMENT');
set @c_ciel_163588 = concept_from_mapping('CIEL', '163588');
set @c_ciel_163460 = concept_from_mapping('CIEL', '163460');
set @c_pih_11663 = concept_from_mapping('PIH', '11663');
set @c_ciel_161033 = concept_from_mapping('CIEL', '161033');
set @c_pih_13262 = concept_from_mapping('PIH', '13262');
set @c_ciel_159758 = concept_from_mapping('CIEL', '159758');

UPDATE temp_mch_pregnancy t SET gravidity = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_gravidity);

UPDATE temp_mch_pregnancy t SET parity = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_parity);

UPDATE temp_mch_pregnancy t SET num_abortions = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_pih_number_of_abortions);

UPDATE temp_mch_pregnancy t SET num_living_children = obs_value_numeric_from_temp_using_concept_id(encounter_id, @c_ciel_1825);

UPDATE temp_mch_pregnancy t SET last_period_date = obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_date_of_last_menstrual_period);

UPDATE temp_mch_pregnancy t SET expected_delivery_date = obs_value_datetime_from_temp_using_concept_id(encounter_id, @c_pih_estimated_date_of_confinement);

UPDATE temp_mch_pregnancy t SET calculated_gestational_age = ROUND(DATEDIFF(t.encounter_date, t.last_period_date)/7, 0);

-- update temp_mch_pregnancy t set calculated_expected_delivery_date =  DATE_ADD(t.last_period_date, INTERVAL 280 DAY);

# Pregnancy history construct
-- each encounter's pregnancy history groups, numbered 0, 1, ... latest entered first (date_created desc, obs_id desc,
-- as obs_id(encounter, 'CIEL','163588', n) numbers them), by counting the groups before each one
DROP TEMPORARY TABLE IF EXISTS temp_mch_pregnancy_history;
CREATE TEMPORARY TABLE temp_mch_pregnancy_history
(
    encounter_id    INT,
    obs_id          INT,
    date_created    DATETIME,
    n               INT,
    birth_order     INT,
    delivery_type   VARCHAR(150),
    outcome         TEXT,
    INDEX (encounter_id, n),
    INDEX (obs_id)
);
INSERT INTO temp_mch_pregnancy_history (encounter_id, obs_id, date_created)
SELECT encounter_id, obs_id, date_created FROM temp_obs WHERE concept_id = @c_ciel_163588;

DROP TEMPORARY TABLE IF EXISTS temp_mch_pregnancy_history_order;
CREATE TEMPORARY TABLE temp_mch_pregnancy_history_order (INDEX (encounter_id, date_created, obs_id))
SELECT encounter_id, obs_id, date_created FROM temp_mch_pregnancy_history;

UPDATE temp_mch_pregnancy_history h
SET h.n = (SELECT count(*) FROM temp_mch_pregnancy_history_order c
           WHERE c.encounter_id = h.encounter_id
           AND (c.date_created > h.date_created OR (c.date_created = h.date_created AND c.obs_id > h.obs_id)));

-- the group members, as obs_from_group_id_value_numeric() and obs_from_group_id_value_coded_list() read them
UPDATE temp_mch_pregnancy_history h
SET h.birth_order =
        (SELECT o.value_numeric FROM temp_obs o WHERE o.obs_group_id = h.obs_id AND o.concept_id = @c_ciel_163460
         ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);

UPDATE temp_mch_pregnancy_history h
SET h.delivery_type =
        (SELECT group_concat(DISTINCT concept_name(o.value_coded, 'en') ORDER BY concept_name(o.value_coded, 'en') SEPARATOR ' | ')
         FROM temp_obs o WHERE o.obs_group_id = h.obs_id AND o.concept_id = @c_pih_11663);

UPDATE temp_mch_pregnancy_history h
SET h.outcome =
        (SELECT group_concat(DISTINCT concept_name(o.value_coded, 'en') ORDER BY concept_name(o.value_coded, 'en') SEPARATOR ' | ')
         FROM temp_obs o WHERE o.obs_group_id = h.obs_id AND o.concept_id = @c_ciel_161033);

UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 0
SET pregnancy_1_birth_order = h.birth_order, pregnancy_1_delivery_type = h.delivery_type, pregnancy_1_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 1
SET pregnancy_2_birth_order = h.birth_order, pregnancy_2_delivery_type = h.delivery_type, pregnancy_2_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 2
SET pregnancy_3_birth_order = h.birth_order, pregnancy_3_delivery_type = h.delivery_type, pregnancy_3_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 3
SET pregnancy_4_birth_order = h.birth_order, pregnancy_4_delivery_type = h.delivery_type, pregnancy_4_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 4
SET pregnancy_5_birth_order = h.birth_order, pregnancy_5_delivery_type = h.delivery_type, pregnancy_5_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 5
SET pregnancy_6_birth_order = h.birth_order, pregnancy_6_delivery_type = h.delivery_type, pregnancy_6_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 6
SET pregnancy_7_birth_order = h.birth_order, pregnancy_7_delivery_type = h.delivery_type, pregnancy_7_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 7
SET pregnancy_8_birth_order = h.birth_order, pregnancy_8_delivery_type = h.delivery_type, pregnancy_8_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 8
SET pregnancy_9_birth_order = h.birth_order, pregnancy_9_delivery_type = h.delivery_type, pregnancy_9_outcome = h.outcome;
UPDATE temp_mch_pregnancy t INNER JOIN temp_mch_pregnancy_history h ON h.encounter_id = t.encounter_id AND h.n = 9
SET pregnancy_10_birth_order = h.birth_order, pregnancy_10_delivery_type = h.delivery_type, pregnancy_10_outcome = h.outcome;

UPDATE temp_mch_pregnancy t SET pmtct_club = obs_value_coded_list_from_temp_using_concept_id(t.encounter_id, @c_pih_13262, 'en');
UPDATE temp_mch_pregnancy t SET  delivery_location_plan = obs_value_coded_list_from_temp_using_concept_id(t.encounter_id, @c_ciel_159758, 'en');

-- Sets visit_id from the encounter.
update temp_mch_pregnancy t
inner join encounter e on e.encounter_id = t.encounter_id
set t.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
update temp_mch_pregnancy t
inner join encounter e on e.encounter_id = t.encounter_id
inner join locations l on l.location_id = e.location_id
set t.site = l.site;

CREATE INDEX temp_mch_pregnancy_vi ON temp_mch_pregnancy(visit_id);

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
