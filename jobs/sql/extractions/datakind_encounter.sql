set @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_obs_count;
CREATE TEMPORARY TABLE temp_obs_count AS
SELECT encounter_id, COUNT(obs_id) obs_count FROM obs o WHERE o.voided = 0 GROUP BY o.encounter_id;


DROP TEMPORARY TABLE IF EXISTS temp_datakind_enc;
CREATE TEMPORARY TABLE temp_datakind_enc
AS
SELECT
    patient_id,
    e.encounter_id 'encounter_id',
    e.encounter_datetime 'encounter_datetime',
    ENCOUNTER_TYPE_NAME(e.encounter_id) 'encounter_type',
    ENCOUNTER_LOCATION_NAME(e.encounter_id) 'encounter_location',
    CAST(NULL AS CHAR(255)) 'site',
    e.visit_id,
    CAST(NULL AS CHAR(255)) 'visit_location',
    PROVIDER(e.encounter_id) 'provider',
    date_created 'date_entered',
    username(creator) 'user_entered',
    date_changed,
    toc.obs_count
FROM
    encounter e
    LEFT JOIN temp_obs_count toc ON toc.encounter_id = e.encounter_id
WHERE
    voided = 0 ORDER BY e.patient_id;

-- index
CREATE INDEX temp_datakind_enc_patientid ON temp_datakind_enc(patient_id);
CREATE INDEX temp_datakind_enc_encounterid ON temp_datakind_enc(encounter_id);

-- Sets site as the Visit Location ancestor of the encounter location (fallback for rows with no visit).
UPDATE temp_datakind_enc t
INNER JOIN encounter e ON e.encounter_id = t.encounter_id
INNER JOIN locations l ON l.location_id = e.location_id
SET t.site = l.site;

-- Sets visit_location from the visit's location.
-- Overrides site with visit_location when a visit exists, since visits are
-- associated directly with the Visit Location — more accurate than the ancestor walk.
UPDATE temp_datakind_enc t
INNER JOIN visit v ON v.visit_id = t.visit_id
INNER JOIN locations l ON l.location_id = v.location_id
SET t.visit_location = l.location_name,
    t.site = l.location_name;

SELECT
concat(@partition,'-',t.patient_id),
    concat(@partition,'-',t.encounter_id),
    t.encounter_datetime,
    t.encounter_type,
    t.encounter_location,
    t.site,
    concat(@partition,'-',t.visit_id) as visit_id,
    t.visit_location,
    t.provider,
    t.date_entered,
    t.user_entered,
    t.date_changed,
    t.obs_count,
    null as index_asc,
    null as index_desc
FROM temp_datakind_enc t
--JOIN temp_datakind_index_asc td ON t.encounter_id = td.encounter_id
--JOIN temp_datakind_index_desc te ON t.encounter_id = te.encounter_id
;
