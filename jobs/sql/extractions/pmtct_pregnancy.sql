SET sql_safe_updates = 0;
SET @c_pih_patient_pregnant = CONCEPT_FROM_MAPPING('PIH', 'PATIENT PREGNANT');
SET @pmtct_pregnacy_state = (SELECT program_workflow_state_id FROM program_workflow_state  WHERE retired = 0 AND concept_id = @c_pih_patient_pregnant);
SET @hiv_program_id = (SELECT PROGRAM('HIV'));
SET @initial_pmtct_encounter = ENCOUNTER_TYPE('584124b9-1f10-4757-ba09-91fc9075af92');
SET @followup_pmtct_encounter =  ENCOUNTER_TYPE('95e03e7d-9aeb-4a99-bd7a-94e8591ec2c5');
SET @c_pih_11197 = CONCEPT_FROM_MAPPING('PIH', '11197');
SET @c_ciel_159599 = CONCEPT_FROM_MAPPING('CIEL', '159599');
SET @c_ciel_159758 = CONCEPT_FROM_MAPPING('CIEL', '159758');
SET @c_ciel_1065 = CONCEPT_FROM_MAPPING('CIEL', '1065');
SET @c_pih_referral_or_transfer = CONCEPT_FROM_MAPPING('PIH', 'REFERRAL OR TRANSFER');
SET @c_pih_transfer = CONCEPT_FROM_MAPPING('PIH', 'TRANSFER');
SET @c_ciel_5497 = CONCEPT_FROM_MAPPING('CIEL', '5497');
SET @c_pih_11525 = CONCEPT_FROM_MAPPING('PIH', '11525');
SET @c_pih_13955 = CONCEPT_FROM_MAPPING('PIH', '13955');
SET @c_pih_yes = CONCEPT_FROM_MAPPING('PIH', 'YES');
SET @c_pih_no = CONCEPT_FROM_MAPPING('PIH', 'NO');

# pmtct status is pregnant and the patient is in the HIV program
# patient is active in the hiv program

DROP TEMPORARY TABLE IF EXISTS temp_pmtct_pregnancy;

CREATE TEMPORARY TABLE temp_pmtct_pregnancy (
patient_id                      INT,
zlemr                           VARCHAR(25),
start_date                      DATE, -- date when the pregnancy is reported
patient_program_id              INT,
patient_state_id                INT,
birthdate                       DATE,
age_at_pregnancy                DOUBLE,
age_at_pregnancy_cat            VARCHAR(10),
art_start_date1                 DATETIME,
art_start_date                  DATETIME,
art_start_date_followupform     DATETIME,
has_birthplan                   BIT,
is_active_on_art                BIT,
pmtct_enrollment_date           DATE,
transfer_status                 BIT,
cd4_count_assessed_obs          INT,
cd4_count_assessed              DOUBLE,
health_facility                 VARCHAR(255),
post_test_counseling_date_latest_obs INT,
post_test_counseling_date 		DATETIME,
hiv_known_before_current_pregnancy_latest_obs INT,
hiv_known_before_current_pregnancy BIT,
index_asc                       INT,
index_desc                      INT
);

-- pmtct_enrollment_date is the start date of the same patient_state row (P6)
INSERT INTO temp_pmtct_pregnancy(patient_id, start_date, patient_program_id, patient_state_id, pmtct_enrollment_date)
SELECT patient_id, ps.start_date, pp.patient_program_id, ps.patient_state_id, ps.start_date FROM patient_program pp JOIN patient_state ps ON 
pp.patient_program_id =  ps.patient_program_id
AND pp.voided = 0 AND ps.voided = 0 
AND pp.program_id = @hiv_program_id
AND ps.state = @pmtct_pregnacy_state 
AND pp.date_completed IS NULL;

CREATE INDEX temp_pmtct_pregnancy_pi ON temp_pmtct_pregnancy(patient_id);

-- the patients, with the values looked up once per patient (P6)
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_preg_patient;
CREATE TEMPORARY TABLE temp_pmtct_preg_patient (patient_id INT PRIMARY KEY, zlemr VARCHAR(25));
INSERT INTO temp_pmtct_preg_patient (patient_id) SELECT DISTINCT patient_id FROM temp_pmtct_pregnancy;
-- picked as zlemr() does
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_preg_ids;
CREATE TEMPORARY TABLE temp_pmtct_preg_ids (patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME, patient_identifier_id INT,
  INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type
INNER JOIN temp_pmtct_preg_patient t ON t.patient_id = i.patient_id
WHERE (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
AND i.voided = 0;
UPDATE temp_pmtct_preg_patient t
SET zlemr = (SELECT i.identifier FROM temp_pmtct_preg_ids i WHERE i.patient_id = t.patient_id
             ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_preg_patient p ON p.patient_id = t.patient_id
SET t.zlemr = p.zlemr;

-- age at date_started above
UPDATE temp_pmtct_pregnancy tp
INNER JOIN person p ON p.person_id = tp.patient_id AND p.voided = 0
SET tp.birthdate = p.birthdate;
UPDATE temp_pmtct_pregnancy SET age_at_pregnancy = TIMESTAMPDIFF(YEAR, birthdate, start_date);

-- art start date as the start date of orders with order reason of hiv
-- note this date can also be recorded on the pmtct followup form
UPDATE temp_pmtct_pregnancy tp
INNER JOIN (SELECT o.patient_id, MIN(IFNULL(o.scheduled_date, o.date_activated)) AS art_start_date
            FROM orders o
            INNER JOIN temp_pmtct_preg_patient p ON p.patient_id = o.patient_id
            WHERE o.order_reason = @c_pih_11197
            AND o.voided = 0
            GROUP BY o.patient_id) a ON a.patient_id = tp.patient_id
SET tp.art_start_date1 = a.art_start_date;

# art start date from the followup form
#
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_followup_arv_date_encounter_obsid;
CREATE TEMPORARY TABLE temp_pmtct_followup_arv_date_encounter_obsid(
patient_id      INT,
encounter_id    INT,
arv_date_obs_id INT
);

INSERT INTO temp_pmtct_followup_arv_date_encounter_obsid (patient_id, encounter_id)
SELECT patient_id, encounter_id FROM encounter WHERE 
encounter_type = @followup_pmtct_encounter AND voided = 0 GROUP BY encounter_id;
CREATE INDEX temp_pmtct_followup_arv_date_encounter_obsid_ei ON temp_pmtct_followup_arv_date_encounter_obsid(encounter_id);

-- the latest entered ART start date obs (highest obs_id) of each followup encounter, in one pass (P6)
UPDATE temp_pmtct_followup_arv_date_encounter_obsid t
INNER JOIN (SELECT o.encounter_id, MAX(o.obs_id) AS obs_id
            FROM obs o
            INNER JOIN encounter e ON e.encounter_id = o.encounter_id AND e.encounter_type = @followup_pmtct_encounter AND e.voided = 0
            WHERE o.voided = 0 AND o.concept_id = @c_ciel_159599
            GROUP BY o.encounter_id) l ON l.encounter_id = t.encounter_id
SET t.arv_date_obs_id = l.obs_id;

DROP TEMPORARY TABLE IF EXISTS temp_pmtct_followup_encounter;
CREATE TEMPORARY TABLE temp_pmtct_followup_encounter(
patient_id INT,
arv_date_obs_id INT,
art_start_date_followupform DATETIME
);

INSERT INTO temp_pmtct_followup_encounter (patient_id, arv_date_obs_id)
SELECT patient_id, MAX(arv_date_obs_id) FROM temp_pmtct_followup_arv_date_encounter_obsid GROUP BY patient_id;
CREATE INDEX temp_pmtct_followup_encounter_pi ON temp_pmtct_followup_encounter(patient_id);

UPDATE temp_pmtct_followup_encounter t
INNER JOIN obs o ON o.obs_id = t.arv_date_obs_id
SET t.art_start_date_followupform = o.value_datetime;

# earliest of 2 arv dates
UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_followup_encounter tp ON tp.patient_id = t.patient_id
SET t.art_start_date_followupform = tp.art_start_date_followupform;
# earliest arv date
UPDATE temp_pmtct_pregnancy t SET art_start_date = LEAST(art_start_date1, art_start_date_followupform);
# least only works when the 2 dates are not null, thus use coalesce too
UPDATE temp_pmtct_pregnancy t SET art_start_date = COALESCE(art_start_date1, art_start_date_followupform) WHERE t.art_start_date IS NULL;

# 15-19 years; 20-24 years; 25-29 years;  30-34 years; 35-39 years; 40-44 years; over 50 years; age unknown
UPDATE temp_pmtct_pregnancy SET age_at_pregnancy_cat =  CASE
												    WHEN age_at_pregnancy BETWEEN 15 AND 19 THEN "Group 1"
                                                    WHEN age_at_pregnancy BETWEEN 20 AND 24 THEN "Group 2"
                                                    WHEN age_at_pregnancy BETWEEN 25 AND 29 THEN "Group 3"
                                                    WHEN age_at_pregnancy BETWEEN 30 AND 34 THEN "Group 4"
                                                    WHEN age_at_pregnancy BETWEEN 35 AND 39 THEN "Group 5"
                                                    WHEN age_at_pregnancy BETWEEN 40 AND 44 THEN "Group 6"
                                                    WHEN age_at_pregnancy BETWEEN 45 AND 49 THEN "Group 7"
                                                    WHEN age_at_pregnancy >= 50 THEN "Group 7"
                                                    WHEN age_at_pregnancy IS NULL THEN "Group 10"
                                                    END;

-- the obs the columns below read, for this job's patients, copied once (P6)
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_preg_obs;
CREATE TEMPORARY TABLE temp_pmtct_preg_obs (
obs_id         INT PRIMARY KEY,
person_id      INT,
concept_id     INT,
obs_datetime   DATETIME,
value_coded    INT,
value_numeric  DOUBLE,
value_datetime DATETIME,
INDEX (person_id, concept_id, obs_datetime, obs_id)
);
INSERT INTO temp_pmtct_preg_obs (obs_id, person_id, concept_id, obs_datetime, value_coded, value_numeric, value_datetime)
SELECT o.obs_id, o.person_id, o.concept_id, o.obs_datetime, o.value_coded, o.value_numeric, o.value_datetime
FROM obs o
INNER JOIN temp_pmtct_preg_patient p ON p.patient_id = o.person_id
WHERE o.voided = 0
AND o.concept_id IN (@c_ciel_159758, @c_pih_referral_or_transfer, @c_ciel_5497, @c_pih_11525, @c_pih_13955);
 
# latest delivery plan obs from pmtct intake/followup
# 1 = yes
# note that when the answer is "no", the output will be null
# note this concept is used on both section-obgyn-plan and section-hiv-plan
# latest delivery plan
UPDATE temp_pmtct_pregnancy t SET has_birthplan = 1
WHERE EXISTS (SELECT 1 FROM temp_pmtct_preg_obs o WHERE o.person_id = t.patient_id
              AND o.concept_id = @c_ciel_159758 AND o.value_coded = @c_ciel_1065
              AND (o.obs_datetime >= t.start_date OR t.start_date IS NULL));

# patient active on art
# whether patient has active order for order_reason = hiv
# patient can be on more than 1 art drug, thus we group by
# note: drug stop date and auto expire date should be null
# There is a possiblity that this could return a "yes" that has a art start date
# that is older than the program start date (DQ should be done here)
UPDATE temp_pmtct_pregnancy t
INNER JOIN (SELECT DISTINCT o.patient_id FROM orders o
            INNER JOIN temp_pmtct_preg_patient p ON p.patient_id = o.patient_id
            WHERE o.order_reason = @c_pih_11197 AND o.voided = 0
            AND o.auto_expire_date IS NULL AND o.date_stopped IS NULL AND o.concept_id IS NOT NULL) a ON a.patient_id = t.patient_id
SET t.is_active_on_art = 1;

# transfer status
# whether transfer is chosen on pmtct intake
# intake is within the pmtct enrollment date
UPDATE temp_pmtct_pregnancy t SET transfer_status = 1
WHERE EXISTS (SELECT 1 FROM temp_pmtct_preg_obs o WHERE o.person_id = t.patient_id
              AND o.concept_id = @c_pih_referral_or_transfer AND o.value_coded = @c_pih_transfer
              AND (o.obs_datetime >= t.start_date OR t.start_date IS NULL));

## latest cd4 count
## should we include start date?
UPDATE temp_pmtct_pregnancy t SET cd4_count_assessed_obs =
    (SELECT o.obs_id FROM temp_pmtct_preg_obs o WHERE o.person_id = t.patient_id AND o.concept_id = @c_ciel_5497
     ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_preg_obs o ON o.obs_id = cd4_count_assessed_obs AND t.patient_id = o.person_id
SET t.cd4_count_assessed = o.value_numeric;

## health_facility
## location of latest pmtct form (intake or followup)
## I think this is best represented on the pmtct_visit table
## 
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_encounter;

CREATE TEMPORARY TABLE temp_pmtct_encounter(
patient_id      INT,
encounter_id    INT,
location_id     INT,
health_facility VARCHAR(255)
);

INSERT INTO temp_pmtct_encounter (patient_id, encounter_id)
SELECT patient_id, MAX(encounter_id) FROM encounter WHERE 
encounter_type IN (@initial_pmtct_encounter, @followup_pmtct_encounter) AND voided = 0 GROUP BY patient_id;
CREATE INDEX temp_pmtct_encounter_pi ON temp_pmtct_encounter(patient_id);

UPDATE temp_pmtct_encounter t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id AND e.voided = 0
SET t.location_id = e.location_id;

UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_encounter tp ON tp.patient_id = t.patient_id
INNER JOIN location l ON l.location_id = tp.location_id
SET t.health_facility = l.name;

## Post-Test Counseling Date
## note this approach may not account 
## for retrospective data entry in cases
## where there could be more than 1 intake form
UPDATE temp_pmtct_pregnancy t SET post_test_counseling_date_latest_obs =
    (SELECT o.obs_id FROM temp_pmtct_preg_obs o WHERE o.person_id = t.patient_id AND o.concept_id = @c_pih_11525
     AND (t.start_date IS NULL OR o.obs_datetime >= t.start_date)
     ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_preg_obs o ON o.obs_id = t.post_test_counseling_date_latest_obs
SET t.post_test_counseling_date = o.value_datetime;


UPDATE temp_pmtct_pregnancy t SET hiv_known_before_current_pregnancy_latest_obs =
    (SELECT o.obs_id FROM temp_pmtct_preg_obs o WHERE o.person_id = t.patient_id AND o.concept_id = @c_pih_13955
     AND (t.start_date IS NULL OR o.obs_datetime >= t.start_date)
     ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);
UPDATE temp_pmtct_pregnancy t
INNER JOIN temp_pmtct_preg_obs o ON o.obs_id = t.hiv_known_before_current_pregnancy_latest_obs
SET t.hiv_known_before_current_pregnancy = CASE o.value_coded WHEN @c_pih_yes THEN 1 WHEN @c_pih_no THEN 0 END;

/*
## indexes
## This is based on the date when the pregnancy per woman is reported
-- index asc
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_pregnancy_index_asc;
CREATE TEMPORARY TABLE temp_pmtct_pregnancy_index_asc
(
    SELECT
            patient_id,
            pmtct_enrollment_date,
            index_asc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_asc,
            patient_id,
            pmtct_enrollment_date,
            @u:= patient_id
      FROM temp_pmtct_pregnancy,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, pmtct_enrollment_date ASC
        ) index_ascending );

-- index desc
DROP TEMPORARY TABLE IF EXISTS temp_pmtct_pregnancy_index_desc;
CREATE TEMPORARY TABLE temp_pmtct_pregnancy_index_desc
(
    SELECT
            patient_id,
            pmtct_enrollment_date,
            index_desc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_desc,
            patient_id,
            pmtct_enrollment_date,
            @u:= patient_id
      FROM temp_pmtct_pregnancy,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, pmtct_enrollment_date DESC
        ) index_descending );

UPDATE temp_pmtct_pregnancy t SET index_asc = (SELECT index_asc FROM temp_pmtct_pregnancy_index_asc tp WHERE tp.patient_id = t.patient_id AND tp.pmtct_enrollment_date = t.pmtct_enrollment_date);
UPDATE temp_pmtct_pregnancy t SET index_desc = (SELECT index_desc FROM temp_pmtct_pregnancy_index_desc tp WHERE tp.patient_id = t.patient_id AND tp.pmtct_enrollment_date = t.pmtct_enrollment_date);
*/

## final query
SELECT 
    zlemr,
    start_date,
    pmtct_enrollment_date,
    health_facility,
    art_start_date,
    birthdate,
    age_at_pregnancy,
    age_at_pregnancy_cat,
    has_birthplan,
    is_active_on_art,
    transfer_status,
    cd4_count_assessed,
    DATE(post_test_counseling_date) post_test_counseling_date,
    hiv_known_before_current_pregnancy,
    index_asc,
    index_desc
FROM temp_pmtct_pregnancy;
