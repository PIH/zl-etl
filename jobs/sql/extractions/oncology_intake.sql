SELECT encounter_type_id  INTO @enc_type FROM encounter_type et WHERE uuid='a936ae01-6d10-455d-befc-b2d1828dad04';
SET @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS oncology_intake;
CREATE TEMPORARY TABLE oncology_intake (
patient_id int,
emr_id varchar(50),
encounter_id int,
encounter_datetime datetime,
encounter_location varchar(100),
site varchar(255),
visit_id int,
visit_location varchar(100),
date_entered date,
user_entered varchar(30),
encounter_provider varchar(30),
smoking varchar(30),
alcohol varchar(30),
drugs varchar(30),
hiv_test boolean,
hiv_test_date date,
hiv_test_result varchar(50),
diabetes boolean,
type_1_diabetes boolean,
type_2_diabetes boolean,
hypertension boolean,
asthma boolean,
referal varchar(500),
ecog_obs_group_id int, 
zldsi_obs_group_id int, 
ecog_status int,
ecog_date datetime,
ecog_evaluated varchar(50),
zldsi_status int,
zldsi_date datetime,
zldsi_evaluated varchar(50),
psych_referral boolean,
disposition varchar(100),
comment text,
next_visit_date date);

INSERT INTO oncology_intake(patient_id,encounter_id,encounter_datetime,encounter_location,visit_id,date_entered)
SELECT
e.patient_id,
e.encounter_id,
e.encounter_datetime ,
l.name,
e.visit_id,
e.date_created
FROM encounter e
LEFT OUTER JOIN location l ON l.location_id = e.location_id
WHERE e.encounter_type = @enc_type
AND e.voided = 0;

CREATE INDEX oncology_intake_ei ON oncology_intake(encounter_id);
CREATE INDEX oncology_intake_vi ON oncology_intake(visit_id);
CREATE INDEX oncology_intake_pi ON oncology_intake(patient_id);

-- emr_id, once per patient
DROP TEMPORARY TABLE IF EXISTS temp_emrids;
CREATE TEMPORARY TABLE temp_emrids (patient_id int PRIMARY KEY, emr_id varchar(50));
INSERT INTO temp_emrids(patient_id) SELECT DISTINCT patient_id FROM oncology_intake;
-- as zlemr(): preferred, then latest date_created, then highest id, of the patient's non-voided ZL EMR IDs
DROP TEMPORARY TABLE IF EXISTS temp_emrids_candidates;
CREATE TEMPORARY TABLE temp_emrids_candidates (INDEX (patient_id, preferred, date_created, patient_identifier_id))
SELECT i.patient_id, i.identifier, i.preferred, i.date_created, i.patient_identifier_id
FROM temp_emrids t
INNER JOIN patient_identifier i ON i.patient_id = t.patient_id AND i.voided = 0
INNER JOIN patient_identifier_type pit ON pit.patient_identifier_type_id = i.identifier_type AND pit.name = 'ZL EMR ID';
UPDATE temp_emrids t SET emr_id = (SELECT c.identifier FROM temp_emrids_candidates c WHERE c.patient_id = t.patient_id
                           ORDER BY c.preferred DESC, c.date_created DESC, c.patient_identifier_id DESC LIMIT 1);
UPDATE oncology_intake t INNER JOIN temp_emrids i ON i.patient_id = t.patient_id SET t.emr_id = i.emr_id;

-- user_entered: name of the encounter creator, once per user
DROP TEMPORARY TABLE IF EXISTS temp_users;
CREATE TEMPORARY TABLE temp_users (creator int PRIMARY KEY, creator_name text);
INSERT INTO temp_users(creator)
SELECT DISTINCT e.creator FROM oncology_intake t INNER JOIN encounter e ON e.encounter_id = t.encounter_id;
-- as person_name_of_user(): preferred, then latest date_created, then highest id, of the user's non-voided names
DROP TEMPORARY TABLE IF EXISTS temp_users_names;
CREATE TEMPORARY TABLE temp_users_names (INDEX (user_id, preferred, date_created, person_name_id))
SELECT u.user_id, pn.given_name, pn.family_name, pn.preferred, pn.date_created, pn.person_name_id
FROM temp_users t
INNER JOIN users u ON u.user_id = t.creator
INNER JOIN person_name pn ON pn.person_id = u.person_id AND pn.voided = 0;
UPDATE temp_users t SET creator_name = (SELECT concat(n.given_name, ' ', n.family_name) FROM temp_users_names n WHERE n.user_id = t.creator
                           ORDER BY n.preferred DESC, n.date_created DESC, n.person_name_id DESC LIMIT 1);
UPDATE oncology_intake t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN temp_users u ON u.creator = e.creator
SET t.user_entered = u.creator_name;

-- encounter_provider: as provider(): the first non-voided encounter_provider (by id) whose provider has a
-- non-voided name, named by that person's first non-voided name
DROP TEMPORARY TABLE IF EXISTS temp_onc_provider;
CREATE TEMPORARY TABLE temp_onc_provider (encounter_id int PRIMARY KEY, encounter_provider_id int, provider_name varchar(255));
INSERT INTO temp_onc_provider(encounter_id, encounter_provider_id)
SELECT ep.encounter_id, min(ep.encounter_provider_id)
FROM oncology_intake t
INNER JOIN encounter_provider ep ON ep.encounter_id = t.encounter_id AND ep.voided = 0
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;
UPDATE temp_onc_provider p
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = p.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
INNER JOIN (SELECT person_id, min(person_name_id) person_name_id FROM person_name
            WHERE voided = 0 AND person_id IN (SELECT person_id FROM provider) GROUP BY person_id) f ON f.person_id = pv.person_id
INNER JOIN person_name pn ON pn.person_name_id = f.person_name_id
SET p.provider_name = CONCAT(pn.given_name, ' ', pn.family_name);
UPDATE oncology_intake t INNER JOIN temp_onc_provider p ON p.encounter_id = t.encounter_id SET t.encounter_provider = p.provider_name;

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
UPDATE oncology_intake t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE oncology_intake t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET t.visit_location = l.location_name,
    t.site = l.location_name;

set @c_pih_10140 = concept_from_mapping('PIH','10140');
set @c_pih_6691 = concept_from_mapping('PIH','6691');
set @c_pih_6692 = concept_from_mapping('PIH','6692');
set @c_pih_3720 = concept_from_mapping('PIH','3720');
set @c_pih_903 = concept_from_mapping('PIH','903');
set @c_pih_5 = concept_from_mapping('PIH','5');
set @c_pih_7454 = concept_from_mapping('PIH','7454');
set @c_pih_5490 = concept_from_mapping('PIH','5490');
set @c_pih_11672 = concept_from_mapping('PIH','11672');
set @c_pih_1065 = concept_from_mapping('PIH','1065');
set @c_pih_1066 = concept_from_mapping('PIH','1066');
set @c_pih_10358 = concept_from_mapping('PIH','10358');
set @c_pih_10584 = concept_from_mapping('PIH','10584');
set @c_pih_11780 = concept_from_mapping('PIH','11780');
set @c_pih_11778 = concept_from_mapping('PIH','11778');

-- the encounters' non-voided obs, read once
DROP TEMPORARY TABLE IF EXISTS temp_obs;
CREATE TEMPORARY TABLE temp_obs
SELECT o.obs_id, o.voided, o.obs_group_id, o.encounter_id, o.person_id, o.concept_id, o.value_coded, o.value_numeric,
       o.value_text, o.value_datetime, o.comments, o.date_created, o.obs_datetime
FROM oncology_intake oi INNER JOIN obs o
ON o.encounter_id =oi.encounter_id
AND o.voided =0;
CREATE INDEX temp_obs_oi ON temp_obs(obs_id);
CREATE INDEX temp_obs_ec ON temp_obs(encounter_id, concept_id);
CREATE INDEX temp_obs_gc ON temp_obs(obs_group_id, concept_id);

-- diabetes (type 1, type 2, any), hypertension, asthma: 1 if the answer exists in the encounter, else 0
UPDATE oncology_intake t
LEFT OUTER JOIN (SELECT encounter_id,
                        max(value_coded = @c_pih_6691) type_1_diabetes,
                        max(value_coded = @c_pih_6692) type_2_diabetes,
                        max(value_coded = @c_pih_3720) diabetes,
                        max(value_coded = @c_pih_903) hypertension,
                        max(value_coded = @c_pih_5) asthma
                 FROM temp_obs WHERE concept_id = @c_pih_10140 GROUP BY encounter_id) d ON d.encounter_id = t.encounter_id
SET t.type_1_diabetes = coalesce(d.type_1_diabetes, 0),
    t.type_2_diabetes = coalesce(d.type_2_diabetes, 0),
    t.diabetes = coalesce(d.diabetes, 0),
    t.hypertension = coalesce(d.hypertension, 0),
    t.asthma = coalesce(d.asthma, 0);

-- referal
UPDATE oncology_intake t
INNER JOIN (SELECT encounter_id,
                   group_concat(distinct concept_name(value_coded, 'en') order by concept_name(value_coded, 'en') separator ' | ') referal
            FROM temp_obs WHERE concept_id = @c_pih_7454 GROUP BY encounter_id) d ON d.encounter_id = t.encounter_id
SET t.referal = d.referal;

-- psych_referral
-- UPDATE oncology_intake oi INNER JOIN obs o 
-- ON o.encounter_id =oi.encounter_id
-- AND o.concept_id =  concept_from_mapping('PIH','5490')
-- AND o.voided =0
-- SET psych_referral= CASE WHEN upper(value_coded_name(o.obs_id,'en'))='YES' THEN TRUE ELSE FALSE END ;

-- as obs_value_coded_as_boolean(): latest (date_created, obs_id) answer, yes 1, no 0
UPDATE oncology_intake t SET psych_referral = (
    SELECT CASE o.value_coded WHEN @c_pih_1065 THEN 1 WHEN @c_pih_1066 THEN 0 END
    FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_5490
    ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

-- latest entered obs (highest obs_id) per encounter and concept, for the updates below
DROP TEMPORARY TABLE IF EXISTS temp_onc_obs_latest;
CREATE TEMPORARY TABLE temp_onc_obs_latest
SELECT o.encounter_id, o.concept_id, max(o.obs_id) obs_id
FROM temp_obs o
GROUP BY o.encounter_id, o.concept_id;
CREATE INDEX temp_onc_obs_latest_ec ON temp_onc_obs_latest(encounter_id, concept_id);

-- smoking
set @c_pih_2545 = concept_from_mapping('PIH','2545');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_2545
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET smoking= concept_name(o.value_coded, @locale);

-- alcohol
set @c_pih_1552 = concept_from_mapping('PIH','1552');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_1552
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET alcohol= concept_name(o.value_coded, @locale);

-- drugs
set @c_pih_2546 = concept_from_mapping('PIH','2546');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_2546
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET drugs= concept_name(o.value_coded, @locale);

-- hiv_test_performed
-- UPDATE oncology_intake oi INNER JOIN obs o 
-- ON o.encounter_id =oi.encounter_id
-- AND o.concept_id =  concept_from_mapping('PIH','11672')
-- AND o.voided =0
-- SET hiv_test= CASE WHEN upper(value_coded_name(o.obs_id,'en'))='YES' THEN TRUE ELSE FALSE END ;
UPDATE oncology_intake t SET hiv_test = (
    SELECT CASE o.value_coded WHEN @c_pih_1065 THEN 1 WHEN @c_pih_1066 THEN 0 END
    FROM temp_obs o WHERE o.encounter_id = t.encounter_id AND o.concept_id = @c_pih_11672
    ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);


-- hiv_test_date
set @c_pih_1837 = concept_from_mapping('PIH','1837');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_1837
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET hiv_test_date= cast(value_datetime AS date) ;

-- hiv_test_result
set @c_pih_2169 = concept_from_mapping('PIH','2169');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_2169
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET hiv_test_result= concept_name(o.value_coded, @locale) ;



-- disposition
set @c_pih_8620 = concept_from_mapping('PIH','8620');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_8620
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET disposition= concept_name(o.value_coded, @locale) ;


-- comment
set @c_pih_10578 = concept_from_mapping('PIH','10578');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_10578
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET comment= value_text ;


-- return_visit_date
set @c_pih_5096 = concept_from_mapping('PIH','5096');
UPDATE oncology_intake oi INNER JOIN temp_onc_obs_latest l
ON l.encounter_id =oi.encounter_id
AND l.concept_id = @c_pih_5096
INNER JOIN temp_obs o ON o.obs_id = l.obs_id
SET next_visit_date= cast(value_datetime AS date);

-- SELECT concept_from_mapping('PIH','10584') -- zldsi 2995
-- SELECT concept_from_mapping('PIH','10358') -- ecog 2513

-- the first (lowest obs_id) ECOG / ZLDSI construct of the encounter
UPDATE oncology_intake tgt
SET ecog_obs_group_id = (
	SELECT obs_group_id
	FROM temp_obs
	WHERE encounter_id = tgt.encounter_id
	AND concept_id = @c_pih_10358
	ORDER BY obs_id
	LIMIT 1
);

UPDATE oncology_intake tgt
SET zldsi_obs_group_id = (
	SELECT obs_group_id
	FROM temp_obs
	WHERE encounter_id = tgt.encounter_id
	AND concept_id = @c_pih_10584
	ORDER BY obs_id
	LIMIT 1
);

-- ecog_status, zldsi_status (as obs_from_group_id_value_numeric: latest obs_datetime, obs_id)
UPDATE oncology_intake t SET ecog_status = (
    SELECT value_numeric FROM temp_obs o WHERE o.obs_group_id = t.ecog_obs_group_id AND o.concept_id = @c_pih_10358
    ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);
UPDATE oncology_intake t SET zldsi_status = (
    SELECT value_numeric FROM temp_obs o WHERE o.obs_group_id = t.zldsi_obs_group_id AND o.concept_id = @c_pih_10584
    ORDER BY o.obs_datetime DESC, o.obs_id DESC LIMIT 1);

-- ecog_date, zldsi_date (latest entered)
UPDATE oncology_intake t SET ecog_date = (
    SELECT value_datetime FROM temp_obs o WHERE o.obs_group_id = t.ecog_obs_group_id AND o.concept_id = @c_pih_11780
    ORDER BY o.obs_id DESC LIMIT 1);
UPDATE oncology_intake t SET zldsi_date = (
    SELECT value_datetime FROM temp_obs o WHERE o.obs_group_id = t.zldsi_obs_group_id AND o.concept_id = @c_pih_11780
    ORDER BY o.obs_id DESC LIMIT 1);

-- ecog_evaluated, zldsi_evaluated (as obs_from_group_id_value_coded: latest date_created, obs_id)
UPDATE oncology_intake t SET ecog_evaluated = (
    SELECT concept_name(o.value_coded, 'en') FROM temp_obs o WHERE o.obs_group_id = t.ecog_obs_group_id AND o.concept_id = @c_pih_11778
    ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);
UPDATE oncology_intake t SET zldsi_evaluated = (
    SELECT concept_name(o.value_coded, 'en') FROM temp_obs o WHERE o.obs_group_id = t.zldsi_obs_group_id AND o.concept_id = @c_pih_11778
    ORDER BY o.date_created DESC, o.obs_id DESC LIMIT 1);

SELECT
emr_id,
CONCAT(@partition,'-',encounter_id) "encounter_id",
encounter_datetime ,
encounter_location ,
site ,
CONCAT(@partition,'-',visit_id) "visit_id",
visit_location,
date_entered ,
user_entered ,
encounter_provider ,
smoking ,
alcohol ,
drugs ,
hiv_test ,
hiv_test_date ,
hiv_test_result,
diabetes ,
type_1_diabetes ,
type_2_diabetes ,
hypertension ,
asthma ,
referal,
ecog_status ,
ecog_date ,
ecog_evaluated ,
zldsi_status ,
zldsi_date ,
zldsi_evaluated ,
psych_referral ,
disposition ,
comment ,
next_visit_date 
FROM oncology_intake;