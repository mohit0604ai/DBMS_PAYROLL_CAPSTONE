-- =====================================================================
-- PHASE 4 : Transaction safety (COMMIT / ROLLBACK)
-- Requires : 01-06 executed
--
-- Every procedure below follows the same pattern:
--     DECLARE EXIT HANDLER FOR SQLEXCEPTION  ->  ROLLBACK + RESIGNAL
--     START TRANSACTION ... validations ... writes ... COMMIT
-- so a failure at ANY step leaves the database exactly as it was.
-- (sp_run_monthly_payroll in 02_routines_triggers.sql uses the same pattern.)
-- =====================================================================
USE payroll_db;

DROP PROCEDURE IF EXISTS sp_update_salary;
DROP PROCEDURE IF EXISTS sp_decide_leave;
DROP PROCEDURE IF EXISTS sp_add_employee;

DELIMITER $$

-- ---------------------------------------------------------------------
-- sp_update_salary : give an employee a new salary structure.
--   closes the current structure (effective_to = day before) and inserts the
--   new one - both or neither.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_update_salary(IN p_emp INT UNSIGNED,
                                  IN p_basic DECIMAL(10,2), IN p_hra DECIMAL(10,2),
                                  IN p_allow DECIMAL(10,2), IN p_effective DATE)
BEGIN
    DECLARE v_cur_id   INT UNSIGNED DEFAULT NULL;
    DECLARE v_cur_from DATE         DEFAULT NULL;
    DECLARE v_exists   INT          DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT COUNT(*) INTO v_exists FROM employee WHERE emp_id = p_emp AND status = 'ACTIVE';
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salary update rejected: active employee not found';
    END IF;
    IF p_basic IS NULL OR p_basic <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salary update rejected: basic salary must be positive';
    END IF;
    IF p_hra < 0 OR p_allow < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Salary update rejected: HRA and allowances cannot be negative';
    END IF;

    -- lock the current structure row while we replace it
    SELECT salary_id, effective_from INTO v_cur_id, v_cur_from
      FROM salary
     WHERE emp_id = p_emp AND effective_to IS NULL
       FOR UPDATE;

    IF v_cur_id IS NOT NULL THEN
        IF p_effective <= v_cur_from THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Salary update rejected: effective date must be after the start of the current structure';
        END IF;
        UPDATE salary
           SET effective_to = DATE_SUB(p_effective, INTERVAL 1 DAY)
         WHERE salary_id = v_cur_id;
    END IF;

    INSERT INTO salary (emp_id, basic_salary, hra, allowances, effective_from, effective_to)
    VALUES (p_emp, p_basic, p_hra, p_allow, p_effective, NULL);

    COMMIT;
    SELECT 'Salary structure updated' AS result, p_emp AS emp_id, p_basic AS new_basic, p_effective AS effective_from;
END$$

-- ---------------------------------------------------------------------
-- sp_decide_leave : approve / reject a PENDING leave request
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_decide_leave(IN p_leave INT UNSIGNED, IN p_approver INT UNSIGNED,
                                 IN p_decision VARCHAR(10))
BEGIN
    DECLARE v_status VARCHAR(10) DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    IF p_decision NOT IN ('APPROVED', 'REJECTED') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision rejected: decision must be APPROVED or REJECTED';
    END IF;

    SELECT status INTO v_status FROM leave_request WHERE leave_id = p_leave FOR UPDATE;
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision rejected: leave request not found';
    END IF;
    IF v_status <> 'PENDING' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision rejected: leave request is not PENDING';
    END IF;

    -- the leave triggers re-validate overlap / self-approval / attendance clashes
    UPDATE leave_request
       SET status = p_decision, approved_by = p_approver
     WHERE leave_id = p_leave;

    COMMIT;
    SELECT 'Leave decision saved' AS result, p_leave AS leave_id, p_decision AS decision;
END$$

-- ---------------------------------------------------------------------
-- sp_add_employee : employee row + first salary structure, atomically
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_add_employee(IN p_code VARCHAR(12), IN p_name VARCHAR(100), IN p_email VARCHAR(120),
                                 IN p_phone VARCHAR(15), IN p_dept VARCHAR(60), IN p_designation VARCHAR(60),
                                 IN p_join DATE, IN p_basic DECIMAL(10,2), IN p_hra DECIMAL(10,2),
                                 IN p_allow DECIMAL(10,2), OUT p_emp_id INT UNSIGNED)
BEGIN
    DECLARE v_dept INT UNSIGNED DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT dept_id INTO v_dept FROM department WHERE dept_name = p_dept;
    IF v_dept IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Employee rejected: unknown department';
    END IF;

    INSERT INTO employee (emp_code, full_name, email, phone, dept_id, designation, join_date)
    VALUES (p_code, p_name, p_email, p_phone, v_dept, p_designation, p_join);
    SET p_emp_id = LAST_INSERT_ID();

    INSERT INTO salary (emp_id, basic_salary, hra, allowances, effective_from, effective_to)
    VALUES (p_emp_id, p_basic, p_hra, p_allow, p_join, NULL);

    COMMIT;
END$$

DELIMITER ;

-- =====================================================================
-- Demonstration of explicit COMMIT / ROLLBACK
-- =====================================================================
SELECT '=== 1. ROLLBACK : a salary change is made, inspected, then undone ===' AS step;
SELECT emp_id, basic_salary FROM salary WHERE emp_id = 2 AND effective_to IS NULL;
START TRANSACTION;
    UPDATE salary SET basic_salary = basic_salary + 5000 WHERE emp_id = 2 AND effective_to IS NULL;
    SELECT 'inside the transaction (changed, not yet permanent)' AS state, emp_id, basic_salary
      FROM salary WHERE emp_id = 2 AND effective_to IS NULL;
ROLLBACK;
SELECT 'after ROLLBACK (back to the original value)' AS state, emp_id, basic_salary
  FROM salary WHERE emp_id = 2 AND effective_to IS NULL;

SELECT '=== 2. failed procedure call leaves no trace (negative salary) ===' AS step;
SELECT COUNT(*) AS salary_rows_before FROM salary WHERE emp_id = 2;
-- the next CALL is EXPECTED to fail with ERROR 1644 (45000); mysql continues (--force)
CALL sp_update_salary(2, -100.00, 0, 0, '2026-12-01');
SELECT COUNT(*) AS salary_rows_after FROM salary WHERE emp_id = 2;

SELECT '=== 3. COMMIT : valid raise for EMP002 effective 2026-12-01 ===' AS step;
CALL sp_update_salary(2, 42000.00, 16800.00, 4500.00, '2026-12-01');
SELECT salary_id, emp_id, basic_salary, effective_from, effective_to
  FROM salary WHERE emp_id = 2 ORDER BY effective_from;
SELECT * FROM audit_log ORDER BY log_id DESC LIMIT 3;
