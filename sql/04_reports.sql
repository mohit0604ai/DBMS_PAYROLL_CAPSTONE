-- =====================================================================
-- PHASE 3 : Query & report development
-- Requires : 01, 02, 03 executed (uses the Phase 2 data)
-- Reports  : (1) monthly attendance summary   (2) salary slip per employee
--            (3) late-marks report
-- Each report is a stored procedure so the Phase 5 application can reuse
-- exactly the same SQL.  Date filters use  att_date BETWEEN first AND last
-- (never YEAR(att_date)=..) so they can use indexes (see 05_indexes_explain.sql).
-- =====================================================================
USE payroll_db;

DROP PROCEDURE IF EXISTS sp_rpt_monthly_attendance;
DROP PROCEDURE IF EXISTS sp_rpt_salary_slip;
DROP PROCEDURE IF EXISTS sp_rpt_late_marks;

DELIMITER $$

-- ---------------------------------------------------------------------
-- Report 1 : monthly attendance summary for every active employee
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_rpt_monthly_attendance(IN p_year SMALLINT, IN p_month TINYINT)
READS SQL DATA
BEGIN
    DECLARE v_first DATE;
    DECLARE v_last  DATE;
    DECLARE v_wd    INT;

    SET v_first = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_last  = LAST_DAY(v_first);
    SET v_wd    = fn_working_days(p_year, p_month);

    SELECT e.emp_code,
           e.full_name,
           d.dept_name,
           COALESCE(SUM(a.status = 'PRESENT'),  0) AS present_days,
           COALESCE(SUM(a.status = 'LATE'),     0) AS late_days,
           COALESCE(SUM(a.status = 'HALF_DAY'), 0) AS half_days,
           COALESCE(SUM(a.status = 'ABSENT'),   0) AS absent_days,
           COALESCE(SUM(a.status = 'ON_LEAVE'), 0) AS leave_days,
           v_wd                                    AS working_days,
           ROUND(100 * (COALESCE(SUM(a.status IN ('PRESENT','LATE')), 0)
                        + 0.5 * COALESCE(SUM(a.status = 'HALF_DAY'), 0)) / v_wd, 1) AS attendance_pct
      FROM employee e
      JOIN department d      ON d.dept_id = e.dept_id
      LEFT JOIN attendance a ON a.emp_id = e.emp_id
                            AND a.att_date BETWEEN v_first AND v_last
     WHERE e.status = 'ACTIVE'
       AND e.join_date <= v_last
     GROUP BY e.emp_id, e.emp_code, e.full_name, d.dept_name
     ORDER BY e.emp_code;
END$$

-- ---------------------------------------------------------------------
-- Report 2 : salary slip.  p_emp = NULL  => salary register (all employees)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_rpt_salary_slip(IN p_emp INT UNSIGNED, IN p_year SMALLINT, IN p_month TINYINT)
READS SQL DATA
BEGIN
    SELECT e.emp_code,
           e.full_name,
           d.dept_name,
           e.designation,
           CONCAT(p.pay_year, '-', LPAD(p.pay_month, 2, '0')) AS pay_period,
           s.basic_salary,
           s.hra,
           s.allowances,
           (s.basic_salary + s.hra + s.allowances)            AS gross_monthly,
           p.working_days,
           p.paid_days,
           p.unpaid_days,
           p.gross_earned,
           p.pf_deduction,
           p.tax_deduction,
           (p.pf_deduction + p.tax_deduction)                 AS total_deductions,
           p.net_pay
      FROM payroll p
      JOIN employee   e ON e.emp_id   = p.emp_id
      JOIN department d ON d.dept_id  = e.dept_id
      JOIN salary     s ON s.salary_id = p.salary_id
     WHERE p.pay_year = p_year
       AND p.pay_month = p_month
       AND (p_emp IS NULL OR p.emp_id = p_emp)
     ORDER BY e.emp_code;
END$$

-- ---------------------------------------------------------------------
-- Report 3 : late-marks report (employees with >= p_min_lates late marks)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_rpt_late_marks(IN p_year SMALLINT, IN p_month TINYINT, IN p_min_lates INT)
READS SQL DATA
BEGIN
    DECLARE v_first DATE;
    DECLARE v_last  DATE;

    SET v_first = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_last  = LAST_DAY(v_first);

    SELECT e.emp_code,
           e.full_name,
           d.dept_name,
           COUNT(*)                                                       AS late_count,
           ROUND(AVG(TIME_TO_SEC(a.check_in) - TIME_TO_SEC('09:30:00')) / 60, 0) AS avg_minutes_late,
           MAX(a.check_in)                                                AS latest_check_in,
           CASE WHEN COUNT(*) >= 3 THEN 'HR WARNING' ELSE 'OK' END        AS remark
      FROM attendance a
      JOIN employee   e ON e.emp_id  = a.emp_id
      JOIN department d ON d.dept_id = e.dept_id
     WHERE a.status = 'LATE'
       AND a.att_date BETWEEN v_first AND v_last
     GROUP BY e.emp_id, e.emp_code, e.full_name, d.dept_name
    HAVING COUNT(*) >= p_min_lates
     ORDER BY late_count DESC, e.emp_code;
END$$

DELIMITER ;

-- ======================= demonstration calls ==========================
SELECT '--- Report 1 : monthly attendance summary, September 2026 ---' AS report;
CALL sp_rpt_monthly_attendance(2026, 9);

SELECT '--- Report 2a : salary slip of EMP004 (Karan Mehta), September 2026 ---' AS report;
CALL sp_rpt_salary_slip(4, 2026, 9);

SELECT '--- Report 2b : salary register for ALL employees, August 2026 ---' AS report;
CALL sp_rpt_salary_slip(NULL, 2026, 8);

SELECT '--- Report 3 : late-marks report, September 2026 (>= 1 late mark) ---' AS report;
CALL sp_rpt_late_marks(2026, 9, 1);

-- Extra analysis: department-wise payroll cost for each generated month
SELECT '--- Department-wise payroll cost ---' AS report;
SELECT d.dept_name, p.pay_year, p.pay_month,
       COUNT(*)           AS employees_paid,
       SUM(p.gross_earned) AS gross_cost,
       SUM(p.tax_deduction) AS tax_withheld,
       SUM(p.net_pay)     AS net_paid
  FROM payroll p
  JOIN employee e   ON e.emp_id = p.emp_id
  JOIN department d ON d.dept_id = e.dept_id
 GROUP BY d.dept_name, p.pay_year, p.pay_month
 ORDER BY p.pay_year, p.pay_month, d.dept_name;
