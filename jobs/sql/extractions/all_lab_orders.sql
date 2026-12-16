-- set @startDate='2020-01-01';
-- set @endDate='2021-08-14';
set @partition = '${partitionNum}';
SET @locale = GLOBAL_PROPERTY_VALUE('default_locale', 'en');
SET sql_safe_updates = 0;

-- ---------------------------------------------------------------
-- Resolve lookups once up front (several were being called per row)
-- ---------------------------------------------------------------
SELECT order_type_id INTO @testOrder FROM order_type WHERE uuid = '52a447d3-a64a-11e3-9aeb-50e549534c5e';
SELECT encounter_type_id INTO @specimenCollEnc FROM encounter_type WHERE uuid = '39C09928-0CAB-4DBA-8E48-39C631FA4286';
SET @primary_id_uuid      = METADATA_UUID('org.openmrs.module.emrapi', 'emr.primaryIdentifierType');
SET @order_number_c       = CONCEPT_FROM_MAPPING('PIH','10781');
SET @test_location_c      = CONCEPT_FROM_MAPPING('PIH','11791');
SET @result_date_c        = CONCEPT_FROM_MAPPING('PIH','Date of test results');
SET @coll_date_estimated_c = CONCEPT_FROM_MAPPING('PIH','11781');
SELECT encounter_type_id INTO @registration_enc_type FROM encounter_type WHERE uuid = '873f968a-73a8-4f9c-ac78-9f4778b751b6';

-- date window: same meaning as DATE(date_activated) between the two dates,
-- written so date_activated isn't wrapped in a function
SET @startDateTime = DATE(@startDate);
SET @endDateExcl   = DATE_ADD(DATE(@endDate), INTERVAL 1 DAY);

DROP TEMPORARY TABLE IF EXISTS temp_report;
CREATE TEMPORARY TABLE temp_report
(
    patient_id      INT,
    emr_id          VARCHAR(255),
    specimen_encounter_id INT,
    order_encounter_id INT,
    visit_id             INT,
    loc_registered  VARCHAR(255),
    unknown_patient CHAR(1),
    gender          CHAR(1),
    age_at_encounter      INT,
    order_number    VARCHAR(255),
    order_reason_concept_id INT(11),
    order_reason    VARCHAR(255),
    accession_number VARCHAR(255),
    order_concept_id INT,
    orderable       VARCHAR(255),
    status          VARCHAR(255),
    user_entered         VARCHAR(255),
    orderer_provider_type VARCHAR(255),
    order_datetime  DATETIME,
    date_stopped    DATETIME,
    auto_expire_date DATETIME,
    fulfiller_status VARCHAR(255),
    ordering_location VARCHAR(255),
    visit_location       VARCHAR(255),
    site             VARCHAR(255),
    urgency         VARCHAR(255),
    specimen_collection_datetime DATETIME,
    collection_date_estimated VARCHAR(255),
    test_location  VARCHAR(255),
    result_date     DATETIME
);

-- load temporary table with all lab test orders within the date range
INSERT INTO temp_report (
    patient_id,
    order_number,
    accession_number,
    order_concept_id,
    order_encounter_id,
    order_datetime,
    date_stopped,
    auto_expire_date,
    fulfiller_status,
    urgency,
    order_reason_concept_id
)
SELECT
    o.patient_id,
    o.order_number,
    o.accession_number,
    o.concept_id,
    o.encounter_id,
    o.date_activated,
    o.date_stopped,
    o.auto_expire_date,
    o.fulfiller_status,
    o.urgency,
    o.order_reason
FROM
    orders o
WHERE o.order_type_id =@testOrder
      AND o.voided = 0
      AND order_action = 'NEW'
      AND (@startDateTime IS NULL OR o.date_activated >= @startDateTime)
      AND (@endDateExcl   IS NULL OR o.date_activated <  @endDateExcl);

## REMOVE TEST PATIENTS
DELETE
FROM temp_report
WHERE patient_id IN
      (
          SELECT a.person_id
          FROM person_attribute a
          INNER JOIN person_attribute_type t ON a.person_attribute_type_id = t.person_attribute_type_id
          WHERE a.value = 'true'
          AND t.name = 'Test Patient'
      );

CREATE INDEX temp_report_on  ON temp_report(order_number);
CREATE INDEX temp_report_oei ON temp_report(order_encounter_id);

-- ---------------------------------------------------------------
-- patient level columns (one row per patient, filled in one statement)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_patient_columns;
CREATE TEMPORARY TABLE temp_patient_columns
(
    patient_id      INT PRIMARY KEY,
    emr_id          VARCHAR(255),
    loc_registered_id INT,
    loc_registered  VARCHAR(255),
    unknown_patient CHAR(1),
    gender          CHAR(1)
);

insert into temp_patient_columns (patient_id, gender)
select x.patient_id,
       p.gender  -- GENDER() inlined
from (select distinct patient_id from temp_report where patient_id is not null) x
left join person p on p.person_id = x.patient_id and p.voided = 0;

-- identifiers as patient_identifier(): non-voided, of the type, preferred then latest created then highest id
drop temporary table if exists temp_lo_emr_ids;
create temporary table temp_lo_emr_ids
(patient_identifier_id int primary key, patient_id int, identifier varchar(50), preferred tinyint(1), date_created datetime,
 index temp_lo_emr_ids_pick (patient_id, preferred, date_created, patient_identifier_id))
select i.patient_identifier_id, i.patient_id, i.identifier, i.preferred, i.date_created
from patient_identifier i
inner join patient_identifier_type pit on pit.patient_identifier_type_id = i.identifier_type
where (pit.name = @primary_id_uuid or pit.uuid = @primary_id_uuid)
  and i.voided = 0
  and i.patient_id in (select patient_id from temp_patient_columns);
update temp_patient_columns t set t.emr_id = (select i.identifier from temp_lo_emr_ids i where i.patient_id = t.patient_id order by i.preferred desc, i.date_created desc, i.patient_identifier_id desc limit 1);

-- unknown patients as unknown_patient(): a non-voided 'Unknown patient' attribute
drop temporary table if exists temp_lo_unknown;
create temporary table temp_lo_unknown (person_id int primary key)
select distinct a.person_id
from person_attribute a
inner join person_attribute_type pat on pat.person_attribute_type_id = a.person_attribute_type_id
where pat.name = 'Unknown patient'
  and a.voided = 0
  and a.person_id in (select patient_id from temp_patient_columns);
update temp_patient_columns t
inner join temp_lo_unknown u on u.person_id = t.patient_id
set t.unknown_patient = '1';

-- CHANGED: location of the most recent registration encounter (LOC_REGISTERED() took an arbitrary one)
-- the patients' registration encounters, read once, then picked per patient
DROP TEMPORARY TABLE IF EXISTS temp_lo_registration;
CREATE TEMPORARY TABLE temp_lo_registration
(patient_id INT, encounter_datetime DATETIME, encounter_id INT, location_id INT,
 INDEX (patient_id, encounter_datetime, encounter_id))
select r.patient_id, r.encounter_datetime, r.encounter_id, r.location_id
from encounter r
inner join temp_patient_columns x on x.patient_id = r.patient_id
where r.encounter_type = @registration_enc_type
  and r.voided = 0;

update temp_patient_columns t
set t.loc_registered_id =
      (select r.location_id from temp_lo_registration r
        where r.patient_id = t.patient_id
        order by r.encounter_datetime desc, r.encounter_id desc
        limit 1);

update temp_patient_columns t
inner join location l on l.location_id = t.loc_registered_id
set t.loc_registered = l.name;

-- ---------------------------------------------------------------
-- specimen collection encounters: only those whose order number is in the report
-- (was every specimen encounter ever; the order-number concept was looked up per row)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_spec;
CREATE TEMPORARY TABLE temp_spec
(
    specimen_encounter_id INT,
    order_number   VARCHAR(255),
    encounter_datetime DATETIME
   );

CREATE  INDEX order_number ON temp_spec(order_number);

INSERT INTO temp_spec (
    specimen_encounter_id,
    order_number,
    encounter_datetime
)
SELECT
    e.encounter_id,
    o.value_text,
    e.encounter_datetime
FROM
    encounter e
    INNER JOIN obs o ON o.encounter_id = e.encounter_id AND o.voided = 0 AND o.concept_id = @order_number_c
WHERE e.encounter_type = @specimenCollEnc
      AND e.voided = 0
      AND o.value_text IN (SELECT order_number FROM temp_report);

-- CHANGED: if an order has more than one specimen encounter, use the most recent one
-- (latest encounter_datetime, then highest encounter_id). Was an arbitrary one.
UPDATE temp_report t
  SET t.specimen_encounter_id =
      (SELECT ts.specimen_encounter_id
         FROM temp_spec ts
        WHERE ts.order_number = t.order_number
        ORDER BY ts.encounter_datetime DESC, ts.specimen_encounter_id DESC
        LIMIT 1);

-- ---------------------------------------------------------------
-- specimen-encounter level columns, once per specimen encounter
-- (same joins as before, but on one row per encounter instead of one per order)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_spec_enc;
CREATE TEMPORARY TABLE temp_spec_enc
(
    encounter_id                 INT PRIMARY KEY,
    specimen_collection_datetime DATETIME,
    collection_date_estimated    VARCHAR(255),
    test_location                VARCHAR(255),
    result_date                  DATETIME
);

INSERT INTO temp_spec_enc (encounter_id, specimen_collection_datetime)
SELECT e.encounter_id, e.encounter_datetime
FROM (SELECT DISTINCT specimen_encounter_id FROM temp_report WHERE specimen_encounter_id IS NOT NULL) x
INNER JOIN encounter e ON e.encounter_id = x.specimen_encounter_id;

-- the specimen encounters' obs of the three questions, read once
DROP TEMPORARY TABLE IF EXISTS temp_spec_obs;
CREATE TEMPORARY TABLE temp_spec_obs
(obs_id INT PRIMARY KEY, encounter_id INT, concept_id INT, value_coded INT, value_datetime DATETIME, date_created DATETIME,
 INDEX (encounter_id, concept_id))
select o.obs_id, o.encounter_id, o.concept_id, o.value_coded, o.value_datetime, o.date_created
from obs o
inner join temp_spec_enc t on t.encounter_id = o.encounter_id
where o.voided = 0
  and o.concept_id in (@test_location_c, @result_date_c, @coll_date_estimated_c);

-- CHANGED: if a specimen encounter has more than one of these obs, use the most recent
-- (results date: latest results date; test location / date estimated: latest entered).
-- Was an arbitrary one.
update temp_spec_enc t
set t.test_location =
      (select concept_name(o.value_coded, @locale)
         from temp_spec_obs o
        where o.encounter_id = t.encounter_id and o.concept_id = @test_location_c
        order by o.date_created desc, o.obs_id desc
        limit 1);
-- (a temporary table can be read only once per statement)
update temp_spec_enc t
set t.result_date =
      (select o.value_datetime
         from temp_spec_obs o
        where o.encounter_id = t.encounter_id and o.concept_id = @result_date_c
        order by o.value_datetime desc, o.date_created desc, o.obs_id desc
        limit 1);
update temp_spec_enc t
set t.collection_date_estimated =
      (select concept_name(o.value_coded, @locale)
         from temp_spec_obs o
        where o.encounter_id = t.encounter_id and o.concept_id = @coll_date_estimated_c
        order by o.date_created desc, o.obs_id desc
        limit 1);

-- ---------------------------------------------------------------
-- order-encounter level columns, once per order encounter
-- (an order encounter usually holds several orders)
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_order_enc;
CREATE TEMPORARY TABLE temp_order_enc
(
    encounter_id          INT PRIMARY KEY,
    patient_id            INT,
    visit_id              INT,
    location_id           INT,
    encounter_datetime    DATETIME,
    age_at_encounter      INT,
    user_entered          VARCHAR(255),
    orderer_provider_type VARCHAR(255),
    ordering_location     VARCHAR(255),
    enc_site              VARCHAR(255),
    visit_location_found  INT,
    visit_location        VARCHAR(255)
);

INSERT INTO temp_order_enc
    (encounter_id, patient_id, visit_id, location_id, encounter_datetime)
SELECT e.encounter_id,
       e.patient_id,
       e.visit_id,
       e.location_id,
       e.encounter_datetime
FROM (SELECT DISTINCT order_encounter_id FROM temp_report WHERE order_encounter_id IS NOT NULL) x
INNER JOIN encounter e ON e.encounter_id = x.order_encounter_id;

-- age_at_enc() inlined
update temp_order_enc t
inner join person p on p.person_id = t.patient_id
set t.age_at_encounter = TIMESTAMPDIFF(YEAR, p.birthdate, t.encounter_datetime);

-- ENCOUNTER_LOCATION_NAME() inlined
update temp_order_enc t
inner join location l on l.location_id = t.location_id
set t.ordering_location = l.name;

-- site of each encounter location, once per location
DROP TEMPORARY TABLE IF EXISTS temp_lo_sites;
CREATE TEMPORARY TABLE temp_lo_sites (location_id INT PRIMARY KEY, site VARCHAR(255))
select ls.location_id, ls.site
from (select distinct location_id from temp_order_enc where location_id is not null) x
inner join locations ls on ls.location_id = x.location_id;

update temp_order_enc t
inner join temp_lo_sites ls on ls.location_id = t.location_id
set t.enc_site = ls.site;

-- visit location (when the visit's location exists)
update temp_order_enc t
inner join visit v on v.visit_id = t.visit_id
inner join location lv on lv.location_id = v.location_id
set t.visit_location_found = 1,
    t.visit_location = lv.name;

-- provider (as provider()): the encounter's first non-voided encounter_provider (lowest id) whose provider
-- has a non-voided name, named by that person's lowest non-voided person_name_id
drop temporary table if exists temp_lo_provider;
create temporary table temp_lo_provider (encounter_id int primary key, encounter_provider_id int, person_id int, provider_name varchar(255));
insert into temp_lo_provider (encounter_id, encounter_provider_id)
select ep.encounter_id, min(ep.encounter_provider_id)
from encounter_provider ep
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
and ep.encounter_id in (select encounter_id from temp_order_enc)
and exists (select 1 from person_name pn where pn.person_id = pv.person_id and pn.voided = 0)
group by ep.encounter_id;

update temp_lo_provider p
inner join encounter_provider ep on ep.encounter_provider_id = p.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
set p.person_id = pv.person_id;
create index temp_lo_provider_pi on temp_lo_provider(person_id);

drop temporary table if exists temp_lo_provider_name;
create temporary table temp_lo_provider_name (person_id int primary key, person_name_id int)
select pn.person_id, min(pn.person_name_id) as person_name_id
from person_name pn
where pn.voided = 0
and pn.person_id in (select person_id from temp_lo_provider)
group by pn.person_id;

update temp_lo_provider p
inner join temp_lo_provider_name n on n.person_id = p.person_id
inner join person_name pn on pn.person_name_id = n.person_name_id
set p.provider_name = concat(pn.given_name, ' ', pn.family_name);

update temp_order_enc t
inner join temp_lo_provider p on p.encounter_id = t.encounter_id
set t.user_entered = p.provider_name;

-- provider type (as PROVIDER_TYPE()): role of the encounter's first non-voided encounter_provider whose
-- provider has a role
DROP TEMPORARY TABLE IF EXISTS temp_lo_roles;
CREATE TEMPORARY TABLE temp_lo_roles (provider_role_id INT PRIMARY KEY, name VARCHAR(255));
insert into temp_lo_roles (provider_role_id)
select distinct pv.provider_role_id
from encounter_provider ep
inner join provider pv on pv.provider_id = ep.provider_id
where ep.voided = 0
  and pv.provider_role_id is not null
  and ep.encounter_id in (select encounter_id from temp_order_enc);
update temp_lo_roles set name = provider_role_name(provider_role_id);
delete from temp_lo_roles where name is null;

DROP TEMPORARY TABLE IF EXISTS temp_lo_provider_type;
CREATE TEMPORARY TABLE temp_lo_provider_type (encounter_id INT PRIMARY KEY, encounter_provider_id INT)
select ep.encounter_id, min(ep.encounter_provider_id) as encounter_provider_id
from encounter_provider ep
inner join provider pv on pv.provider_id = ep.provider_id
inner join temp_lo_roles r on r.provider_role_id = pv.provider_role_id
where ep.voided = 0
  and ep.encounter_id in (select encounter_id from temp_order_enc)
group by ep.encounter_id;

update temp_order_enc t
inner join temp_lo_provider_type pt on pt.encounter_id = t.encounter_id
inner join encounter_provider ep on ep.encounter_provider_id = pt.encounter_provider_id
inner join provider pv on pv.provider_id = ep.provider_id
inner join temp_lo_roles r on r.provider_role_id = pv.provider_role_id
set t.orderer_provider_type = r.name;

-- ---------------------------------------------------------------
-- concept names, once per concept
-- ---------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS temp_orderables;
CREATE TEMPORARY TABLE temp_orderables
(concept_id INT PRIMARY KEY,
 name       VARCHAR(255));
INSERT INTO temp_orderables
SELECT c.order_concept_id, IFNULL(CONCEPT_NAME(c.order_concept_id, @locale),CONCEPT_NAME(c.order_concept_id, 'en'))
FROM (SELECT DISTINCT order_concept_id FROM temp_report WHERE order_concept_id IS NOT NULL) c;

DROP TEMPORARY TABLE IF EXISTS temp_order_reasons;
CREATE TEMPORARY TABLE temp_order_reasons
(concept_id INT PRIMARY KEY,
 name       VARCHAR(255));
INSERT INTO temp_order_reasons
SELECT c.order_reason_concept_id, CONCEPT_NAME(c.order_reason_concept_id, @locale)
FROM (SELECT DISTINCT order_reason_concept_id FROM temp_report WHERE order_reason_concept_id IS NOT NULL) c;

-- ---------------------------------------------------------------
-- fill everything in one pass
-- ---------------------------------------------------------------
UPDATE temp_report t
LEFT JOIN temp_patient_columns p ON p.patient_id   = t.patient_id
LEFT JOIN temp_order_enc oe      ON oe.encounter_id = t.order_encounter_id
LEFT JOIN temp_spec_enc se       ON se.encounter_id = t.specimen_encounter_id
LEFT JOIN temp_orderables ob     ON ob.concept_id   = t.order_concept_id
LEFT JOIN temp_order_reasons r   ON r.concept_id    = t.order_reason_concept_id
SET t.emr_id                       = p.emr_id,
    t.gender                       = p.gender,
    t.loc_registered               = p.loc_registered,
    t.unknown_patient              = p.unknown_patient,
    -- age_at_enc() only returned a value when the order's patient is the encounter's patient
    t.age_at_encounter             = IF(oe.patient_id = t.patient_id, oe.age_at_encounter, NULL),
    t.orderable                    = ob.name,
    t.order_reason                 = r.name,
    t.user_entered                 = oe.user_entered,
    t.orderer_provider_type        = oe.orderer_provider_type,
    t.ordering_location            = oe.ordering_location,
    t.visit_id                     = oe.visit_id,
    -- site: Visit Location when the visit has one, otherwise the encounter location's site
    t.visit_location               = oe.visit_location,
    t.site                         = IF(oe.visit_location_found = 1, oe.visit_location, oe.enc_site),
    t.specimen_collection_datetime = se.specimen_collection_datetime,
    t.test_location                = se.test_location,
    t.result_date                  = se.result_date,
    t.collection_date_estimated    = se.collection_date_estimated,
    -- status is derived by the order fulfiller status and other fields
    t.status =
    CASE
       WHEN t.date_stopped IS NOT NULL AND t.specimen_encounter_id IS NULL THEN 'Cancelled'
       WHEN t.auto_expire_date < CURDATE() AND t.specimen_encounter_id IS NULL THEN 'Expired'
       WHEN t.fulfiller_status = 'COMPLETED' THEN 'Reported'
       WHEN t.fulfiller_status = 'IN_PROGRESS' THEN 'Collected'
       WHEN t.fulfiller_status = 'EXCEPTION' THEN 'Not Performed'
       ELSE 'Ordered'
    END;

-- final output
SELECT
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',patient_id),patient_id) "patient_id",
emr_id,
loc_registered,
unknown_patient,
gender,
age_at_encounter,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',order_number),order_number) "order_number",
order_reason,
accession_number "Lab_ID",
orderable,
status,
user_entered,
orderer_provider_type,
order_datetime,
ordering_location,
if(@partition REGEXP '^[0-9]+$' = 1,concat(@partition,'-',visit_id),visit_id) "visit_id",
visit_location,
site,
urgency,
specimen_collection_datetime,
collection_date_estimated,
test_location,
result_date
FROM temp_report;
