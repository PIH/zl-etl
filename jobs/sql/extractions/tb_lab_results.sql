### This query returns tb lab results
### Row per result
### To do add HPV results in the future
### note result no performed duplicates. But its rare to have result not performed
### for culture, smear and genexpert all at once (but if they are in same encounter it will duplicate)

SET sql_safe_updates = 0;
set @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_tb_smear_results;
DROP TEMPORARY TABLE IF EXISTS temp_tb_culture_results;
DROP TEMPORARY TABLE IF EXISTS temp_tb_genxpert_results;
DROP TEMPORARY TABLE IF EXISTS temp_tb_skin_results;
DROP TEMPORARY TABLE IF EXISTS temp_reason_no_smear;
DROP TEMPORARY TABLE IF EXISTS temp_reason_no_culture;
DROP TEMPORARY TABLE IF EXISTS temp_reason_no_genxpert;

# SMEAR
CREATE TEMPORARY TABLE temp_tb_smear_results
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

# patient and encounter IDs
INSERT INTO temp_tb_smear_results (patient_id, encounter_id, specimen_collection_date, test_related_to, test_type, test_status, date_created, creator, obs_id)
SELECT person_id, encounter_id, DATE(obs_datetime), 'tb', 'smear', 'performed', date_created, creator, obs_id FROM obs WHERE voided = 0 AND
    concept_id = CONCEPT_FROM_MAPPING('PIH', 'TUBERCULOSIS SMEAR RESULT');

# specimen collection date estimated
set @c_pih_11781 = concept_from_mapping('PIH','11781');
set @c_pih_tuberculosis_smear_result = concept_from_mapping('PIH','TUBERCULOSIS SMEAR RESULT');
UPDATE temp_tb_smear_results tbs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_11781
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculosis_smear_result)
    GROUP BY encounter_id) l ON l.encounter_id = tbs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.sample_taken_date_estimated =  CONCEPT_NAME(o.value_coded , 'en');

# test result status
UPDATE temp_tb_smear_results tbs INNER JOIN obs o ON o.obs_id = tbs.obs_id -- the row's own result obs (P10)
    SET tbs.test_result_text = CONCEPT_NAME(o.value_coded, 'en');

# test result date
-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @date_of_lab_test = CONCEPT_FROM_MAPPING('PIH', 'DATE OF LABORATORY TEST');
SET @date_of_test_results = CONCEPT_FROM_MAPPING('PIH', 'Date of test results');
set @c_pih_tuberculosis_smear_result = concept_from_mapping('PIH','TUBERCULOSIS SMEAR RESULT');
UPDATE temp_tb_smear_results tbs INNER JOIN (SELECT encounter_id, person_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0
    AND concept_id IN (@date_of_lab_test, @date_of_test_results)
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculosis_smear_result)
    GROUP BY encounter_id, person_id) l ON l.encounter_id = tbs.encounter_id AND l.person_id = tbs.patient_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.test_result_date = DATE(o.value_datetime);

### Culture
CREATE TEMPORARY TABLE temp_tb_culture_results
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

# patient and encounter IDs
INSERT INTO temp_tb_culture_results (patient_id, encounter_id, specimen_collection_date, test_related_to, test_type, test_status, date_created, creator, obs_id)
SELECT person_id, encounter_id, DATE(obs_datetime), 'tb', 'culture', 'performed', date_created, creator, obs_id FROM obs WHERE voided = 0 AND
    concept_id = CONCEPT_FROM_MAPPING('PIH', 'TUBERCULOSIS CULTURE RESULT');

# specimen collection date estimated
set @c_pih_11781 = concept_from_mapping('PIH','11781');
set @c_pih_tuberculosis_culture_result = concept_from_mapping('PIH','TUBERCULOSIS CULTURE RESULT');
UPDATE temp_tb_culture_results tbs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_11781
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculosis_culture_result)
    GROUP BY encounter_id) l ON l.encounter_id = tbs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.sample_taken_date_estimated =  CONCEPT_NAME(o.value_coded , 'en');

# test result status
UPDATE temp_tb_culture_results tbs INNER JOIN obs o ON o.obs_id = tbs.obs_id -- the row's own result obs (P10)
    SET tbs.test_result_text = CONCEPT_NAME(o.value_coded, 'en');

# test result date
set @c_pih_tuberculosis_culture_result = concept_from_mapping('PIH','TUBERCULOSIS CULTURE RESULT');
UPDATE temp_tb_culture_results tbs INNER JOIN (SELECT encounter_id, person_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0
    AND concept_id IN (@date_of_lab_test, @date_of_test_results)
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculosis_culture_result)
    GROUP BY encounter_id, person_id) l ON l.encounter_id = tbs.encounter_id AND l.person_id = tbs.patient_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.test_result_date = DATE(o.value_datetime);

### genXpert
CREATE TEMPORARY TABLE temp_tb_genxpert_results
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

# patient and encounter IDs
INSERT INTO temp_tb_genxpert_results (patient_id, encounter_id, specimen_collection_date, test_related_to, test_type, test_status, date_created, creator, obs_id)
SELECT person_id, encounter_id, DATE(obs_datetime), 'tb', 'genxpert', 'performed', date_created, creator, obs_id FROM obs WHERE voided = 0 AND
    concept_id = CONCEPT_FROM_MAPPING('CIEL', '162202');

# sample taken date
UPDATE temp_tb_genxpert_results tbs INNER JOIN encounter e ON e.voided = 0 AND tbs.encounter_id=e.encounter_id
    SET tbs.specimen_collection_date = DATE(e.encounter_datetime);

# specimen collection date estimated
set @c_pih_11781 = concept_from_mapping('PIH','11781');
set @c_ciel_162202 = concept_from_mapping('CIEL','162202');
UPDATE temp_tb_genxpert_results tbs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_11781
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_ciel_162202)
    GROUP BY encounter_id) l ON l.encounter_id = tbs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.sample_taken_date_estimated =  CONCEPT_NAME(o.value_coded , 'en');

# test result status
UPDATE temp_tb_genxpert_results tbs INNER JOIN obs o ON o.obs_id = tbs.obs_id -- the row's own result obs (P10)
    SET tbs.test_result_text = CONCEPT_NAME(o.value_coded, 'en');

# test result date
set @c_ciel_162202 = concept_from_mapping('CIEL','162202');
UPDATE temp_tb_genxpert_results tbs INNER JOIN (SELECT encounter_id, person_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0
    AND concept_id IN (@date_of_lab_test, @date_of_test_results)
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_ciel_162202)
    GROUP BY encounter_id, person_id) l ON l.encounter_id = tbs.encounter_id AND l.person_id = tbs.patient_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.test_result_date = DATE(o.value_datetime);

## tb skin test
CREATE TEMPORARY TABLE temp_tb_skin_results
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),    
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

# patient and encounter IDs
INSERT INTO temp_tb_skin_results (patient_id, encounter_id, specimen_collection_date, test_related_to, test_type, test_status, date_created, creator, obs_id)
SELECT person_id, encounter_id, DATE(obs_datetime), 'tb', 'skin test', 'performed', date_created, creator, obs_id FROM obs WHERE voided = 0 AND
    concept_id = CONCEPT_FROM_MAPPING('PIH', 'TUBERCULIN SKIN TEST');

# specimen collection date estimated
set @c_pih_11781 = concept_from_mapping('PIH','11781');
set @c_pih_tuberculin_skin_test = concept_from_mapping('PIH','TUBERCULIN SKIN TEST');
UPDATE temp_tb_skin_results tbs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_11781
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculin_skin_test)
    GROUP BY encounter_id) l ON l.encounter_id = tbs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.sample_taken_date_estimated =  CONCEPT_NAME(o.value_coded , 'en');

# test result status
set @c_pih_ppd_qualitative = concept_from_mapping('PIH','PPD qualitative');
UPDATE temp_tb_skin_results tbs INNER JOIN (SELECT encounter_id, person_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_ppd_qualitative
    GROUP BY encounter_id, person_id) l ON l.encounter_id = tbs.encounter_id AND l.person_id = tbs.patient_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.test_result_text = CONCEPT_NAME(o.value_coded, 'en');

# test result status
UPDATE temp_tb_skin_results tbs INNER JOIN obs o ON o.obs_id = tbs.obs_id -- the row's own result obs (P10)
    SET tbs.test_result_numeric = o.value_numeric;

# test result date
set @c_pih_tuberculin_skin_test = concept_from_mapping('PIH','TUBERCULIN SKIN TEST');
UPDATE temp_tb_skin_results tbs INNER JOIN (SELECT encounter_id, person_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0
    AND concept_id IN (@date_of_lab_test, @date_of_test_results)
    AND encounter_id IN (SELECT encounter_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_tuberculin_skin_test)
    GROUP BY encounter_id, person_id) l ON l.encounter_id = tbs.encounter_id AND l.person_id = tbs.patient_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET tbs.test_result_date = DATE(o.value_datetime);

### Test not performed. Entered via the lab order/results app
### smear
CREATE TEMPORARY TABLE temp_reason_no_smear
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

INSERT INTO temp_reason_no_smear(patient_id, encounter_id, specimen_collection_date, order_id, order_number, test_related_to, test_type, test_status, reason_test_not_perform , date_created, creator, obs_id)
SELECT person_id, o.encounter_id, DATE(obs_datetime), ord.order_id, ord.order_number, 'tb', 'smear', 'not performed', CONCEPT_NAME(value_coded, 'en'), o.date_created, o.creator, o.obs_id FROM obs o INNER JOIN orders ord on o.order_id = ord.order_id WHERE o.voided = 0 AND
    ord.voided = 0 AND o.concept_id = CONCEPT_FROM_MAPPING('CIEL', '165182') AND ord.fulfiller_status LIKE '%EXCEPTION%' AND ord.concept_id = CONCEPT_FROM_MAPPING('PIH', 'TUBERCULOSIS SMEAR RESULT');

set @c_pih_date_of_test_results = concept_from_mapping('PIH','Date of test results');
UPDATE temp_reason_no_smear trs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_date_of_test_results
    GROUP BY encounter_id) l ON l.encounter_id = trs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET test_result_date = DATE(o.value_datetime);

### culture
CREATE TEMPORARY TABLE temp_reason_no_culture
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

INSERT INTO temp_reason_no_culture(patient_id, encounter_id, specimen_collection_date, order_id, order_number, test_related_to, test_type, test_status, reason_test_not_perform , date_created, creator, obs_id)
SELECT person_id, o.encounter_id, DATE(obs_datetime), ord.order_id, ord.order_number, 'tb', 'culture', 'not performed', CONCEPT_NAME(value_coded, 'en'), o.date_created, o.creator, o.obs_id FROM obs o INNER JOIN orders ord on o.order_id = ord.order_id WHERE o.voided = 0 AND
    ord.voided = 0 AND o.concept_id = CONCEPT_FROM_MAPPING('CIEL', '165182') AND ord.fulfiller_status LIKE '%EXCEPTION%' AND ord.concept_id = CONCEPT_FROM_MAPPING('PIH', 'TUBERCULOSIS CULTURE RESULT');

set @c_pih_date_of_test_results = concept_from_mapping('PIH','Date of test results');
UPDATE temp_reason_no_culture trs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_date_of_test_results
    GROUP BY encounter_id) l ON l.encounter_id = trs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET test_result_date = DATE(o.value_datetime);

### genxpert
CREATE TEMPORARY TABLE temp_reason_no_genxpert
(
    patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),    
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

INSERT INTO temp_reason_no_genxpert(patient_id, encounter_id, specimen_collection_date, order_id, order_number, test_related_to, test_type, test_status, reason_test_not_perform , date_created, creator, obs_id)
SELECT person_id, o.encounter_id, DATE(obs_datetime), ord.order_id, ord.order_number, 'tb', 'genxpert', 'not performed', CONCEPT_NAME(value_coded, 'en'), o.date_created, o.creator, o.obs_id FROM obs o INNER JOIN orders ord on o.order_id = ord.order_id WHERE o.voided = 0 AND
    ord.voided = 0 AND o.concept_id = CONCEPT_FROM_MAPPING('CIEL', '165182') AND ord.fulfiller_status LIKE '%EXCEPTION%' AND ord.concept_id = CONCEPT_FROM_MAPPING('CIEL', '162202');

UPDATE temp_reason_no_genxpert trs INNER JOIN encounter e ON e.voided = 0 AND trs.encounter_id = e.encounter_id
    SET specimen_collection_date = DATE(e.encounter_datetime);

set @c_pih_date_of_test_results = concept_from_mapping('PIH','Date of test results');
UPDATE temp_reason_no_genxpert trs INNER JOIN (SELECT encounter_id, MAX(obs_id) AS obs_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_date_of_test_results
    GROUP BY encounter_id) l ON l.encounter_id = trs.encounter_id
    INNER JOIN obs o ON o.obs_id = l.obs_id
    SET test_result_date = DATE(o.value_datetime);

### compile final results   
DROP TEMPORARY TABLE IF EXISTS temp_tb_final_query;
   CREATE TEMPORARY TABLE temp_tb_final_query
(
    tb_lab_result_id			INT(11) PRIMARY KEY AUTO_INCREMENT,
	patient_id                  INT(11),
    encounter_id                INT(11),
    test_location			VARCHAR(255),
    order_id                    INT(11),
    order_number                VARCHAR(50),
    specimen_collection_date    DATE,
    sample_taken_date_estimated VARCHAR(11),
    test_result_date            DATE,
    test_related_to             VARCHAR(25),
    test_type                   VARCHAR(255),
    test_status					VARCHAR(255),
    reason_test_not_perform     VARCHAR(255),
    test_result_text            VARCHAR(255),
    test_result_numeric         DOUBLE,
    date_created                DATETIME,
    creator                     INT,
    index_asc                   INT(11),
    index_desc                  INT(11),
    obs_id                      INT(11)
);

INSERT INTO temp_tb_final_query 
SELECT null, tsr.* FROM temp_tb_smear_results tsr
UNION ALL
SELECT null, tcr.* FROM temp_tb_culture_results tcr
UNION ALL
SELECT null, tgr.* FROM temp_tb_genxpert_results tgr
UNION ALL
SELECT null,tskr.* FROM temp_tb_skin_results tskr
UNION ALL
SELECT null,rsn.* FROM temp_reason_no_smear rsn
UNION ALL
SELECT null,rnc.* FROM temp_reason_no_culture rnc
UNION ALL
-- obs_id last, so rows in the same encounter are numbered in the same order on every engine
SELECT null,rng.* FROM temp_reason_no_genxpert rng
ORDER BY patient_id, encounter_id, obs_id;

-- The indexes are calculated using the specimen collection date
-- ordered by patient, encounter, specimen collection date, date created, test type, then tb_lab_result_id
-- (encounter_id can be null: obs without an encounter sort first, as in ORDER BY)
DROP TEMPORARY TABLE IF EXISTS temp_tb_order;
CREATE TEMPORARY TABLE temp_tb_order
    (INDEX (patient_id, encounter_id, specimen_collection_date, date_created, test_type, tb_lab_result_id))
SELECT patient_id, IFNULL(encounter_id, -1) AS encounter_id, specimen_collection_date, date_created, test_type, tb_lab_result_id
FROM temp_tb_final_query;

### index ascending
UPDATE temp_tb_final_query t SET t.index_asc =
    (SELECT COUNT(*) FROM temp_tb_order c
     WHERE c.patient_id = t.patient_id
       AND (c.encounter_id < IFNULL(t.encounter_id, -1)
            OR (c.encounter_id = IFNULL(t.encounter_id, -1)
                AND (c.specimen_collection_date < t.specimen_collection_date
                     OR (c.specimen_collection_date = t.specimen_collection_date
                         AND (c.date_created < t.date_created
                              OR (c.date_created = t.date_created
                                  AND (c.test_type < t.test_type
                                       OR (c.test_type = t.test_type AND c.tb_lab_result_id < t.tb_lab_result_id))))))))) + 1;

### index descending
UPDATE temp_tb_final_query t SET t.index_desc =
    (SELECT COUNT(*) FROM temp_tb_order c
     WHERE c.patient_id = t.patient_id
       AND (c.encounter_id > IFNULL(t.encounter_id, -1)
            OR (c.encounter_id = IFNULL(t.encounter_id, -1)
                AND (c.specimen_collection_date > t.specimen_collection_date
                     OR (c.specimen_collection_date = t.specimen_collection_date
                         AND (c.date_created > t.date_created
                              OR (c.date_created = t.date_created
                                  AND (c.test_type > t.test_type
                                       OR (c.test_type = t.test_type AND c.tb_lab_result_id > t.tb_lab_result_id))))))))) + 1;

UPDATE temp_tb_final_query tbf
	SET test_location = encounter_parent_location_name(encounter_id);
   
## Final query
SELECT
    concat(@partition,'-',tb_lab_result_id),
    zlemr(patient_id),
    dosId(patient_id),
    concat(@partition,'-',encounter_id),
    test_location, 
    specimen_collection_date,
    sample_taken_date_estimated,
    test_result_date,
    test_related_to,
    test_type,
    test_status,
    reason_test_not_perform,
    test_result_text,
    test_result_numeric,
    index_asc,
    index_desc,
    date_created as date_entered,
    username(creator) as user_entered
FROM temp_tb_final_query tf
ORDER BY patient_id, index_asc;
