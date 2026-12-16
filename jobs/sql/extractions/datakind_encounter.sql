set @partition = '${partitionNum}';

DROP TEMPORARY TABLE IF EXISTS temp_obs_count;
CREATE TEMPORARY TABLE temp_obs_count AS
SELECT encounter_id, COUNT(obs_id) obs_count FROM obs o WHERE o.voided = 0 GROUP BY o.encounter_id;
CREATE INDEX temp_obs_count_ei ON temp_obs_count(encounter_id);

-- provider: as provider(), the first non-voided encounter_provider (by id) whose provider has a name
DROP TEMPORARY TABLE IF EXISTS temp_datakind_provider;
CREATE TEMPORARY TABLE temp_datakind_provider
(
    encounter_id          INT(11) PRIMARY KEY,
    encounter_provider_id INT(11),
    provider_name         VARCHAR(255)
);
INSERT INTO temp_datakind_provider (encounter_id, encounter_provider_id)
SELECT ep.encounter_id, MIN(ep.encounter_provider_id)
FROM encounter_provider ep
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
WHERE ep.voided = 0
AND EXISTS (SELECT 1 FROM person_name pn WHERE pn.person_id = pv.person_id AND pn.voided = 0)
GROUP BY ep.encounter_id;

UPDATE temp_datakind_provider p
INNER JOIN encounter_provider ep ON ep.encounter_provider_id = p.encounter_provider_id
INNER JOIN provider pv ON pv.provider_id = ep.provider_id
INNER JOIN (SELECT person_id, MIN(person_name_id) AS person_name_id FROM person_name
            WHERE voided = 0 AND person_id IN (SELECT person_id FROM provider)
            GROUP BY person_id) n ON n.person_id = pv.person_id
INNER JOIN person_name pn ON pn.person_name_id = n.person_name_id
SET p.provider_name = CONCAT(pn.given_name, ' ', pn.family_name);


DROP TEMPORARY TABLE IF EXISTS temp_datakind_enc;
CREATE TEMPORARY TABLE temp_datakind_enc
AS
SELECT
    e.patient_id,
    e.encounter_id 'encounter_id',
    e.encounter_datetime 'encounter_datetime',
    et.name 'encounter_type',
    loc.name 'encounter_location',
    CAST(NULL AS CHAR(255)) 'site',
    e.visit_id,
    CAST(NULL AS CHAR(255)) 'visit_location',
    pr.provider_name 'provider',
    e.date_created 'date_entered',
    IFNULL(u.username, u.system_id) 'user_entered',
    e.date_changed,
    toc.obs_count
FROM
    encounter e
    LEFT JOIN temp_obs_count toc ON toc.encounter_id = e.encounter_id
    LEFT JOIN encounter_type et ON et.encounter_type_id = e.encounter_type AND et.retired = 0
    LEFT JOIN location loc ON loc.location_id = e.location_id
    LEFT JOIN temp_datakind_provider pr ON pr.encounter_id = e.encounter_id
    LEFT JOIN users u ON u.user_id = e.creator
WHERE
    e.voided = 0 ORDER BY e.patient_id;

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

/*
-- index asc
DROP TEMPORARY TABLE IF EXISTS temp_datakind_index_asc;
CREATE TEMPORARY TABLE temp_datakind_index_asc
(
    SELECT
            patient_id,
            encounter_id,
            index_asc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_asc,
            patient_id,
            encounter_id,
            @u:= patient_id
      FROM temp_datakind_enc,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, encounter_id ASC
        ) index_ascending );

-- index
CREATE INDEX temp_datakind_index_asc_patientid ON temp_datakind_index_asc(patient_id);
CREATE INDEX temp_datakind_index_asc_encounterid ON temp_datakind_index_asc(encounter_id);
CREATE INDEX temp_datakind_index_asc_indexasc ON temp_datakind_index_asc(index_asc);

-- index desc
DROP TEMPORARY TABLE IF EXISTS temp_datakind_index_desc;
CREATE TEMPORARY TABLE temp_datakind_index_desc
(
    SELECT
            patient_id,
            encounter_id,
            index_desc
FROM (SELECT
            @r:= IF(@u = patient_id, @r + 1,1) index_desc,
            patient_id,
            encounter_id,
            @u:= patient_id
      FROM temp_datakind_enc,
        (SELECT @r:= 1) AS r,
        (SELECT @u:= 0) AS u
      ORDER BY patient_id, encounter_id DESC
        ) index_descending );

-- indexes
CREATE INDEX temp_datakind_index_desc_patientid ON temp_datakind_index_desc(patient_id);
CREATE INDEX temp_datakind_index_desc_encounterid ON temp_datakind_index_desc(encounter_id);
CREATE INDEX temp_datakind_index_desc_indexasc ON temp_datakind_index_desc(index_desc);
*/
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
-- JOIN temp_datakind_index_asc td ON t.encounter_id = td.encounter_id
-- JOIN temp_datakind_index_desc te ON t.encounter_id = te.encounter_id
;
