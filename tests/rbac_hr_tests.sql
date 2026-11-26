-- =====================================================================
-- PHASE 4 : RBAC tests, run as the HR / ADMIN login (hr_admin)
--   mysql --force --table -v -u hr_admin -p'HrAdmin@2026!' payroll_db < tests/rbac_hr_tests.sql
-- =====================================================================
SELECT CURRENT_USER() AS logged_in_as, CURRENT_ROLE() AS active_role;

-- ---- allowed: full data access --------------------------------------
-- EXPECTED: 12 employees
SELECT COUNT(*) AS employees_visible FROM employee;
-- EXPECTED: every employee's salary
SELECT e.emp_code, e.full_name, s.basic_salary FROM salary s JOIN employee e ON e.emp_id = s.emp_id WHERE s.effective_to IS NULL ORDER BY e.emp_code;
-- EXPECTED: report procedures work
CALL sp_rpt_monthly_attendance(2026, 10);
-- EXPECTED: transactional write works (then is visible)
CALL sp_update_salary(9, 38000.00, 15200.00, 5000.00, '2026-12-01');
SELECT * FROM audit_log ORDER BY log_id DESC LIMIT 3;

-- ---- NOT allowed even for HR (least privilege) ----------------------
-- EXPECTED: ERROR 1142 (DROP / CREATE / ALTER denied)
DROP TABLE payroll;
ALTER TABLE employee ADD COLUMN hacked INT;
-- EXPECTED: ERROR 1227 (needs CREATE USER privilege)
CREATE USER 'someone'@'localhost' IDENTIFIED BY 'Passw0rd!2026';
-- EXPECTED: ERROR 1044/1142 (cannot touch the mysql system schema)
SELECT user, host FROM mysql.user;
