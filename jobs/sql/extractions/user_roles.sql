SET sql_safe_updates = 0;

DROP TEMPORARY TABLE IF EXISTS temp_user_roles;

CREATE TEMPORARY TABLE temp_user_roles (
    user_id             int,
    username            varchar(50),
    first_name          varchar(50),
    last_name           varchar(50),
    role_type           varchar(50),
    role_value          varchar(255),
    account_enabled     bit,
    created_date        datetime,
    created_by          varchar(50),
    last_login_date     datetime,
    num_logins_recorded int
);

INSERT INTO temp_user_roles(user_id, role_type, role_value)
SELECT      ur.user_id, 'Application Role', substring_index(ur.role, 'Application Role: ', -1)
FROM        user_role ur
WHERE       ur.role like 'Application Role: %'
;

INSERT INTO temp_user_roles(user_id, role_type, role_value)
SELECT      ur.user_id, 'Privilege Level', substring_index(ur.role, 'Privilege Level: ', -1)
FROM        user_role ur
WHERE       ur.role like 'Privilege Level: %'
;

INSERT INTO temp_user_roles(user_id, role_type, role_value)
SELECT      ur.user_id, 'Privilege Level', ur.role
FROM        user_role ur
WHERE       ur.role not like 'Application Role: %' and ur.role not like 'Privilege Level: %'
;

INSERT INTO temp_user_roles(user_id, role_type, role_value)
SELECT      u.user_id, 'Provider Type', provider_role_name(p.provider_role_id)
FROM        provider p
INNER JOIN  users u on u.person_id = p.person_id
;

create index temp_user_roles_ui on temp_user_roles(user_id);

-- user details and logins, once per user (a user has several roles)
DROP TEMPORARY TABLE IF EXISTS temp_user_roles_users;
CREATE TEMPORARY TABLE temp_user_roles_users (
    user_id             int primary key,
    first_name          varchar(50),
    last_name           varchar(50),
    last_login_date     datetime,
    num_logins_recorded int
);
INSERT INTO temp_user_roles_users(user_id, first_name, last_name)
SELECT      u.user_id, person_given_name(u.person_id), person_family_name(u.person_id)
FROM        users u
WHERE       u.user_id in (select user_id from temp_user_roles)
;

-- logins per user, in one grouped pass (as user_latest_login() and user_num_logins())
UPDATE temp_user_roles_users t
LEFT JOIN (SELECT user_id, max(event_datetime) as last_login_date, count(*) as num_logins
           FROM   authentication_event_log
           WHERE  event_type = 'LOGIN_SUCCEEDED'
           AND    user_id is not null
           GROUP BY user_id) l ON l.user_id = t.user_id
SET t.last_login_date = l.last_login_date,
    t.num_logins_recorded = ifnull(l.num_logins, 0);

UPDATE temp_user_roles ur
INNER JOIN users u on ur.user_id = u.user_id
INNER JOIN temp_user_roles_users tu on tu.user_id = u.user_id
LEFT JOIN users c on c.user_id = u.creator
SET
    ur.username = ifnull(u.username, u.system_id),
    ur.first_name = tu.first_name,
    ur.last_name = tu.last_name,
    ur.account_enabled = if(u.retired, false, true),
    ur.created_date = u.date_created,
    ur.created_by = ifnull(c.username, c.system_id)
;

UPDATE temp_user_roles ur
LEFT JOIN temp_user_roles_users tu on tu.user_id = ur.user_id
SET ur.last_login_date = tu.last_login_date,
    ur.num_logins_recorded = ifnull(tu.num_logins_recorded, 0);

ALTER TABLE temp_user_roles DROP COLUMN user_id;

-- Select all out of table
SELECT * FROM temp_user_roles;