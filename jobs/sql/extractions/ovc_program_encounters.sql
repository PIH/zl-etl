### This report is a row per encounter report.
### if there is an ovc encounter and the encounter is within the program dates then this is will show up in the report
### If there is an ovc encounter (ovc followup with no ovc initial enocunter) but no program, this will show up too.

SET sql_safe_updates = 0;
set @partition = '${partitionNum}';
SET @ovc_followup_encounter_type = ENCOUNTER_TYPE('OVC Follow-up');
SET @ovc_initial_encounter_type = ENCOUNTER_TYPE('OVC Intake');

## temp tables
DROP TEMPORARY TABLE IF EXISTS ovc_encounters;
DROP TEMPORARY TABLE IF EXISTS temp_ovc_patient_program;

## patient program table
CREATE TEMPORARY TABLE temp_ovc_patient_program
(
    patient_id                      INT,
    patient_program_id              INT,
    encounter_id                    INT,
    encounter_date                  DATE,
    date_entered                    DATETIME,
    user_entered                    VARCHAR(50),
    date_enrolled                   DATE,
    date_completed                  DATE,
    hiv_status                      VARCHAR(255),
    hiv_test_date                   DATE,
    services                        TEXT,
    other_services                  VARCHAR(255),
    location_id                     INT,
    outcome_concept_id              INT,
    program_outcome                 VARCHAR(255),
    state                           INT,
    program_status                  VARCHAR(255),
    patient_state_id                INT,
    program_status_start_date       DATE,
    program_status_end_date         DATE,
    program_date_created            DATETIME,
    index_asc_hiv_status            INT,
    index_desc_hiv_status           INT,
    index_asc_program_status        INT,
    index_desc_program_status       INT,
    index_asc_enrollment            INT,
    index_desc_enrollment           INT
);

SET @ovc_program = (SELECT program_id FROM program WHERE uuid='e1b2f0b5-6d56-4500-8523-0ba71e75d897');

INSERT INTO temp_ovc_patient_program (patient_id, patient_program_id, location_id, date_enrolled, date_completed, outcome_concept_id, program_outcome, program_date_created)
SELECT patient_id, patient_program_id, location_id, date_enrolled, date_completed, outcome_concept_id, CONCEPT_NAME(outcome_concept_id, 'en'), date_created
    FROM patient_program
    WHERE voided=0
    AND program_id = @ovc_program;
CREATE INDEX temp_ovc_patient_program_ppi ON temp_ovc_patient_program(patient_program_id);
CREATE INDEX temp_ovc_patient_program_pi ON temp_ovc_patient_program(patient_id);

## Delete test patients
DELETE FROM temp_ovc_patient_program WHERE
patient_id IN (
               SELECT
                      a.person_id
                      FROM person_attribute a
                      INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
                      AND a.value = 'true' AND t.name = 'Test Patient'
               );

##### ovc encounters
CREATE TEMPORARY TABLE ovc_encounters
(
    person_id                       INT,
    patient_program_id              INT,
    encounter_id                    INT,
    encounter_date                  DATE,
    date_entered                    DATETIME,
    user_entered                    VARCHAR(50),
    ovc_program_enrollment_date     DATE,
    ovc_program_completion_date     DATE,
    hiv_status                      VARCHAR(255),
    hiv_test_date                   DATE,
    services                        TEXT,
    other_services                  VARCHAR(255),
    location_id                     INT,
    outcome_concept_id              INT,
    program_outcome                 VARCHAR(255),
    state                           INT,
    program_status                  VARCHAR(255),
    patient_state_id                INT,
    program_status_start_date       DATE,
    program_status_end_date         DATE,
    program_date_created            DATETIME,
    index_asc_hiv_status            INT,
    index_desc_hiv_status           INT,
    index_asc_program_status        INT,
    index_desc_program_status       INT,
    index_asc_enrollment            INT,
    index_desc_enrollment           INT
);

INSERT INTO ovc_encounters (person_id, encounter_id, encounter_date, date_entered, user_entered)
(
SELECT o.person_id, o.encounter_id, DATE(e.encounter_datetime), e.date_created, IFNULL(u.username, u.system_id)
FROM obs o INNER JOIN encounter e ON e.patient_id = o.person_id AND o.encounter_id = e.encounter_id AND e.encounter_type IN (@ovc_initial_encounter_type, @ovc_followup_encounter_type) AND o.voided = 0
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE e.voided = 0 GROUP BY o.encounter_id
);
CREATE INDEX ovc_encounters_ei ON ovc_encounters(encounter_id);

# services
SET @c_pih_service_or_program = CONCEPT_FROM_MAPPING('PIH', 'Service or program');
DROP TEMPORARY TABLE IF EXISTS temp_ovc_services;
CREATE TEMPORARY TABLE temp_ovc_services (encounter_id INT PRIMARY KEY, services TEXT)
SELECT o.encounter_id, GROUP_CONCAT(CONCEPT_NAME(o.value_coded, 'en') ORDER BY o.obs_id) services
FROM obs o INNER JOIN ovc_encounters ovc ON ovc.encounter_id = o.encounter_id
WHERE o.concept_id = @c_pih_service_or_program AND o.voided = 0
GROUP BY o.encounter_id;
UPDATE ovc_encounters ovc INNER JOIN temp_ovc_services s ON s.encounter_id = ovc.encounter_id SET ovc.services = s.services;

# each question's latest entered obs in the encounter (highest obs_id), so the UPDATEs below match one row (P10)
SET @other_services = CONCEPT_FROM_MAPPING('PIH', 'Service or program non-coded');
SET @hiv_status = CONCEPT_FROM_MAPPING('CIEL', '1169');
SET @hiv_test_date = CONCEPT_FROM_MAPPING('PIH', 'HIV TEST DATE');
DROP TEMPORARY TABLE IF EXISTS temp_ovc_latest_obs;
CREATE TEMPORARY TABLE temp_ovc_latest_obs (encounter_id INT, concept_id INT, obs_id INT, INDEX (encounter_id, concept_id))
SELECT o.encounter_id, o.concept_id, MAX(o.obs_id) AS obs_id
FROM obs o INNER JOIN ovc_encounters ovc ON ovc.encounter_id = o.encounter_id
WHERE o.concept_id IN (@other_services, @hiv_status, @hiv_test_date)
AND o.voided = 0
GROUP BY o.encounter_id, o.concept_id;

# other service or program
UPDATE ovc_encounters ovc JOIN temp_ovc_latest_obs l ON l.encounter_id = ovc.encounter_id AND l.concept_id = @other_services
JOIN obs o ON o.obs_id = l.obs_id
SET other_services = o.value_text;

# HIV STATUS
UPDATE ovc_encounters ovc JOIN temp_ovc_latest_obs l ON l.encounter_id = ovc.encounter_id AND l.concept_id = @hiv_status
JOIN obs o ON o.obs_id = l.obs_id
SET hiv_status = CONCEPT_NAME(value_coded, 'en');

# Hiv test date
UPDATE ovc_encounters ovc JOIN temp_ovc_latest_obs l ON l.encounter_id = ovc.encounter_id AND l.concept_id = @hiv_test_date
JOIN obs o ON o.obs_id = l.obs_id
SET hiv_test_date = DATE(value_datetime);

# join encounters and completed ovc programs
# an encounter within several programs takes the latest entered one (highest patient_program_id) (P10)
DROP TEMPORARY TABLE IF EXISTS temp_ovc_encounter_program;
CREATE TEMPORARY TABLE temp_ovc_encounter_program (encounter_id INT, patient_program_id INT, INDEX (encounter_id))
SELECT e.encounter_id, MAX(tp.patient_program_id) AS patient_program_id
FROM ovc_encounters e INNER JOIN temp_ovc_patient_program tp ON person_id = patient_id AND e.encounter_date BETWEEN tp.date_enrolled AND tp.date_completed
GROUP BY e.encounter_id;

UPDATE ovc_encounters e INNER JOIN temp_ovc_encounter_program ep ON ep.encounter_id = e.encounter_id
INNER JOIN temp_ovc_patient_program tp ON tp.patient_program_id = ep.patient_program_id
SET e.patient_program_id = tp.patient_program_id,
	e.ovc_program_enrollment_date = tp.date_enrolled,
    e.ovc_program_completion_date = tp.date_completed,
    e.location_id = tp.location_id,
    e.program_outcome = CONCEPT_NAME(tp.outcome_concept_id, 'en');

# join ovc encounters and active ovc programs
# an encounter after several active programs' enrollment takes the latest entered one (highest patient_program_id) (P10)
DROP TEMPORARY TABLE IF EXISTS temp_ovc_encounter_active_program;
CREATE TEMPORARY TABLE temp_ovc_encounter_active_program (encounter_id INT, patient_program_id INT, INDEX (encounter_id))
SELECT e.encounter_id, MAX(tp.patient_program_id) AS patient_program_id
FROM ovc_encounters e INNER JOIN temp_ovc_patient_program tp ON person_id = patient_id AND e.encounter_date >= tp.date_enrolled AND tp.date_completed IS NULL AND e.ovc_program_enrollment_date IS NULL
GROUP BY e.encounter_id;

UPDATE ovc_encounters e INNER JOIN temp_ovc_encounter_active_program ep ON ep.encounter_id = e.encounter_id
INNER JOIN temp_ovc_patient_program tp ON tp.patient_program_id = ep.patient_program_id
SET e.patient_program_id = tp.patient_program_id,
	e.ovc_program_enrollment_date = tp.date_enrolled,
    e.location_id = tp.location_id;
CREATE INDEX ovc_encounters_ppi ON ovc_encounters(patient_program_id);

###### program status
DROP TEMPORARY TABLE IF EXISTS temp_ovc_program_status;
CREATE TEMPORARY TABLE temp_ovc_program_status
(
    patient_id                      INT,
    patient_program_id              INT,
    encounter_id                    INT,
    encounter_date                  DATE,
    date_entered                    DATETIME,
    user_entered                    VARCHAR(50),
    date_enrolled                   DATE,
    date_completed                  DATE,
    hiv_status                      VARCHAR(255),
    hiv_test_date                   DATE,
    services                        TEXT,
    other_services                  VARCHAR(255),
    location_id                     INT,
    outcome_concept_id              INT,
    program_outcome                 VARCHAR(255),
    state                           INT,
    program_status                  VARCHAR(255),
    patient_state_id                INT,
    program_status_start_date       DATE,
    program_status_end_date         DATE,
    program_date_created            DATETIME,
    index_asc_hiv_status            INT,
    index_desc_hiv_status           INT,
    index_asc_program_status        INT,
    index_desc_program_status       INT,
    index_asc_enrollment            INT,
    index_desc_enrollment           INT
);

INSERT INTO temp_ovc_program_status (patient_program_id, state, patient_state_id, program_status_start_date, program_status_end_date)
SELECT patient_program_id, state, patient_state_id, start_date, end_date FROM patient_state WHERE patient_program_id IN (SELECT patient_program_id FROM temp_ovc_patient_program) AND voided = 0;
CREATE INDEX temp_ovc_program_status_ppi ON temp_ovc_program_status(patient_program_id);
CREATE INDEX temp_ovc_program_status_psi ON temp_ovc_program_status(patient_state_id);

# patient_id
UPDATE temp_ovc_program_status top INNER JOIN patient_program pp ON pp.patient_program_id = top.patient_program_id
SET top.patient_id =  pp.patient_id;

## status changes
UPDATE temp_ovc_program_status top INNER JOIN program_workflow_state pws ON pws.program_workflow_state_id = top.state
SET top.program_status =  CONCEPT_NAME(pws.concept_id, 'en') ;

#location
UPDATE temp_ovc_program_status o INNER JOIN temp_ovc_patient_program tp ON o.patient_program_id = tp.patient_program_id
SET o.location_id = tp.location_id;

###### programs with no program statuses
drop temporary table if exists temp_program_no_statuses;
create temporary table temp_program_no_statuses
select
	patient_id,
    patient_program_id,
    encounter_id,
    encounter_date,
    date_entered,
    user_entered,
    date_enrolled,
    date_completed,
    hiv_status,
    hiv_test_date,
    services,
    other_services,
    location_id,
    outcome_concept_id,
    program_outcome,
    state,
    program_status,
    patient_state_id,
    program_status_start_date,
    program_status_end_date,
    program_date_created,
    index_asc_hiv_status,
    index_desc_hiv_status,
    index_asc_program_status,
    index_desc_program_status,
    index_asc_enrollment,
    index_desc_enrollment
from temp_ovc_patient_program where patient_program_id not in (select patient_program_id from temp_ovc_program_status);
CREATE INDEX temp_program_no_statuses_ppi ON temp_program_no_statuses(patient_program_id);

drop temporary table if exists stage_temp_program_no_statuses;
create temporary table stage_temp_program_no_statuses
SELECT patient_program_id FROM temp_program_no_statuses WHERE patient_program_id  IN (
SELECT a.a_ppid FROM (
SELECT tp.patient_program_id a_ppid from ovc_encounters tp
) a );

########## indexes
# program indexes (note this is done on the temp_ovc_patient_program table since its a 1 row per patient program id)
# ordered by date_enrolled (can be null: null sorts first), then patient_program_id (unique per row)
DROP TEMPORARY TABLE IF EXISTS temp_ovc_program_order;
CREATE TEMPORARY TABLE temp_ovc_program_order (INDEX (patient_id, date_enrolled, patient_program_id))
SELECT patient_id, IFNULL(date_enrolled, DATE('1000-01-01')) AS date_enrolled, patient_program_id FROM temp_ovc_patient_program;

### ascending
DROP TEMPORARY TABLE IF EXISTS temp_ovc_program_index_asc;
CREATE TEMPORARY TABLE temp_ovc_program_index_asc
SELECT
        p.patient_program_id,
        p.date_enrolled,
        p.date_completed,
        p.patient_id,
        p.program_date_created,
        (SELECT COUNT(*) FROM temp_ovc_program_order c
         WHERE c.patient_id = p.patient_id
           AND (c.date_enrolled < IFNULL(p.date_enrolled, DATE('1000-01-01'))
                OR (c.date_enrolled = IFNULL(p.date_enrolled, DATE('1000-01-01')) AND c.patient_program_id < p.patient_program_id))) + 1 AS index_asc
FROM temp_ovc_patient_program p;
CREATE INDEX temp_ovc_program_index_asc_ppi ON temp_ovc_program_index_asc(patient_program_id);

## descending
DROP TEMPORARY TABLE IF EXISTS temp_ovc_program_index_desc;
CREATE TEMPORARY TABLE temp_ovc_program_index_desc
SELECT
        p.patient_program_id,
        p.date_enrolled,
        p.patient_id,
        p.program_date_created,
        (SELECT COUNT(*) FROM temp_ovc_program_order c
         WHERE c.patient_id = p.patient_id
           AND (c.date_enrolled > IFNULL(p.date_enrolled, DATE('1000-01-01'))
                OR (c.date_enrolled = IFNULL(p.date_enrolled, DATE('1000-01-01')) AND c.patient_program_id > p.patient_program_id))) + 1 AS index_desc
FROM temp_ovc_patient_program p;
CREATE INDEX temp_ovc_program_index_desc_ppi ON temp_ovc_program_index_desc(patient_program_id);

## adding the above indexes into the ovc_encounters table
UPDATE ovc_encounters o INNER JOIN temp_ovc_program_index_asc top ON o.patient_program_id = top.patient_program_id
SET o.index_asc_enrollment = top.index_asc;

UPDATE ovc_encounters o INNER JOIN temp_ovc_program_index_desc top ON o.patient_program_id = top.patient_program_id
SET o.index_desc_enrollment = top.index_desc;

###### for the below indexes, we have to remove null values since they lead to index miscalcs
# non null hiv status table
DROP TEMPORARY TABLE IF EXISTS temp_non_null_hiv_status;
CREATE TEMPORARY TABLE temp_non_null_hiv_status
SELECT * FROM ovc_encounters WHERE hiv_status IS NOT NULL AND ovc_program_enrollment_date IS NOT NULL AND encounter_date IS NOT NULL;

# Each program's encounters are ordered by encounter_date, encounter_id. The index starts at 1 on the program's first
# encounter and goes up by 1 on each encounter whose hiv_status differs from the encounter before it.
# Ascending counts from the first encounter, descending from the last.
DROP TEMPORARY TABLE IF EXISTS temp_hiv_order;
CREATE TEMPORARY TABLE temp_hiv_order (INDEX (patient_program_id, encounter_date, encounter_id))
SELECT patient_program_id, encounter_date, encounter_id, hiv_status FROM temp_non_null_hiv_status;

# hiv_status of the encounter before (previous_asc) and after (previous_desc), null if none
DROP TEMPORARY TABLE IF EXISTS temp_hiv_changes;
CREATE TEMPORARY TABLE temp_hiv_changes
SELECT t.patient_program_id, t.encounter_date, t.encounter_id, t.hiv_status,
    (SELECT c.hiv_status FROM temp_hiv_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND (c.encounter_date < t.encounter_date
            OR (c.encounter_date = t.encounter_date AND c.encounter_id < t.encounter_id))
     ORDER BY c.encounter_date DESC, c.encounter_id DESC
     LIMIT 1) AS previous_asc,
    t.hiv_status AS previous_desc -- same type, set below
FROM temp_non_null_hiv_status t;

UPDATE temp_hiv_changes t SET t.previous_desc =
    (SELECT c.hiv_status FROM temp_hiv_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND (c.encounter_date > t.encounter_date
            OR (c.encounter_date = t.encounter_date AND c.encounter_id > t.encounter_id))
     ORDER BY c.encounter_date ASC, c.encounter_id ASC
     LIMIT 1);

CREATE INDEX temp_hiv_changes_ei ON temp_hiv_changes (encounter_id);

# change rows: no encounter before, or a different hiv_status (hiv_status is never null here)
DROP TEMPORARY TABLE IF EXISTS temp_hiv_change_order;
CREATE TEMPORARY TABLE temp_hiv_change_order (INDEX (patient_program_id, encounter_date, encounter_id))
SELECT patient_program_id, encounter_date, encounter_id,
    NOT (previous_asc <=> hiv_status) AS change_asc,
    NOT (previous_desc <=> hiv_status) AS change_desc
FROM temp_hiv_changes;

## adding the above indexes into the ovc_encounters table
UPDATE ovc_encounters o INNER JOIN temp_hiv_changes t ON o.encounter_id = t.encounter_id
SET o.index_asc_hiv_status =
    (SELECT COUNT(*) FROM temp_hiv_change_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND c.change_asc = 1
       AND (c.encounter_date < t.encounter_date
            OR (c.encounter_date = t.encounter_date AND c.encounter_id <= t.encounter_id)));

UPDATE ovc_encounters o INNER JOIN temp_hiv_changes t ON o.encounter_id = t.encounter_id
SET o.index_desc_hiv_status =
    (SELECT COUNT(*) FROM temp_hiv_change_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND c.change_desc = 1
       AND (c.encounter_date > t.encounter_date
            OR (c.encounter_date = t.encounter_date AND c.encounter_id >= t.encounter_id)));

######## program status indexes
# Each program's states are ordered by program_status_start_date (null first), patient_state_id. The index starts at 1
# on the program's first state and goes up by 1 on each state that differs from the state before it.
# Ascending counts from the first state, descending from the last.
DROP TEMPORARY TABLE IF EXISTS temp_program_status_order;
CREATE TEMPORARY TABLE temp_program_status_order (INDEX (patient_program_id, program_status_start_date, patient_state_id))
SELECT patient_program_id, IFNULL(program_status_start_date, DATE('1000-01-01')) AS program_status_start_date, patient_state_id, state
FROM temp_ovc_program_status;

# state before (previous_asc) and after (previous_desc), null if none
DROP TEMPORARY TABLE IF EXISTS temp_program_status_changes;
CREATE TEMPORARY TABLE temp_program_status_changes
SELECT t.patient_program_id, IFNULL(t.program_status_start_date, DATE('1000-01-01')) AS program_status_start_date, t.patient_state_id, t.state,
    (SELECT c.state FROM temp_program_status_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND (c.program_status_start_date < IFNULL(t.program_status_start_date, DATE('1000-01-01'))
            OR (c.program_status_start_date = IFNULL(t.program_status_start_date, DATE('1000-01-01')) AND c.patient_state_id < t.patient_state_id))
     ORDER BY c.program_status_start_date DESC, c.patient_state_id DESC
     LIMIT 1) AS previous_asc,
    t.state AS previous_desc -- same type, set below
FROM temp_ovc_program_status t;

UPDATE temp_program_status_changes t SET t.previous_desc =
    (SELECT c.state FROM temp_program_status_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND (c.program_status_start_date > t.program_status_start_date
            OR (c.program_status_start_date = t.program_status_start_date AND c.patient_state_id > t.patient_state_id))
     ORDER BY c.program_status_start_date ASC, c.patient_state_id ASC
     LIMIT 1);

CREATE INDEX temp_program_status_changes_psi ON temp_program_status_changes (patient_state_id);

# change rows: no state before, or a different state (patient_state.state is never null)
DROP TEMPORARY TABLE IF EXISTS temp_program_status_change_order;
CREATE TEMPORARY TABLE temp_program_status_change_order (INDEX (patient_program_id, program_status_start_date, patient_state_id))
SELECT patient_program_id, program_status_start_date, patient_state_id,
    NOT (previous_asc <=> state) AS change_asc,
    NOT (previous_desc <=> state) AS change_desc
FROM temp_program_status_changes;

## adding the above indexes into the program status table
UPDATE temp_ovc_program_status o INNER JOIN temp_program_status_changes t ON o.patient_state_id = t.patient_state_id
SET o.index_asc_program_status =
    (SELECT COUNT(*) FROM temp_program_status_change_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND c.change_asc = 1
       AND (c.program_status_start_date < t.program_status_start_date
            OR (c.program_status_start_date = t.program_status_start_date AND c.patient_state_id <= t.patient_state_id)));

UPDATE temp_ovc_program_status o INNER JOIN temp_program_status_changes t ON o.patient_state_id = t.patient_state_id
SET o.index_desc_program_status =
    (SELECT COUNT(*) FROM temp_program_status_change_order c
     WHERE c.patient_program_id = t.patient_program_id
       AND c.change_desc = 1
       AND (c.program_status_start_date > t.program_status_start_date
            OR (c.program_status_start_date = t.program_status_start_date AND c.patient_state_id >= t.patient_state_id)));

UPDATE temp_ovc_program_status o INNER JOIN temp_ovc_program_index_asc top ON o.patient_program_id = top.patient_program_id
SET o.index_asc_enrollment = top.index_asc,
	o.date_enrolled = top.date_enrolled,
    o.date_completed = top.date_completed;

UPDATE temp_ovc_program_status o INNER JOIN temp_ovc_program_index_desc top ON o.patient_program_id = top.patient_program_id
SET o.index_desc_enrollment = top.index_desc;

# indexes for temp_program_no_statuses_encounters table
UPDATE temp_program_no_statuses o INNER JOIN temp_ovc_program_index_asc top ON o.patient_program_id = top.patient_program_id
SET o.index_asc_enrollment = top.index_asc;

UPDATE temp_program_no_statuses o INNER JOIN temp_ovc_program_index_desc top ON o.patient_program_id = top.patient_program_id
SET o.index_desc_enrollment = top.index_desc;

######
# remove duplicates
drop temporary table if exists temp_program_no_statuses_encounters;
create temporary table temp_program_no_statuses_encounters
select
	o.patient_id,
    o.patient_program_id,
    o.encounter_id,
    o.encounter_date,
    o.date_entered,
    o.user_entered,
    o.date_enrolled,
    o.date_completed,
    o.hiv_status,
    o.hiv_test_date,
    o.services,
    o.other_services,
    o.location_id,
    o.outcome_concept_id,
    o.program_outcome,
    o.state,
    o.program_status,
    o.patient_state_id,
    o.program_status_start_date,
    o.program_status_end_date,
    o.program_date_created,
    o.index_asc_hiv_status,
    o.index_desc_hiv_status,
    o.index_asc_program_status,
    o.index_desc_program_status,
    o.index_asc_enrollment,
    o.index_desc_enrollment
from temp_program_no_statuses o where patient_program_id not in (select patient_program_id from stage_temp_program_no_statuses);

### final table
### Join encounters and program statuses and programs with no encounters or statuses
drop temporary table if exists temp_ovc_program_status_encounters;
create temporary table temp_ovc_program_status_encounters
select * from ovc_encounters
union all
select * from temp_ovc_program_status
union all
select * from temp_program_no_statuses_encounters;

# emr_id, once per patient
DROP TEMPORARY TABLE IF EXISTS temp_emrids;
CREATE TEMPORARY TABLE temp_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_emrids(patient_id) SELECT DISTINCT person_id FROM temp_ovc_program_status_encounters WHERE person_id IS NOT NULL;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
DROP TEMPORARY TABLE IF EXISTS temp_emrids_candidates;
CREATE TEMPORARY TABLE temp_emrids_candidates (INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM temp_emrids t
INNER JOIN patient_identifier i ON i.patient_id = t.patient_id AND i.voided = 0
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND pit.name = 'ZL EMR ID';
UPDATE temp_emrids t SET emr_id = (SELECT c.identifier FROM temp_emrids_candidates c WHERE c.patient_id = t.patient_id
                           ORDER BY c.preferred DESC, c.date_created DESC, c.patient_identifier_id DESC LIMIT 1);

###### Final query #######
SELECT
	i.emr_id AS `ZLEMR(person_id)`,
	patient_program_id,
	l.name AS `LOCATION_NAME(location_id)`,
	concat(@partition,'-',encounter_id),
	encounter_date,
    date_entered,
    user_entered,
	ovc_program_enrollment_date,
	ovc_program_completion_date,
	program_status_start_date,
	program_status_end_date,
	program_status,
	program_outcome,
	hiv_test_date,
	hiv_status,
	services,
	other_services,
	index_asc_hiv_status,
	index_desc_hiv_status,
	index_asc_program_status,
	index_desc_program_status,
	index_asc_enrollment,
	index_desc_enrollment
 FROM temp_ovc_program_status_encounters t
 LEFT OUTER JOIN temp_emrids i ON i.patient_id = t.person_id
 LEFT OUTER JOIN location l ON l.location_id = t.location_id
 ORDER BY person_id, patient_program_id, state, encounter_date;
