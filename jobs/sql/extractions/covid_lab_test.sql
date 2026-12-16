#### This report returns lab tests and their results.
### The encounters are collected from the lab results app, covid admission and coivd progess forms

## sql updates
SET sql_safe_updates = 0;
SET SESSION group_concat_max_len = 100000;
set @partition = '${partitionNum}';

-- Delete temporary covid lab table if exists
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_encounters;
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_results_app_encounter;
DROP TEMPORARY TABLE IF EXISTS temp_final_covid_lab_encounters;
DROP TABLE IF EXISTS temp_covid_lab_app_result;

SET @et_covid_admission = ENCOUNTER_TYPE('COVID-19 Admission');
SET @et_covid_progress = ENCOUNTER_TYPE('COVID-19 Progress');
SET @et_laboratory_results = ENCOUNTER_TYPE('Laboratory Results');

-- create temporary tale temp_covid_lab_encounters
-- encounters from covid forms
CREATE TEMPORARY TABLE temp_covid_lab_encounters
(
    encounter_id        INT,
    encounter_type_id   INT,
    patient_id          INT,
    encounter_date      DATE,
    encounter_type      VARCHAR(255),
    location            TEXT,
    date_entered        DATETIME,
    user_entered        VARCHAR(50),
    visit_id            INT,
    visit_location      VARCHAR(255),
    site            VARCHAR(255),
    specimen_source     VARCHAR(255),
    concept_id			INT,
    value_coded		    INT,
    obs_id				INT
);
INSERT INTO temp_covid_lab_encounters
(
    encounter_id,
    encounter_type_id,
    patient_id,
    encounter_date,
    location,
    date_entered,
    user_entered
)
SELECT
    e.encounter_id,
    e.encounter_type,
    e.patient_id,
    DATE(e.encounter_datetime),
    l.name,
    e.date_created,
    IFNULL(u.username, u.system_id)
FROM
    encounter e
LEFT OUTER JOIN location l ON l.location_id = e.location_id
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE
    e.voided = 0
  AND e.encounter_type IN (@et_covid_admission, @et_covid_progress);

-- encounters from lab results app
CREATE TEMPORARY TABLE temp_covid_lab_results_app_encounter
(
    encounter_id        INT,
    encounter_type_id   INT,
    patient_id          INT,
    encounter_date      DATE,
    encounter_type      VARCHAR(255),
    location            TEXT,
    date_entered        DATETIME,
    user_entered        VARCHAR(50),
    visit_id            INT,
    visit_location      VARCHAR(255),
    site            VARCHAR(255),
    specimen_source     VARCHAR(255),
    concept_id			INT,
    value_coded			INT,
    obs_id				INT
);
-- Concepts in variables, not function calls in an IN list: MySQL 8.4 can then look the rows up by concept.
SET @covid_165853 = CONCEPT_FROM_MAPPING("CIEL", "165853");
SET @covid_165852 = CONCEPT_FROM_MAPPING("CIEL", "165852");
SET @covid_165840 = CONCEPT_FROM_MAPPING("CIEL", "165840");
SET @covid_165865 = CONCEPT_FROM_MAPPING("CIEL", "165865");
INSERT INTO temp_covid_lab_results_app_encounter(
    encounter_id,
    encounter_type_id,
    patient_id,
    encounter_date,
    location,
    date_entered,
    user_entered,
    concept_id,
    value_coded,
    obs_id
)
SELECT
    e.encounter_id,
    e.encounter_type,
    e.patient_id,
    DATE(e.encounter_datetime),
    l.name,
    e.date_created,
    IFNULL(u.username, u.system_id),
    o.concept_id,
    o.value_coded,
    o.obs_id
FROM encounter e INNER JOIN obs o ON e.encounter_id = o.encounter_id AND e.patient_id = o.person_id AND o.voided = 0 AND e.voided = 0
LEFT OUTER JOIN location l ON l.location_id = e.location_id
LEFT OUTER JOIN users u ON u.user_id = e.creator
WHERE e.encounter_type = @et_laboratory_results
                                                                                                                                        AND o.concept_id IN (@covid_165853, @covid_165852, @covid_165840, @covid_165865);

CREATE TEMPORARY TABLE temp_final_covid_lab_encounters AS
SELECT * FROM temp_covid_lab_encounters
UNION ALL
SELECT * FROM temp_covid_lab_results_app_encounter
;
CREATE INDEX temp_final_covid_lab_encounters_oi ON temp_final_covid_lab_encounters(obs_id);
CREATE INDEX temp_final_covid_lab_encounters_ei ON temp_final_covid_lab_encounters(encounter_id);

-- Delete test patients
DELETE FROM temp_final_covid_lab_encounters
WHERE
        patient_id IN (SELECT
                           a.person_id
                       FROM
                           person_attribute a
                               INNER JOIN
                           person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
                       WHERE
                               a.value = 'true'
                         AND t.name = 'Test Patient');


UPDATE temp_final_covid_lab_encounters tc LEFT JOIN encounter_type et ON tc.encounter_type_id = et.encounter_type_id
    SET encounter_type = et.name;

-- Sets visit_id from the encounter.
UPDATE temp_final_covid_lab_encounters tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
SET tc.visit_id = e.visit_id;

-- Sets site as the Visit Location ancestor of the encounter's location (fallback for rows with no visit).
UPDATE temp_final_covid_lab_encounters tc
INNER JOIN encounter e ON e.encounter_id = tc.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET tc.site = l.site;

CREATE INDEX temp_final_covid_lab_encounters_vi ON temp_final_covid_lab_encounters(visit_id);

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_final_covid_lab_encounters tc
INNER JOIN visit v ON v.visit_id = tc.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET tc.visit_location = l.location_name,
    tc.site = l.location_name;

SET @c_pih_12973 = CONCEPT_FROM_MAPPING('PIH', '12973');
SET @c_ciel_159959 = CONCEPT_FROM_MAPPING('CIEL', '159959');
SET @c_pih_sputum_collection_date = CONCEPT_FROM_MAPPING('PIH', 'SPUTUM COLLECTION DATE');
SET @c_pih_lab_test_ordered_coded = CONCEPT_FROM_MAPPING('PIH', 'Lab test ordered coded');

### lab set(specimen set) -- parent obs
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_specimen_set;
CREATE TEMPORARY TABLE temp_covid_lab_specimen_set (
    SELECT obs_id, person_id, encounter_id, obs_datetime,
           location_id FROM obs WHERE voided = 0 AND concept_id = @c_pih_12973 AND encounter_id IN (SELECT encounter_id FROM temp_final_covid_lab_encounters)
);
CREATE INDEX temp_covid_lab_specimen_set_oi ON temp_covid_lab_specimen_set(obs_id);
CREATE INDEX temp_covid_lab_specimen_set_ei ON temp_covid_lab_specimen_set(encounter_id);

-- The member tables below read only the members of these specimen sets: the final query joins nothing else.

### specimen source
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_specimen_source;
CREATE TEMPORARY TABLE temp_covid_lab_specimen_source
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            CONCEPT_NAME(concept_id, 'en'),
            GROUP_CONCAT(value_coded ORDER BY obs_id),
            GROUP_CONCAT(CONCEPT_NAME(value_coded, 'en') ORDER BY obs_id SEPARATOR " | ") specimen_source
        FROM obs WHERE voided = 0 AND
                concept_id = @c_ciel_159959 AND obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set)
        GROUP BY obs_group_id
        ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_specimen_source_og ON temp_covid_lab_specimen_source(obs_group_id);

## specimen collection date
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_specimen_date;
CREATE TEMPORARY TABLE temp_covid_lab_specimen_date
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            CONCEPT_NAME(concept_id, 'en'),
            value_datetime
        FROM obs WHERE voided = 0 AND
                concept_id = @c_pih_sputum_collection_date AND obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set) ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_specimen_date_og ON temp_covid_lab_specimen_date(obs_group_id);

### Antibody results
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_antibody;
CREATE TEMPORARY TABLE temp_covid_lab_antibody
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            value_coded,
            CONCEPT_NAME(concept_id, 'en'),
            CONCEPT_NAME(value_coded, 'en')
        FROM obs
        -- the latest entered result in each specimen set
        INNER JOIN (SELECT MAX(o2.obs_id) AS latest_obs_id FROM obs o2
                    WHERE o2.voided = 0 AND o2.concept_id = @covid_165853
                    AND o2.obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set)
                    GROUP BY o2.obs_group_id) latest ON latest.latest_obs_id = obs.obs_id
        ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_antibody_og ON temp_covid_lab_antibody(obs_group_id);

### Antigen results
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_antigen;
CREATE TEMPORARY TABLE temp_covid_lab_antigen
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            value_coded,
            CONCEPT_NAME(concept_id, 'en'),
            CONCEPT_NAME(value_coded, 'en')
        FROM obs
        -- the latest entered result in each specimen set
        INNER JOIN (SELECT MAX(o2.obs_id) AS latest_obs_id FROM obs o2
                    WHERE o2.voided = 0 AND o2.concept_id = @covid_165852
                    AND o2.obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set)
                    GROUP BY o2.obs_group_id) latest ON latest.latest_obs_id = obs.obs_id
        ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_antigen_og ON temp_covid_lab_antigen(obs_group_id);

### RT PCR
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_pcr;
CREATE TEMPORARY TABLE temp_covid_lab_pcr
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            value_coded,
            CONCEPT_NAME(concept_id, 'en'),
            CONCEPT_NAME(value_coded, 'en')
        FROM obs
        -- the latest entered result in each specimen set
        INNER JOIN (SELECT MAX(o2.obs_id) AS latest_obs_id FROM obs o2
                    WHERE o2.voided = 0 AND o2.concept_id = @covid_165840
                    AND o2.obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set)
                    GROUP BY o2.obs_group_id) latest ON latest.latest_obs_id = obs.obs_id
        ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_pcr_og ON temp_covid_lab_pcr(obs_group_id);

### Gene Expert
DROP TEMPORARY TABLE IF EXISTS temp_covid_gene_expert;
CREATE TEMPORARY TABLE temp_covid_gene_expert
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            value_coded,
            CONCEPT_NAME(concept_id, 'en'),
            CONCEPT_NAME(value_coded, 'en')
        FROM obs
        -- the latest entered result in each specimen set
        INNER JOIN (SELECT MAX(o2.obs_id) AS latest_obs_id FROM obs o2
                    WHERE o2.voided = 0 AND o2.concept_id = @covid_165865
                    AND o2.obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set)
                    GROUP BY o2.obs_group_id) latest ON latest.latest_obs_id = obs.obs_id
        ORDER BY person_id
    );
CREATE INDEX temp_covid_gene_expert_og ON temp_covid_gene_expert(obs_group_id);

## Lab test ordered
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_test_ordered;
CREATE TEMPORARY TABLE temp_covid_lab_test_ordered
    (
        SELECT
            person_id,
            encounter_id,
            obs_id,
            obs_group_id,
            concept_id,
            value_coded,
            CONCEPT_NAME(concept_id, 'en'),
            CONCEPT_NAME(value_coded, 'en')
        FROM obs
        WHERE voided = 0
          AND concept_id = @c_pih_lab_test_ordered_coded
          AND obs_group_id IN (SELECT obs_id FROM temp_covid_lab_specimen_set) ORDER BY person_id
    );
CREATE INDEX temp_covid_lab_test_ordered_og ON temp_covid_lab_test_ordered(obs_group_id);

### final table for the lab results
DROP TEMPORARY TABLE IF EXISTS temp_covid_specimen_results;
CREATE TEMPORARY TABLE temp_covid_specimen_results
SELECT
    lt.person_id,
    lt.obs_group_id,
    lt.encounter_id,
    MAX(IF(lt.value_coded = @covid_165853, 'Yes', NULL)) antibody,
    CONCEPT_NAME(la.value_coded, 'en') antibody_results,
    MAX(IF(lt.value_coded = @covid_165852, 'Yes', NULL)) antigen,
    CONCEPT_NAME(lan.value_coded, 'en') antigen_results,
    MAX(IF(lt.value_coded = @covid_165840, 'Yes', NULL)) pcr,
    CONCEPT_NAME(lp.value_coded, 'en') pcr_results,
    MAX(IF(lt.value_coded = @covid_165865, 'Yes', NULL)) genexpert,
    CONCEPT_NAME(lg.value_coded, 'en') genexpert_results
FROM
    temp_covid_lab_test_ordered lt
        LEFT OUTER JOIN
    temp_covid_lab_antigen lan ON lt.obs_group_id = lan.obs_group_id
        LEFT OUTER JOIN
    temp_covid_lab_antibody la ON lt.obs_group_id = la.obs_group_id
        LEFT OUTER JOIN
    temp_covid_lab_pcr lp ON lt.obs_group_id = lp.obs_group_id
        LEFT OUTER JOIN
    temp_covid_gene_expert lg ON lt.obs_group_id = lg.obs_group_id
GROUP BY lt.obs_group_id;
CREATE INDEX temp_covid_specimen_results_og ON temp_covid_specimen_results(obs_group_id);

#### Lab results app section
CREATE TEMPORARY TABLE temp_covid_lab_app_result
(
    patient_id          INT,
    encounter_id        INT,
    obs_id              INT,
    encounter_date      DATE,
    location            VARCHAR(255),
    encounter_type      VARCHAR(255),
    date_entered        DATETIME,
    user_entered        VARCHAR(50),
    visit_id            INT,
    visit_location      VARCHAR(255),
    site            VARCHAR(255),
    specimen_date       DATE,
    date_for_reporting  DATE,
    specimen_source     VARCHAR(255),
    antibody            VARCHAR(255),
    antibody_results    VARCHAR(255),
    antigen             VARCHAR(255),
    antigen_results     VARCHAR(255),
    pcr                 VARCHAR(255),
    pcr_results         VARCHAR(255),
    genexpert           VARCHAR(255),
    genexpert_results   VARCHAR(255)
);

INSERT INTO temp_covid_lab_app_result(encounter_id, encounter_date, encounter_type, location, date_entered, user_entered)
SELECT DISTINCT(encounter_id), encounter_date, encounter_type, location, date_entered, user_entered FROM temp_final_covid_lab_encounters WHERE encounter_type_id = @et_laboratory_results;


UPDATE temp_covid_lab_app_result tcl INNER JOIN temp_final_covid_lab_encounters tfcl ON tcl.encounter_id = tfcl.encounter_id
    SET tcl.patient_id = tfcl.patient_id,
        tcl.specimen_date = tfcl.encounter_date,
        tcl.date_for_reporting = tfcl.encounter_date,
        tcl.visit_id = tfcl.visit_id,
        tcl.visit_location = tfcl.visit_location,
        tcl.site = tfcl.site;

-- latest entered result obs (highest obs_id) per encounter and test, so each update below matches one row
-- (a temporary table can't be read twice in one query)
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_app_latest;
CREATE TEMPORARY TABLE temp_covid_lab_app_latest (encounter_id INT, concept_id INT, obs_id INT, INDEX (encounter_id, concept_id))
SELECT encounter_id, concept_id, MAX(obs_id) AS obs_id FROM temp_final_covid_lab_encounters WHERE obs_id IS NOT NULL GROUP BY encounter_id, concept_id;

### Antibody lab results app
set @c_ciel_165853 = concept_from_mapping('CIEL','165853');
UPDATE temp_covid_lab_app_result tcl INNER JOIN temp_covid_lab_app_latest l ON tcl.encounter_id = l.encounter_id AND l.concept_id = @c_ciel_165853
    INNER JOIN temp_final_covid_lab_encounters tfc ON tfc.obs_id = l.obs_id
    SET antibody_results = CONCEPT_NAME(tfc.value_coded, 'en'),
        tcl.obs_id = tfc.obs_id;

### Antigen lab results app
set @c_ciel_165852 = concept_from_mapping('CIEL','165852');
UPDATE temp_covid_lab_app_result tcl INNER JOIN temp_covid_lab_app_latest l ON tcl.encounter_id = l.encounter_id AND l.concept_id = @c_ciel_165852
    INNER JOIN temp_final_covid_lab_encounters tfc ON tfc.obs_id = l.obs_id
    SET antigen_results = CONCEPT_NAME(tfc.value_coded, 'en');

### RT PCR lab results app
set @c_ciel_165840 = concept_from_mapping('CIEL','165840');
UPDATE temp_covid_lab_app_result tcl INNER JOIN temp_covid_lab_app_latest l ON tcl.encounter_id = l.encounter_id AND l.concept_id = @c_ciel_165840
    INNER JOIN temp_final_covid_lab_encounters tfc ON tfc.obs_id = l.obs_id
    SET pcr_results = CONCEPT_NAME(tfc.value_coded, 'en');

### Gene expert lab results app
set @c_ciel_165865 = concept_from_mapping('CIEL','165865');
UPDATE temp_covid_lab_app_result tcl INNER JOIN temp_covid_lab_app_latest l ON tcl.encounter_id = l.encounter_id AND l.concept_id = @c_ciel_165865
    INNER JOIN temp_final_covid_lab_encounters tfc ON tfc.obs_id = l.obs_id
    SET genexpert_results = CONCEPT_NAME(tfc.value_coded, 'en');

-- EMR ids once per patient
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_emrids;
CREATE TEMPORARY TABLE temp_covid_lab_emrids (patient_id INT PRIMARY KEY, emr_id VARCHAR(50));
INSERT INTO temp_covid_lab_emrids (patient_id)
SELECT person_id FROM temp_covid_lab_specimen_set
UNION
SELECT patient_id FROM temp_covid_lab_app_result WHERE patient_id IS NOT NULL;
DROP TEMPORARY TABLE IF EXISTS temp_covid_lab_identifiers;
CREATE TEMPORARY TABLE temp_covid_lab_identifiers (patient_identifier_id INT PRIMARY KEY, patient_id INT, identifier VARCHAR(50), preferred TINYINT, date_created DATETIME,
    INDEX (patient_id, preferred, date_created, patient_identifier_id));
INSERT INTO temp_covid_lab_identifiers (patient_identifier_id, patient_id, identifier, preferred, date_created)
SELECT i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
FROM patient_identifier i
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND (pit.name = 'ZL EMR ID' OR pit.uuid = 'ZL EMR ID')
INNER JOIN temp_covid_lab_emrids t ON t.patient_id = i.patient_id
WHERE i.voided = 0;
-- as zlemr(): preferred first, then the latest created
UPDATE temp_covid_lab_emrids t SET emr_id =
    (SELECT i.identifier FROM temp_covid_lab_identifiers i WHERE i.patient_id = t.patient_id
     ORDER BY i.preferred DESC, i.date_created DESC, i.patient_identifier_id DESC LIMIT 1);

### Final query
DROP TEMPORARY TABLE IF EXISTS temp_final_query;
CREATE TEMPORARY TABLE temp_final_query AS
SELECT
    ids.emr_id emr_id,
    ls.encounter_id,
    ls.obs_id,
    e.encounter_date,
    e.location,
    e.encounter_type,
    e.date_entered,
    e.user_entered,
    e.visit_id,
    e.visit_location,
    e.site,
    DATE(lspd.value_datetime) specimen_date,
    COALESCE(DATE(lspd.value_datetime), e.encounter_date) date_for_reporting,
    lss.specimen_source,
    lsr.antibody,
    antibody_results,
    antigen,
    antigen_results,
    pcr,
    pcr_results,
    genexpert,
    genexpert_results
FROM
    temp_covid_lab_specimen_set ls
    INNER JOIN temp_covid_lab_emrids ids ON ids.patient_id = ls.person_id
    LEFT OUTER JOIN
    temp_final_covid_lab_encounters e ON e.encounter_id = ls.encounter_id
    LEFT OUTER JOIN
    temp_covid_lab_specimen_date lspd ON ls.obs_id = lspd.obs_group_id
    LEFT OUTER JOIN
    temp_covid_specimen_results lsr ON ls.obs_id = lsr.obs_group_id
    LEFT OUTER JOIN
    temp_covid_lab_specimen_source lss ON ls.obs_id = lss.obs_group_id
ORDER BY ls.person_id, ls.encounter_id, lspd.value_datetime;

SELECT * FROM
    (SELECT 
    emr_id,
    concat(@partition,'-',encounter_id),
    obs_id,
    encounter_date,
    location,
    encounter_type,
    date_entered,
    user_entered,
    IF(visit_id IS NULL, NULL, concat(@partition,'-',visit_id)) visit_id,
    visit_location,
    site,
    specimen_date,
    date_for_reporting,
    specimen_source,
    antibody,
    antibody_results,
    antigen,
    antigen_results,
    pcr,
    pcr_results,
    genexpert,
    genexpert_results
 FROM temp_final_query q
 UNION ALL SELECT
    ids.emr_id,
    concat(@partition,'-',encounter_id),
    obs_id,
    encounter_date,
    location,
    encounter_type,
    date_entered,
    user_entered,
    IF(visit_id IS NULL, NULL, concat(@partition,'-',visit_id)) visit_id,
    visit_location,
    site,
    specimen_date,
    date_for_reporting,
    specimen_source,
    antibody,
    antibody_results,
    antigen,
    antigen_results,
    pcr,
    pcr_results,
    genexpert,
    genexpert_results
    FROM temp_covid_lab_app_result r
    LEFT OUTER JOIN temp_covid_lab_emrids ids ON ids.patient_id = r.patient_id) a;
