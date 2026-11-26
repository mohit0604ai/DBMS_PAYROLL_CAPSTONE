-- =====================================================================
-- PHASE 2 : Stored functions, procedures and triggers
-- Requires : 01_schema.sql already executed
-- Business rules implemented here
--   * Working days  = Monday-Friday of the month (no holiday calendar)
--   * Paid days     = PRESENT + LATE + 0.5*HALF_DAY + ON_LEAVE (paid leave types)
--                     (ABSENT, unpaid leave and missing attendance rows are unpaid)
--   * Earned gross  = (basic+hra+allowances) * paid_days / working_days
--   * PF            = 12% of basic, pro-rated by paid_days / working_days
--   * Income tax    = monthly TDS from annualised earned gross using slabs:
--        up to 3,00,000 : 0%      3,00,001-7,00,000  : 5%
--        7,00,001-10,00,000 : 10% 10,00,001-12,00,000: 15%
--        12,00,001-15,00,000: 20% above 15,00,000    : 30%
--   * Net pay       = earned gross - PF - tax
-- =====================================================================
USE payroll_db;

DROP FUNCTION  IF EXISTS fn_working_days;
DROP FUNCTION  IF EXISTS fn_monthly_tax;
DROP FUNCTION  IF EXISTS fn_salary_on;
DROP FUNCTION  IF EXISTS fn_paid_days;
DROP PROCEDURE IF EXISTS sp_generate_payroll;
DROP PROCEDURE IF EXISTS sp_run_monthly_payroll;
DROP PROCEDURE IF EXISTS sp_validate_attendance;
DROP PROCEDURE IF EXISTS sp_validate_leave;
DROP TRIGGER   IF EXISTS trg_attendance_bi;
DROP TRIGGER   IF EXISTS trg_attendance_bu;
DROP TRIGGER   IF EXISTS trg_leave_bi;
DROP TRIGGER   IF EXISTS trg_leave_bu;
DROP TRIGGER   IF EXISTS trg_salary_ai;
DROP TRIGGER   IF EXISTS trg_payroll_au;
DROP TRIGGER   IF EXISTS trg_payroll_ad;

DELIMITER $$

-- ---------------------------------------------------------------------
-- fn_working_days(year, month) -> number of Mon-Fri days in the month
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_working_days(p_year SMALLINT, p_month TINYINT)
RETURNS TINYINT UNSIGNED
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_day  DATE;
    DECLARE v_last DATE;
    DECLARE v_n    INT DEFAULT 0;

    SET v_day  = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_last = LAST_DAY(v_day);
    WHILE v_day <= v_last DO
        IF WEEKDAY(v_day) < 5 THEN          -- 0=Mon ... 4=Fri
            SET v_n = v_n + 1;
        END IF;
        SET v_day = DATE_ADD(v_day, INTERVAL 1 DAY);
    END WHILE;
    RETURN v_n;
END$$

-- ---------------------------------------------------------------------
-- fn_monthly_tax(monthly_gross) -> monthly income-tax deduction
--   progressive slabs applied to (gross * 12), result divided by 12
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_monthly_tax(p_monthly_gross DECIMAL(12,2))
RETURNS DECIMAL(12,2)
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_annual DECIMAL(14,2);
    DECLARE v_tax    DECIMAL(16,4);

    IF p_monthly_gross IS NULL OR p_monthly_gross < 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Tax calculation rejected: gross pay cannot be negative';
    END IF;

    SET v_annual = p_monthly_gross * 12;
    SET v_tax =   0.05 * GREATEST(0, LEAST(v_annual,  700000) -  300000)
                + 0.10 * GREATEST(0, LEAST(v_annual, 1000000) -  700000)
                + 0.15 * GREATEST(0, LEAST(v_annual, 1200000) - 1000000)
                + 0.20 * GREATEST(0, LEAST(v_annual, 1500000) - 1200000)
                + 0.30 * GREATEST(0, v_annual - 1500000);
    RETURN ROUND(v_tax / 12, 2);
END$$

-- ---------------------------------------------------------------------
-- fn_salary_on(emp, date) -> salary_id of the structure effective on date
--                           (NULL when none)
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_salary_on(p_emp INT UNSIGNED, p_date DATE)
RETURNS INT UNSIGNED
READS SQL DATA
BEGIN
    DECLARE v_id INT UNSIGNED DEFAULT NULL;
    SELECT s.salary_id INTO v_id
      FROM salary s
     WHERE s.emp_id = p_emp
       AND s.effective_from <= p_date
       AND (s.effective_to IS NULL OR s.effective_to >= p_date)
     ORDER BY s.effective_from DESC
     LIMIT 1;
    RETURN v_id;
END$$

-- ---------------------------------------------------------------------
-- fn_paid_days(emp, year, month) -> paid days (halves possible)
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_paid_days(p_emp INT UNSIGNED, p_year SMALLINT, p_month TINYINT)
RETURNS DECIMAL(4,1)
READS SQL DATA
BEGIN
    DECLARE v_first DATE;
    DECLARE v_last  DATE;
    DECLARE v_paid  DECIMAL(4,1);

    SET v_first = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_last  = LAST_DAY(v_first);

    SELECT COALESCE(SUM(
             CASE a.status
               WHEN 'PRESENT'  THEN 1
               WHEN 'LATE'     THEN 1
               WHEN 'HALF_DAY' THEN 0.5
               WHEN 'ON_LEAVE' THEN
                    CASE WHEN EXISTS (SELECT 1
                                        FROM leave_request l
                                       WHERE l.emp_id = a.emp_id
                                         AND l.status = 'APPROVED'
                                         AND l.leave_type <> 'UNPAID'
                                         AND a.att_date BETWEEN l.start_date AND l.end_date)
                         THEN 1 ELSE 0 END
               ELSE 0
             END), 0)
      INTO v_paid
      FROM attendance a
     WHERE a.emp_id = p_emp
       AND a.att_date BETWEEN v_first AND v_last;

    RETURN LEAST(v_paid, fn_working_days(p_year, p_month));
END$$

-- ---------------------------------------------------------------------
-- sp_generate_payroll(emp, year, month) : creates ONE payslip row.
--   (Transaction control is left to the caller; see sp_run_monthly_payroll)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_generate_payroll(IN p_emp INT UNSIGNED, IN p_year SMALLINT, IN p_month TINYINT)
BEGIN
    DECLARE v_first  DATE;
    DECLARE v_last   DATE;
    DECLARE v_join   DATE DEFAULT NULL;
    DECLARE v_sal    INT UNSIGNED;
    DECLARE v_basic  DECIMAL(10,2);
    DECLARE v_hra    DECIMAL(10,2);
    DECLARE v_allow  DECIMAL(10,2);
    DECLARE v_wd     TINYINT UNSIGNED;
    DECLARE v_paid   DECIMAL(4,1);
    DECLARE v_gross  DECIMAL(12,2);
    DECLARE v_earned DECIMAL(12,2);
    DECLARE v_pf     DECIMAL(12,2);
    DECLARE v_tax    DECIMAL(12,2);
    DECLARE v_net    DECIMAL(12,2);

    IF p_month NOT BETWEEN 1 AND 12 OR p_year NOT BETWEEN 2000 AND 2100 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: invalid year or month';
    END IF;

    SET v_first = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_last  = LAST_DAY(v_first);

    SELECT join_date INTO v_join FROM employee WHERE emp_id = p_emp;
    IF v_join IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: employee not found';
    END IF;
    IF v_join > v_last THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: employee joined after the pay period';
    END IF;

    IF EXISTS (SELECT 1 FROM payroll
                WHERE emp_id = p_emp AND pay_year = p_year AND pay_month = p_month) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: payroll already generated for this employee and month';
    END IF;

    SET v_sal = fn_salary_on(p_emp, v_last);
    IF v_sal IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: No salary structure effective for this employee in the pay period';
    END IF;

    SELECT basic_salary, hra, allowances INTO v_basic, v_hra, v_allow
      FROM salary WHERE salary_id = v_sal;

    SET v_wd     = fn_working_days(p_year, p_month);
    SET v_paid   = fn_paid_days(p_emp, p_year, p_month);
    SET v_gross  = v_basic + v_hra + v_allow;
    SET v_earned = ROUND(v_gross * v_paid / v_wd, 2);
    SET v_pf     = ROUND(0.12 * v_basic * v_paid / v_wd, 2);
    SET v_tax    = fn_monthly_tax(v_earned);
    SET v_net    = GREATEST(v_earned - v_pf - v_tax, 0);

    INSERT INTO payroll
        (emp_id, salary_id, pay_year, pay_month, working_days, paid_days, unpaid_days,
         gross_earned, pf_deduction, tax_deduction, net_pay)
    VALUES
        (p_emp, v_sal, p_year, p_month, v_wd, v_paid, v_wd - v_paid,
         v_earned, v_pf, v_tax, v_net);
END$$

-- ---------------------------------------------------------------------
-- sp_run_monthly_payroll(year, month) : ALL-OR-NOTHING batch.
--   Generates payroll for every ACTIVE employee who had joined by month end.
--   One failure => ROLLBACK of the whole batch (Phase 4 transaction safety).
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_run_monthly_payroll(IN p_year SMALLINT, IN p_month TINYINT)
BEGIN
    DECLARE v_done  INT DEFAULT 0;
    DECLARE v_emp   INT UNSIGNED;
    DECLARE v_count INT DEFAULT 0;
    DECLARE v_last  DATE;
    DECLARE cur_emp CURSOR FOR
        SELECT emp_id FROM employee
         WHERE status = 'ACTIVE' AND join_date <= v_last
         ORDER BY emp_id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_month NOT BETWEEN 1 AND 12 OR p_year NOT BETWEEN 2000 AND 2100 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payroll rejected: invalid year or month';
    END IF;
    SET v_last = LAST_DAY(STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d'));

    START TRANSACTION;
    OPEN cur_emp;
    emp_loop: LOOP
        FETCH cur_emp INTO v_emp;
        IF v_done = 1 THEN
            LEAVE emp_loop;
        END IF;
        CALL sp_generate_payroll(v_emp, p_year, p_month);
        SET v_count = v_count + 1;
    END LOOP;
    CLOSE cur_emp;
    COMMIT;

    SELECT v_count AS payslips_generated,
           p_year  AS pay_year,
           p_month AS pay_month,
           (SELECT SUM(net_pay) FROM payroll WHERE pay_year = p_year AND pay_month = p_month) AS total_net_pay;
END$$

-- ---------------------------------------------------------------------
-- sp_validate_attendance : shared validation used by both attendance triggers.
--   p_status is INOUT because a PRESENT check-in after 09:30:00 is
--   automatically recorded as LATE.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_validate_attendance(IN p_emp INT UNSIGNED, IN p_date DATE,
                                        IN p_in TIME, IN p_out TIME,
                                        INOUT p_status VARCHAR(10))
READS SQL DATA
BEGIN
    DECLARE v_join  DATE DEFAULT NULL;
    DECLARE v_state VARCHAR(10) DEFAULT NULL;
    DECLARE v_on_leave INT DEFAULT 0;

    SELECT join_date, status INTO v_join, v_state FROM employee WHERE emp_id = p_emp;
    IF v_join IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: Unknown employee';
    END IF;
    IF v_state <> 'ACTIVE' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: employee is not ACTIVE';
    END IF;
    IF p_date < v_join THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: date is before the employee join date';
    END IF;
    IF p_date > CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: future date not allowed';
    END IF;
    IF DAYOFWEEK(p_date) IN (1, 7) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: weekend is not a working day';
    END IF;

    SELECT COUNT(*) INTO v_on_leave
      FROM leave_request l
     WHERE l.emp_id = p_emp AND l.status = 'APPROVED'
       AND p_date BETWEEN l.start_date AND l.end_date;

    IF p_status = 'ON_LEAVE' THEN
        IF v_on_leave = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: ON_LEAVE requires an approved leave covering this date (no approved leave found)';
        END IF;
    ELSE
        IF v_on_leave > 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: conflicts with an approved leave on this date';
        END IF;
        IF p_status IN ('PRESENT', 'LATE', 'HALF_DAY') THEN
            IF p_in IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: check_in is required for this status';
            END IF;
            IF p_out IS NOT NULL AND p_out <= p_in THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Attendance rejected: check_out must be later than check_in';
            END IF;
            IF p_status = 'PRESENT' AND p_in > '09:30:00' THEN
                SET p_status = 'LATE';          -- late mark is automatic
            END IF;
        END IF;
    END IF;
END$$

-- ---------------------------------------------------------------------
-- sp_validate_leave : shared validation used by both leave triggers
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_validate_leave(IN p_id INT UNSIGNED, IN p_emp INT UNSIGNED,
                                   IN p_start DATE, IN p_end DATE,
                                   IN p_status VARCHAR(10), IN p_approver INT UNSIGNED)
READS SQL DATA
BEGIN
    DECLARE v_join  DATE DEFAULT NULL;
    DECLARE v_state VARCHAR(10) DEFAULT NULL;
    DECLARE v_appr  VARCHAR(10) DEFAULT NULL;

    SELECT join_date, status INTO v_join, v_state FROM employee WHERE emp_id = p_emp;
    IF v_join IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: Unknown employee';
    END IF;
    IF v_state <> 'ACTIVE' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: employee is not ACTIVE';
    END IF;
    IF p_end < p_start THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: end_date is earlier than start_date';
    END IF;
    IF p_start < v_join THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: leave starts before the employee join date';
    END IF;

    -- a request (not a rejected one) may never overlap an already APPROVED leave
    IF p_status <> 'REJECTED' THEN
        IF EXISTS (SELECT 1 FROM leave_request l
                    WHERE l.emp_id = p_emp
                      AND l.status = 'APPROVED'
                      AND l.leave_id <> p_id
                      AND l.start_date <= p_end
                      AND l.end_date   >= p_start) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: dates overlap with an already approved leave';
        END IF;
    END IF;

    IF p_status = 'APPROVED' THEN
        IF p_approver IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: approved_by is required to approve a leave';
        END IF;
        IF p_approver = p_emp THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: an employee cannot approve their own leave';
        END IF;
        SELECT status INTO v_appr FROM employee WHERE emp_id = p_approver;
        IF v_appr IS NULL OR v_appr <> 'ACTIVE' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: approver must be an ACTIVE employee';
        END IF;
        IF EXISTS (SELECT 1 FROM attendance a
                    WHERE a.emp_id = p_emp
                      AND a.att_date BETWEEN p_start AND p_end
                      AND a.status IN ('PRESENT', 'LATE', 'HALF_DAY')) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Leave rejected: attendance already recorded as present within these dates';
        END IF;
    END IF;
END$$

-- ---------------------------------------------------------------------
-- TRIGGERS
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_attendance_bi BEFORE INSERT ON attendance
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(10);
    SET v_status = NEW.status;
    CALL sp_validate_attendance(NEW.emp_id, NEW.att_date, NEW.check_in, NEW.check_out, v_status);
    SET NEW.status = v_status;
END$$

CREATE TRIGGER trg_attendance_bu BEFORE UPDATE ON attendance
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(10);
    SET v_status = NEW.status;
    CALL sp_validate_attendance(NEW.emp_id, NEW.att_date, NEW.check_in, NEW.check_out, v_status);
    SET NEW.status = v_status;
END$$

CREATE TRIGGER trg_leave_bi BEFORE INSERT ON leave_request
FOR EACH ROW
BEGIN
    CALL sp_validate_leave(0, NEW.emp_id, NEW.start_date, NEW.end_date, NEW.status, NEW.approved_by);
END$$

CREATE TRIGGER trg_leave_bu BEFORE UPDATE ON leave_request
FOR EACH ROW
BEGIN
    CALL sp_validate_leave(OLD.leave_id, NEW.emp_id, NEW.start_date, NEW.end_date, NEW.status, NEW.approved_by);
END$$

-- audit trail for money-related tables
CREATE TRIGGER trg_salary_ai AFTER INSERT ON salary
FOR EACH ROW
BEGIN
    INSERT INTO audit_log (table_name, action, record_id, details, changed_by)
    VALUES ('salary', 'INSERT', NEW.salary_id,
            CONCAT('emp_id=', NEW.emp_id, ' basic=', NEW.basic_salary, ' hra=', NEW.hra,
                   ' allowances=', NEW.allowances, ' from=', NEW.effective_from),
            USER());
END$$

CREATE TRIGGER trg_payroll_au AFTER UPDATE ON payroll
FOR EACH ROW
BEGIN
    INSERT INTO audit_log (table_name, action, record_id, details, changed_by)
    VALUES ('payroll', 'UPDATE', NEW.payroll_id,
            CONCAT('net_pay ', OLD.net_pay, ' -> ', NEW.net_pay), USER());
END$$

CREATE TRIGGER trg_payroll_ad AFTER DELETE ON payroll
FOR EACH ROW
BEGIN
    INSERT INTO audit_log (table_name, action, record_id, details, changed_by)
    VALUES ('payroll', 'DELETE', OLD.payroll_id,
            CONCAT('emp_id=', OLD.emp_id, ' period=', OLD.pay_year, '-', OLD.pay_month,
                   ' net_pay=', OLD.net_pay), USER());
END$$

DELIMITER ;
