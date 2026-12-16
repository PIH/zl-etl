set @reg_encounter_type = (select encounter_type_id from
encounter_type where uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6');
SELECT person_attribute_type_id INTO @healthCenterAttr FROM person_attribute_type WHERE uuid = '8d87236c-c2cc-11de-8d13-0010c6dffd0f';

SELECT
    p.patient_id,
    encounter_datetime 'registration_date',
    d.death_date,
	p.date_created 'patient_date_created',
    p.date_changed 'patient_date_changed',
    e.date_created 'encouter_date_created',
    e.date_changed 'encounter_date_changed',
    -- Sets health_center from the patient's registered Health Center person attribute (stored as a location reference).
    l.name 'health_center'
FROM
    patient p
        LEFT JOIN
    -- one registration encounter per patient: the first (lowest encounter_id), as loc_registered() does
    (SELECT patient_id, MIN(encounter_id) AS encounter_id
     FROM encounter
     WHERE voided = 0
     AND encounter_type = @reg_encounter_type
     GROUP BY patient_id) re ON re.patient_id = p.patient_id
        LEFT JOIN
    encounter e ON e.encounter_id = re.encounter_id
        LEFT JOIN
    person d ON d.person_id = p.patient_id
        AND d.voided = 0
        LEFT JOIN
    -- one health center per patient: the latest attribute (highest id), as all_patients does
    (SELECT person_id, MAX(person_attribute_id) AS person_attribute_id
     FROM person_attribute
     WHERE voided = 0
     AND person_attribute_type_id = @healthCenterAttr
     GROUP BY person_id) hc ON hc.person_id = p.patient_id
        LEFT JOIN
    person_attribute pa ON pa.person_attribute_id = hc.person_attribute_id
        LEFT JOIN
    location l ON l.location_id = pa.value
WHERE p.voided = 0
ORDER BY p.patient_id;