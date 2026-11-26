-- =====================================================================
-- PHASE 4 : Security - role based access control (RBAC)
-- Run as : root (needs CREATE USER / CREATE ROLE / GRANT OPTION)
--
-- Roles
--   role_hr_admin : full DATA access (SELECT/INSERT/UPDATE/DELETE) and EXECUTE
--                   on every procedure/function in payroll_db.  No DDL, no
--                   user management (least privilege).
--   role_employee : READ-ONLY, and only through four "own records" views.
--                   No privilege on any base table and no EXECUTE at all.
--
-- How "own records only" works
--   Each employee has a personal MySQL login (emp<ID>, e.g. emp3).  The views
--   filter rows with   db_user_map.db_user = SUBSTRING_INDEX(USER(),'@',1)
--   USER() is the account that actually connected, so an employee cannot see
--   another person's rows no matter what query they write.
--
-- Roles are not active automatically after login: clients run  SET ROLE ALL;
-- (the Python app does this).  hr_admin has a default role set below.
-- =====================================================================
USE payroll_db;

CREATE ROLE IF NOT EXISTS 'role_hr_admin', 'role_employee';

-- ---------------------------------------------------------------------
-- 1. own-record views (employee-facing)
-- ---------------------------------------------------------------------
CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_my_profile AS
SELECT e.emp_code, e.full_name, e.email, e.phone,
       d.dept_name, e.designation, e.join_date
  FROM employee e
  JOIN department d  ON d.dept_id = e.dept_id
  JOIN db_user_map m ON m.emp_id  = e.emp_id
 WHERE m.db_user = SUBSTRING_INDEX(USER(), '@', 1);

CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_my_attendance AS
SELECT e.emp_code, a.att_date, a.check_in, a.check_out, a.status
  FROM attendance a
  JOIN employee e    ON e.emp_id = a.emp_id
  JOIN db_user_map m ON m.emp_id = a.emp_id
 WHERE m.db_user = SUBSTRING_INDEX(USER(), '@', 1);

CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_my_leaves AS
SELECT e.emp_code, l.leave_type, l.start_date, l.end_date, l.status, l.reason, l.applied_on
  FROM leave_request l
  JOIN employee e    ON e.emp_id = l.emp_id
  JOIN db_user_map m ON m.emp_id = l.emp_id
 WHERE m.db_user = SUBSTRING_INDEX(USER(), '@', 1);

CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_my_payroll AS
SELECT e.emp_code,
       CONCAT(p.pay_year, '-', LPAD(p.pay_month, 2, '0')) AS pay_period,
       s.basic_salary, s.hra, s.allowances,
       p.working_days, p.paid_days, p.unpaid_days,
       p.gross_earned, p.pf_deduction, p.tax_deduction, p.net_pay
  FROM payroll p
  JOIN employee e    ON e.emp_id    = p.emp_id
  JOIN salary s      ON s.salary_id = p.salary_id
  JOIN db_user_map m ON m.emp_id    = p.emp_id
 WHERE m.db_user = SUBSTRING_INDEX(USER(), '@', 1);

-- ---------------------------------------------------------------------
-- 2. privileges
-- ---------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON payroll_db.* TO 'role_hr_admin';

GRANT SELECT ON payroll_db.v_my_profile    TO 'role_employee';
GRANT SELECT ON payroll_db.v_my_attendance TO 'role_employee';
GRANT SELECT ON payroll_db.v_my_leaves     TO 'role_employee';
GRANT SELECT ON payroll_db.v_my_payroll    TO 'role_employee';

-- ---------------------------------------------------------------------
-- 3. login provisioning procedure (SQL SECURITY DEFINER = runs with root's
--    privileges so HR can onboard an employee without owning CREATE USER)
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_provision_login;
DELIMITER $$
CREATE PROCEDURE sp_provision_login(IN p_emp INT UNSIGNED, IN p_password VARCHAR(64))
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user VARCHAR(32);

    IF NOT EXISTS (SELECT 1 FROM employee WHERE emp_id = p_emp) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Provisioning rejected: employee not found';
    END IF;
    IF p_password IS NULL OR CHAR_LENGTH(p_password) < 8 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Provisioning rejected: password must be at least 8 characters';
    END IF;

    SET v_user = CONCAT('emp', p_emp);          -- name is built from the numeric id only

    SET @prov_sql = CONCAT('CREATE USER IF NOT EXISTS ', QUOTE(v_user), '@', QUOTE('localhost'),
                           ' IDENTIFIED BY ', QUOTE(p_password));
    PREPARE st FROM @prov_sql;  EXECUTE st;  DEALLOCATE PREPARE st;

    SET @prov_sql = CONCAT('GRANT ''role_employee'' TO ', QUOTE(v_user), '@', QUOTE('localhost'));
    PREPARE st FROM @prov_sql;  EXECUTE st;  DEALLOCATE PREPARE st;

    INSERT INTO db_user_map (emp_id, db_user) VALUES (p_emp, v_user)
    ON DUPLICATE KEY UPDATE db_user = VALUES(db_user);
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- 4. accounts  (DEMO passwords - change them for any real deployment)
-- ---------------------------------------------------------------------
CREATE USER IF NOT EXISTS 'hr_admin'@'localhost' IDENTIFIED BY 'HrAdmin@2026!';
GRANT 'role_hr_admin' TO 'hr_admin'@'localhost';
SET DEFAULT ROLE 'role_hr_admin' TO 'hr_admin'@'localhost';

-- one login per sample employee:  emp1 / Emp@1#2026 ,  emp2 / Emp@2#2026 ...
CALL sp_provision_login(1,  'Emp@1#2026');
CALL sp_provision_login(2,  'Emp@2#2026');
CALL sp_provision_login(3,  'Emp@3#2026');
CALL sp_provision_login(4,  'Emp@4#2026');
CALL sp_provision_login(5,  'Emp@5#2026');
CALL sp_provision_login(6,  'Emp@6#2026');
CALL sp_provision_login(7,  'Emp@7#2026');
CALL sp_provision_login(8,  'Emp@8#2026');
CALL sp_provision_login(9,  'Emp@9#2026');
CALL sp_provision_login(10, 'Emp@10#2026');
CALL sp_provision_login(11, 'Emp@11#2026');
CALL sp_provision_login(12, 'Emp@12#2026');

-- ---------------------------------------------------------------------
-- 5. evidence
-- ---------------------------------------------------------------------
SHOW GRANTS FOR 'role_hr_admin';
SHOW GRANTS FOR 'role_employee';
SELECT emp_id, db_user FROM db_user_map ORDER BY emp_id;
