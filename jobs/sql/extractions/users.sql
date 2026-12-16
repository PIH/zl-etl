SET sql_safe_updates = 0;

DROP TEMPORARY TABLE IF EXISTS temp_users;

CREATE TEMPORARY TABLE temp_users (
    user_id             int,
    username            varchar(50),
    first_name          varchar(50),
    last_name           varchar(50),
    email               varchar(500),
    account_enabled     bit,
    created_date        datetime,
    created_by          varchar(50),
    provider_type       varchar(255),
    last_login_date     datetime,
    num_logins_recorded int,
    mfa_status          varchar(50),
    uuid                char(38),
    provider_uuid       char(38)
);

-- each user's provider, picked once per user (P4)
DROP TEMPORARY TABLE IF EXISTS temp_users_provider;
CREATE TEMPORARY TABLE temp_users_provider (
    user_id     int primary key,
    provider_id int
);
INSERT INTO temp_users_provider(user_id, provider_id)
SELECT      u.user_id,
            (
                SELECT   p2.provider_id
                FROM     provider p2
                WHERE    p2.person_id = u.person_id
                ORDER BY p2.retired ASC, p2.provider_id DESC
                LIMIT    1
            )
FROM        users u
;

-- logins per user, in one grouped pass (as user_latest_login() and user_num_logins())
DROP TEMPORARY TABLE IF EXISTS temp_users_logins;
CREATE TEMPORARY TABLE temp_users_logins (
    user_id         int primary key,
    last_login_date datetime,
    num_logins      int
);
INSERT INTO temp_users_logins(user_id, last_login_date, num_logins)
SELECT      user_id, max(event_datetime), count(*)
FROM        authentication_event_log
WHERE       event_type = 'LOGIN_SUCCEEDED'
AND         user_id is not null
GROUP BY    user_id
;

INSERT INTO temp_users(user_id, username, first_name, last_name, account_enabled, created_date, created_by, provider_type, email, uuid, provider_uuid)
SELECT      u.user_id,
            ifnull(u.username, u.system_id),
            person_given_name(u.person_id),
            person_family_name(u.person_id),
            if(u.retired, false, true),
            u.date_created,
            ifnull(c.username, c.system_id),
            provider_role_name(prov.provider_role_id),
            u.email,
            u.uuid,
            prov.uuid
FROM        users u
LEFT JOIN   users c ON c.user_id = u.creator
LEFT JOIN   temp_users_provider tp ON tp.user_id = u.user_id
LEFT JOIN   provider prov
                ON  prov.person_id = u.person_id
                AND prov.provider_id = tp.provider_id
;

CREATE INDEX temp_users_ui ON temp_users(user_id);

UPDATE temp_users u
LEFT JOIN temp_users_logins l ON l.user_id = u.user_id
SET u.last_login_date = l.last_login_date,
    u.num_logins_recorded = ifnull(l.num_logins, 0);

-- as user_property_value(user_id, 'authentication.secondaryType', 'disabled')
UPDATE temp_users u
LEFT JOIN user_property up ON up.user_id = u.user_id AND up.property = 'authentication.secondaryType'
SET u.mfa_status = if(up.property_value is null or up.property_value = '', 'disabled', up.property_value);
UPDATE temp_users u SET u.mfa_status = 'question' where u.mfa_status = 'secret';
UPDATE temp_users u SET u.mfa_status = 'authenticator' where u.mfa_status = 'totp';

ALTER TABLE temp_users DROP COLUMN user_id;

-- Select all out of table
SELECT * FROM temp_users;