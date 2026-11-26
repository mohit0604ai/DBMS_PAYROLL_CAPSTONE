-- =====================================================================
-- PHASE 4 : Test suite (valid, invalid and boundary cases)
-- Requires : 01-07 executed on a FRESH database (data as generated).
-- Run as   : root.   Re-run 01..08 from scratch to repeat the tests.
--
-- Harness
--   sp_run_test(id, category, description, sql, expected_error_substring)
--        executes sql; PASS when it fails with a message containing the
--        expected text, or (expected = NULL) when it succeeds.
--   sp_assert(id, category, description, 'SELECT <expr> INTO @t_actual ...', expected)
--        PASS when the value equals the expected text.
--        (decimal values are wrapped in CAST(... AS CHAR) inside the test so MySQL keeps the decimals)
-- Every result is stored in test_log and listed at the end.
--
-- NOTE: A01..A13 use dates in November 2026 (before the real "today") and
--       A06 uses CURDATE()+1, so the suite stays valid whenever it is run
--       after 2026-11-03.
-- =====================================================================
USE payroll_db;

DROP TABLE IF EXISTS test_log;
CREATE TABLE test_log (
    seq          INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    test_id      VARCHAR(8)   NOT NULL,
    category     VARCHAR(20)  NOT NULL,
    description  VARCHAR(200) NOT NULL,
    expected     VARCHAR(200) NOT NULL,
    actual       VARCHAR(500) NOT NULL,
    result       VARCHAR(4)   NOT NULL,
    run_at       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

DROP PROCEDURE IF EXISTS sp_run_test;
DROP PROCEDURE IF EXISTS sp_assert;

DELIMITER $$

CREATE PROCEDURE sp_run_test(IN p_id VARCHAR(8), IN p_cat VARCHAR(20), IN p_desc VARCHAR(200),
                             IN p_sql TEXT, IN p_expect_err VARCHAR(200))
BEGIN
    DECLARE v_msg    TEXT DEFAULT NULL;
    DECLARE v_errno  INT  DEFAULT NULL;
    DECLARE v_actual VARCHAR(500);
    DECLARE v_pass   VARCHAR(4);

    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT, v_errno = MYSQL_ERRNO;
    END;

    SET @t_sql = p_sql;
    PREPARE st FROM @t_sql;
    EXECUTE st;
    DEALLOCATE PREPARE st;

    IF v_msg IS NULL THEN
        SET v_actual = 'OK (statement succeeded)';
        SET v_pass   = IF(p_expect_err IS NULL, 'PASS', 'FAIL');
    ELSE
        SET v_actual = CONCAT('ERROR ', v_errno, ': ', LEFT(v_msg, 300));
        SET v_pass   = IF(p_expect_err IS NOT NULL AND LOCATE(p_expect_err, v_msg) > 0, 'PASS', 'FAIL');
    END IF;

    INSERT INTO test_log (test_id, category, description, expected, actual, result)
    VALUES (p_id, p_cat, p_desc,
            IF(p_expect_err IS NULL, 'success', CONCAT('error containing: ', p_expect_err)),
            v_actual, v_pass);
END$$

CREATE PROCEDURE sp_assert(IN p_id VARCHAR(8), IN p_cat VARCHAR(20), IN p_desc VARCHAR(200),
                           IN p_select TEXT, IN p_expected VARCHAR(200))
BEGIN
    DECLARE v_msg    TEXT DEFAULT NULL;
    DECLARE v_actual VARCHAR(500) DEFAULT NULL;

    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    END;

    SET @t_actual = NULL;
    SET @t_sql = p_select;
    PREPARE st FROM @t_sql;
    EXECUTE st;
    DEALLOCATE PREPARE st;

    SET v_actual = IF(v_msg IS NULL, CAST(@t_actual AS CHAR), CONCAT('ERROR: ', LEFT(v_msg, 300)));

    INSERT INTO test_log (test_id, category, description, expected, actual, result)
    VALUES (p_id, p_cat, p_desc, p_expected, COALESCE(v_actual, 'NULL'),
            IF(v_msg IS NULL AND v_actual = p_expected, 'PASS', 'FAIL'));
END$$

DELIMITER ;

-- =====================================================================
-- F : stored functions (valid + boundary + invalid)
-- =====================================================================
CALL sp_assert('F01','function','Working days Aug-2026 (31 days, starts Saturday)',
    "SELECT fn_working_days(2026,8) INTO @t_actual", '21');
CALL sp_assert('F02','function','Working days Feb-2026 (boundary: 28-day month = exactly 4 weeks)',
    "SELECT fn_working_days(2026,2) INTO @t_actual", '20');
CALL sp_assert('F03','function','Working days Sep-2026',
    "SELECT fn_working_days(2026,9) INTO @t_actual", '22');
CALL sp_assert('F04','function','Tax at exactly the 3,00,000 annual limit (boundary) = 0',
    "SELECT CAST(fn_monthly_tax(25000) AS CHAR) INTO @t_actual", '0.00');
CALL sp_assert('F05','function','Tax, annual 6,00,000 (one slab): 5% of 3,00,000 / 12',
    "SELECT CAST(fn_monthly_tax(50000) AS CHAR) INTO @t_actual", '1250.00');
CALL sp_assert('F06','function','Tax, annual 12,00,000 (three slabs) = 80,000 / 12',
    "SELECT CAST(fn_monthly_tax(100000) AS CHAR) INTO @t_actual", '6666.67');
CALL sp_run_test('F07','function','Tax on a negative gross is rejected',
    "SELECT fn_monthly_tax(-1)", 'cannot be negative');
CALL sp_assert('F08','function','Salary structure changes on the revision date (emp 4: 30-Sep vs 01-Oct)',
    "SELECT (fn_salary_on(4,'2026-10-01') <> fn_salary_on(4,'2026-09-30')) INTO @t_actual", '1');

-- =====================================================================
-- A : attendance triggers
-- =====================================================================
CALL sp_run_test('A01','attendance','Valid attendance entry (weekday, check-out after check-in)',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (3,'2026-11-02','09:00:00','18:00:00','PRESENT')", NULL);
CALL sp_run_test('A02','attendance','Duplicate attendance entry (same employee + date)',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (3,'2026-11-02','09:10:00','18:00:00','PRESENT')", 'Duplicate entry');
CALL sp_run_test('A03','attendance','Boundary: check-in exactly 09:30:00 is accepted',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (4,'2026-11-02','09:30:00','18:00:00','PRESENT')", NULL);
CALL sp_assert('A03b','attendance','... and is NOT a late mark (status stays PRESENT)',
    "SELECT status INTO @t_actual FROM attendance WHERE emp_id=4 AND att_date='2026-11-02'", 'PRESENT');
CALL sp_run_test('A04','attendance','Boundary: check-in 09:30:01 is accepted',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (5,'2026-11-02','09:30:01','18:00:00','PRESENT')", NULL);
CALL sp_assert('A04b','attendance','... and is automatically converted to LATE',
    "SELECT status INTO @t_actual FROM attendance WHERE emp_id=5 AND att_date='2026-11-02'", 'LATE');
CALL sp_run_test('A05','attendance','Attendance on a Saturday is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (3,'2026-11-07','09:00:00','18:00:00','PRESENT')", 'weekend');
CALL sp_run_test('A06','attendance','Attendance dated tomorrow (future) is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (3,DATE_ADD(CURDATE(),INTERVAL 1 DAY),'09:00:00','18:00:00','PRESENT')", 'future date');
CALL sp_run_test('A07','attendance','Check-out earlier than check-in is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (6,'2026-11-02','10:00:00','09:00:00','PRESENT')", 'check_out must be later');
CALL sp_run_test('A08','attendance','Attendance before the employee joined is rejected (emp 9 joined 2024-01-08)',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (9,'2023-12-04','09:00:00','18:00:00','PRESENT')", 'before the employee join date');
CALL sp_run_test('A09','attendance','PRESENT on a day covered by an approved leave is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (3,'2026-08-12','09:00:00','18:00:00','PRESENT')", 'conflicts with an approved leave');
CALL sp_run_test('A10','attendance','ON_LEAVE without any approved leave is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (6,'2026-11-03',NULL,NULL,'ON_LEAVE')", 'no approved leave found');
CALL sp_run_test('A11','attendance','Attendance for an unknown employee id is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (9999,'2026-11-02','09:00:00','18:00:00','PRESENT')", 'Unknown employee');
CALL sp_run_test('A12','attendance','PRESENT without a check-in time is rejected',
    "INSERT INTO attendance (emp_id,att_date,check_in,check_out,status) VALUES (7,'2026-11-02',NULL,NULL,'PRESENT')", 'check_in is required');
CALL sp_run_test('A13','attendance','Clean-up of the November test rows',
    "DELETE FROM attendance WHERE att_date = '2026-11-02'", NULL);
CALL sp_assert('A13b','attendance','... no November rows remain',
    "SELECT COUNT(*) INTO @t_actual FROM attendance WHERE att_date >= '2026-11-01'", '0');

-- =====================================================================
-- L : leave triggers / procedure
-- =====================================================================
CALL sp_run_test('L01','leave','Request overlapping an approved leave is rejected (emp 3, 13-14 Aug vs 12-13 Aug)',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason) VALUES (3,'CASUAL','2026-08-13','2026-08-14','PENDING','TEST')", 'overlap');
CALL sp_run_test('L02','leave','end_date before start_date is rejected',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason) VALUES (8,'CASUAL','2026-11-10','2026-11-09','PENDING','TEST')", 'earlier than start_date');
CALL sp_run_test('L03','leave','Boundary: one-day leave (start = end) is accepted',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason) VALUES (8,'CASUAL','2026-11-16','2026-11-16','PENDING','TEST')", NULL);
CALL sp_run_test('L04','leave','Boundary: leave starting the day after an approved leave is NOT an overlap',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason) VALUES (3,'CASUAL','2026-08-14','2026-08-14','PENDING','TEST')", NULL);
CALL sp_run_test('L05','leave','Self-approval is rejected',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason,approved_by) VALUES (9,'CASUAL','2026-11-23','2026-11-23','APPROVED','TEST',9)", 'cannot approve their own');
CALL sp_run_test('L06','leave','Deciding an already-approved request (id 1) is rejected',
    "CALL sp_decide_leave(1,1,'APPROVED')", 'not PENDING');
CALL sp_run_test('L07','leave','Approving leave (id 7) on a day the employee was present is rejected',
    "CALL sp_decide_leave(7,1,'APPROVED')", 'attendance already recorded');
CALL sp_assert('L07b','leave','... and the failed approval was rolled back (still PENDING)',
    "SELECT status INTO @t_actual FROM leave_request WHERE leave_id = 7", 'PENDING');
CALL sp_run_test('L08','leave','Valid approval of pending request id 9 (emp 12, 2-3 Nov) by HR manager',
    "CALL sp_decide_leave(9,1,'APPROVED')", NULL);
CALL sp_assert('L08b','leave','... status is now APPROVED',
    "SELECT status INTO @t_actual FROM leave_request WHERE leave_id = 9", 'APPROVED');
CALL sp_run_test('L09','leave','A new request overlapping the just-approved leave is rejected',
    "INSERT INTO leave_request (emp_id,leave_type,start_date,end_date,status,reason) VALUES (12,'SICK','2026-11-03','2026-11-04','PENDING','TEST')", 'overlap');
CALL sp_run_test('L10','leave','Clean-up of the TEST leave rows',
    "DELETE FROM leave_request WHERE reason = 'TEST'", NULL);

-- =====================================================================
-- S : salary (negative values, invalid dates, constraints, rollback)
-- =====================================================================
CALL sp_run_test('S01','salary','NEGATIVE salary via sp_update_salary is rejected',
    "CALL sp_update_salary(4,-5000.00,0,0,'2026-12-01')", 'must be positive');
CALL sp_assert('S01b','salary','... transaction rolled back: emp 4 still has 2 salary rows',
    "SELECT COUNT(*) INTO @t_actual FROM salary WHERE emp_id = 4", '2');
CALL sp_run_test('S02','salary','Boundary: new structure effective ON the current start date is rejected',
    "CALL sp_update_salary(4,70000.00,28000.00,9000.00,'2026-10-01')", 'effective date must be after');
CALL sp_assert('S02b','salary','... still 2 rows and the current structure is still open-ended',
    "SELECT COUNT(*) INTO @t_actual FROM salary WHERE emp_id = 4 AND effective_to IS NULL", '1');
CALL sp_run_test('S03','salary','Salary update for a non-existent employee is rejected',
    "CALL sp_update_salary(99999,50000.00,0,0,'2026-12-01')", 'active employee not found');
CALL sp_run_test('S04','salary','Valid salary revision (emp 7, effective 2026-11-01) is committed',
    "CALL sp_update_salary(7,55000.00,22000.00,5000.00,'2026-11-01')", NULL);
CALL sp_assert('S04b','salary','... old structure was closed the day before (2026-10-31)',
    "SELECT effective_to INTO @t_actual FROM salary WHERE emp_id = 7 AND effective_from < '2026-11-01'", '2026-10-31');
CALL sp_run_test('S05','salary','Direct INSERT of a negative basic salary violates the CHECK constraint',
    "INSERT INTO salary (emp_id,basic_salary,hra,allowances,effective_from) VALUES (5,-100.00,0,0,'2027-01-01')", 'chk_salary_basic');
CALL sp_run_test('S06','salary','Boundary: basic salary = 0 violates the CHECK constraint',
    "INSERT INTO salary (emp_id,basic_salary,hra,allowances,effective_from) VALUES (5,0.00,0,0,'2027-01-01')", 'chk_salary_basic');

-- =====================================================================
-- P : payroll (duplicates, integrity, atomic batch rollback)
-- =====================================================================
CALL sp_run_test('P01','payroll','Generating a payslip twice for the same month is rejected',
    "CALL sp_generate_payroll(3,2026,8)", 'already generated');
CALL sp_run_test('P02','payroll','Invalid month (13) is rejected',
    "CALL sp_run_monthly_payroll(2026,13)", 'invalid year or month');
CALL sp_run_test('P03','payroll','Payslip pointing at ANOTHER employee''s salary row violates the composite FK',
    "INSERT INTO payroll (emp_id,salary_id,pay_year,pay_month,working_days,paid_days,unpaid_days,gross_earned,pf_deduction,tax_deduction,net_pay) VALUES (3,(SELECT salary_id FROM salary WHERE emp_id=4 LIMIT 1),2027,1,20,20,0,1,0,0,1)", 'foreign key constraint fails');
CALL sp_run_test('P04','payroll','Negative net pay violates the CHECK constraint',
    "INSERT INTO payroll (emp_id,salary_id,pay_year,pay_month,working_days,paid_days,unpaid_days,gross_earned,pf_deduction,tax_deduction,net_pay) VALUES (3,(SELECT salary_id FROM salary WHERE emp_id=3 LIMIT 1),2027,1,20,20,0,1,0,0,-5)", 'chk_payroll_money');

-- atomic batch: employee 13 has NO salary structure => whole October run must roll back
CALL sp_run_test('P05','payroll','Setup: add employee EMP999 WITHOUT a salary structure',
    "INSERT INTO employee (emp_code,full_name,email,dept_id,designation,join_date) VALUES ('EMP999','Temp Intern','temp.intern@technova.example',(SELECT dept_id FROM department WHERE dept_name='Sales'),'Intern','2026-01-01')", NULL);
CALL sp_run_test('P06','payroll','Monthly payroll batch fails on the employee without salary',
    "CALL sp_run_monthly_payroll(2026,10)", 'No salary structure');
CALL sp_assert('P06b','payroll','... ROLLBACK: the 12 payslips generated before the failure were undone',
    "SELECT COUNT(*) INTO @t_actual FROM payroll WHERE pay_year=2026 AND pay_month=10", '0');
CALL sp_run_test('P07','payroll','Setup undone: delete EMP999',
    "DELETE FROM employee WHERE emp_code = 'EMP999'", NULL);
CALL sp_run_test('P08','payroll','October payroll batch now succeeds',
    "CALL sp_run_monthly_payroll(2026,10)", NULL);
CALL sp_assert('P08b','payroll','... COMMIT: 12 payslips exist for October',
    "SELECT COUNT(*) INTO @t_actual FROM payroll WHERE pay_year=2026 AND pay_month=10", '12');
CALL sp_assert('P08c','payroll','... emp 4 October payslip used the REVISED salary (basic 66000)',
    "SELECT CAST(s.basic_salary AS CHAR) INTO @t_actual FROM payroll p JOIN salary s ON s.salary_id=p.salary_id WHERE p.emp_id=4 AND p.pay_year=2026 AND p.pay_month=10", '66000.00');
CALL sp_assert('P08d','payroll','... emp 4 September payslip used the OLD salary (basic 60000)',
    "SELECT CAST(s.basic_salary AS CHAR) INTO @t_actual FROM payroll p JOIN salary s ON s.salary_id=p.salary_id WHERE p.emp_id=4 AND p.pay_year=2026 AND p.pay_month=9", '60000.00');

-- =====================================================================
-- RESULTS
-- =====================================================================
SELECT '=================== TEST RESULTS ===================' AS summary;
SELECT test_id, category, result, description FROM test_log ORDER BY seq;
SELECT '--- details of every test that did not pass (empty = all passed) ---' AS summary;
SELECT test_id, description, expected, actual FROM test_log WHERE result <> 'PASS' ORDER BY seq;
SELECT result, COUNT(*) AS number_of_tests FROM test_log GROUP BY result;
