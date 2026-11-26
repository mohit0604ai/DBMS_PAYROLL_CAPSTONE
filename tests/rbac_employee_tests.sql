-- =====================================================================
-- PHASE 4 : RBAC tests, run as an ordinary EMPLOYEE login (emp3 = Ananya Iyer)
--   mysql --force --table -v -u emp3 -p'Emp@3#2026' payroll_db < tests/rbac_employee_tests.sql
-- "--force" keeps going after an error, because most statements below are
-- EXPECTED to be rejected.  The expected outcome is written above each one.
-- =====================================================================
SET ROLE ALL;
SELECT CURRENT_USER() AS logged_in_as, CURRENT_ROLE() AS active_role;

-- ---- allowed: only her own data -------------------------------------
-- EXPECTED: exactly 1 row (EMP003)
SELECT * FROM v_my_profile;
-- EXPECTED: 65 rows (every weekday 3 Aug - 30 Oct), all with emp_code EMP003
SELECT COUNT(*) AS my_attendance_rows, MIN(emp_code) AS only_code, MAX(emp_code) AS also_only_code FROM v_my_attendance;
-- EXPECTED: her own approved leave (12-13 Aug)
SELECT * FROM v_my_leaves;
-- EXPECTED: her own payslips only (Aug, Sep, Oct)
SELECT emp_code, pay_period, gross_earned, tax_deduction, net_pay FROM v_my_payroll ORDER BY pay_period;

-- ---- unauthorised: another employee's records -----------------------
-- EXPECTED: empty set (0 rows) - the view only ever returns her own rows
SELECT * FROM v_my_payroll WHERE emp_code = 'EMP008';
SELECT * FROM v_my_profile WHERE emp_code <> 'EMP003';

-- ---- unauthorised: base tables --------------------------------------
-- EXPECTED for each: ERROR 1142 (42000): SELECT command denied
SELECT * FROM employee;
SELECT * FROM salary;
SELECT * FROM payroll;
SELECT * FROM attendance;
SELECT * FROM db_user_map;
SELECT * FROM audit_log;

-- ---- unauthorised: any write ----------------------------------------
-- EXPECTED for each: ERROR 1142 (42000): INSERT/UPDATE/DELETE command denied
INSERT INTO attendance (emp_id, att_date, check_in, check_out, status) VALUES (3, '2026-11-02', '09:00:00', '18:00:00', 'PRESENT');
UPDATE salary SET basic_salary = 999999 WHERE emp_id = 3;
DELETE FROM payroll;
-- EXPECTED: ERROR 1142 (the view only grants SELECT)
UPDATE v_my_payroll SET net_pay = 999999;

-- ---- unauthorised: business procedures ------------------------------
-- EXPECTED for each: ERROR 1370 (42000): execute command denied
CALL sp_update_salary(3, 999999.00, 0, 0, '2026-12-01');
CALL sp_run_monthly_payroll(2026, 11);
CALL sp_decide_leave(9, 3, 'APPROVED');
CALL sp_provision_login(3, 'Hacked@12345');
CALL sp_rpt_salary_slip(NULL, 2026, 8);

-- ---- unauthorised: schema / account management ----------------------
-- EXPECTED: ERROR 1142 (DROP denied) and ERROR 1227 (CREATE USER needs privilege)
DROP TABLE payroll;
CREATE USER 'intruder'@'localhost' IDENTIFIED BY 'Passw0rd!2026';
GRANT ALL PRIVILEGES ON payroll_db.* TO CURRENT_USER();
