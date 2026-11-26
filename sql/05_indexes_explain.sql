-- =====================================================================
-- PHASE 3 : Indexes + query-plan improvement (before / after)
-- Requires : 01-04 executed.  Re-runnable (indexes are dropped first).
--
-- Part A : the real Phase 2 data (780 attendance rows)
-- Part B : a 300,000-row copy (attendance_bench) so the effect is large enough
--          to measure.  attendance_bench is a throw-away table.
--
-- The report used for the comparison is the LATE-MARKS report:
--     WHERE status = 'LATE' AND att_date BETWEEN first AND last
-- Only the UNIQUE (emp_id, att_date) index exists at the start, so a query that
-- filters by status + date range cannot use it (emp_id is the leading column).
-- =====================================================================
USE payroll_db;

DROP PROCEDURE IF EXISTS sp_drop_index_if_exists;
DELIMITER $$
CREATE PROCEDURE sp_drop_index_if_exists(IN p_table VARCHAR(64), IN p_index VARCHAR(64))
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.statistics
                WHERE table_schema = DATABASE()
                  AND table_name = p_table AND index_name = p_index) THEN
        SET @ddl = CONCAT('DROP INDEX `', p_index, '` ON `', p_table, '`');
        PREPARE st FROM @ddl;
        EXECUTE st;
        DEALLOCATE PREPARE st;
    END IF;
END$$
DELIMITER ;

CALL sp_drop_index_if_exists('attendance',    'idx_att_status_date');
CALL sp_drop_index_if_exists('attendance',    'idx_att_date_emp');
CALL sp_drop_index_if_exists('payroll',       'idx_payroll_period');

-- =====================================================================
-- PART A  -  real data
-- =====================================================================
SELECT '=== PART A / BEFORE indexes : late-marks query, September 2026 ===' AS step;

EXPLAIN
SELECT e.emp_code, COUNT(*) AS late_count, AVG(TIME_TO_SEC(a.check_in)) AS avg_checkin_sec
  FROM attendance a JOIN employee e ON e.emp_id = a.emp_id
 WHERE a.status = 'LATE' AND a.att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY e.emp_id, e.emp_code;

EXPLAIN ANALYZE
SELECT e.emp_code, COUNT(*) AS late_count, AVG(TIME_TO_SEC(a.check_in)) AS avg_checkin_sec
  FROM attendance a JOIN employee e ON e.emp_id = a.emp_id
 WHERE a.status = 'LATE' AND a.att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY e.emp_id, e.emp_code;

-- ---- indexes chosen for the Phase 3 reports -------------------------
-- late-marks report: equality on status first, then range on att_date,
-- emp_id + check_in make it a COVERING index (no table lookups at all)
CREATE INDEX idx_att_status_date ON attendance (status, att_date, emp_id, check_in);
-- monthly attendance summary: range on att_date, emp_id/status carried in the index
CREATE INDEX idx_att_date_emp    ON attendance (att_date, emp_id, status);
-- salary register / slips: filter by (year, month)
CREATE INDEX idx_payroll_period  ON payroll (pay_year, pay_month);
-- paid-day and overlap checks: equality on emp/status, then date range
-- (MySQL ties this index to the leave_request foreign key, so it cannot be dropped and
--  re-created; the helper below creates it only when it does not exist yet.)
DROP PROCEDURE IF EXISTS sp_create_leave_index;
DELIMITER $$
CREATE PROCEDURE sp_create_leave_index()
BEGIN
    DECLARE CONTINUE HANDLER FOR 1061 BEGIN END;   -- 1061 = duplicate key name
    CREATE INDEX idx_leave_emp_status_dates ON leave_request (emp_id, status, start_date, end_date);
END$$
DELIMITER ;
CALL sp_create_leave_index();
DROP PROCEDURE sp_create_leave_index;

ANALYZE TABLE attendance, payroll, leave_request;

SELECT '=== PART A / AFTER indexes : same query ===' AS step;

EXPLAIN
SELECT e.emp_code, COUNT(*) AS late_count, AVG(TIME_TO_SEC(a.check_in)) AS avg_checkin_sec
  FROM attendance a JOIN employee e ON e.emp_id = a.emp_id
 WHERE a.status = 'LATE' AND a.att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY e.emp_id, e.emp_code;

EXPLAIN ANALYZE
SELECT e.emp_code, COUNT(*) AS late_count, AVG(TIME_TO_SEC(a.check_in)) AS avg_checkin_sec
  FROM attendance a JOIN employee e ON e.emp_id = a.emp_id
 WHERE a.status = 'LATE' AND a.att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY e.emp_id, e.emp_code;

-- The report procedure itself now runs on the new index too:
CALL sp_rpt_late_marks(2026, 9, 1);

-- =====================================================================
-- PART B  -  300,000-row benchmark copy (clear before/after numbers)
-- =====================================================================
DROP TABLE IF EXISTS attendance_bench;
CREATE TABLE attendance_bench (
    att_id    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    emp_id    INT UNSIGNED NOT NULL,
    att_date  DATE NOT NULL,
    check_in  TIME NULL,
    check_out TIME NULL,
    status    ENUM('PRESENT','LATE','HALF_DAY','ABSENT','ON_LEAVE') NOT NULL,
    UNIQUE KEY uq_bench_emp_date (emp_id, att_date)      -- same starting point as the real table
) ENGINE=InnoDB;

SET SESSION cte_max_recursion_depth = 400000;

-- 1,000 employees x 300 days = 300,000 rows; every 12th row is LATE (~8%)
INSERT INTO attendance_bench (emp_id, att_date, check_in, check_out, status)
WITH RECURSIVE seq (n) AS (
    SELECT 0
    UNION ALL
    SELECT n + 1 FROM seq WHERE n < 299999
)
SELECT 1 + (n MOD 1000),
       DATE_ADD('2026-01-01', INTERVAL (n DIV 1000) DAY),
       CASE WHEN n MOD 12 = 0 THEN '09:47:00' ELSE '09:05:00' END,
       '18:00:00',
       CASE WHEN n MOD 12 = 0 THEN 'LATE' ELSE 'PRESENT' END
  FROM seq;

ANALYZE TABLE attendance_bench;
SELECT COUNT(*) AS bench_rows FROM attendance_bench;

SELECT '=== PART B / BEFORE index : 300k rows, late marks in September 2026 ===' AS step;
EXPLAIN
SELECT emp_id, COUNT(*) AS late_count
  FROM attendance_bench
 WHERE status = 'LATE' AND att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY emp_id;

EXPLAIN ANALYZE
SELECT emp_id, COUNT(*) AS late_count
  FROM attendance_bench
 WHERE status = 'LATE' AND att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY emp_id;

CREATE INDEX idx_bench_status_date ON attendance_bench (status, att_date, emp_id, check_in);
ANALYZE TABLE attendance_bench;

SELECT '=== PART B / AFTER index : same query ===' AS step;
EXPLAIN
SELECT emp_id, COUNT(*) AS late_count
  FROM attendance_bench
 WHERE status = 'LATE' AND att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY emp_id;

EXPLAIN ANALYZE
SELECT emp_id, COUNT(*) AS late_count
  FROM attendance_bench
 WHERE status = 'LATE' AND att_date BETWEEN '2026-09-01' AND '2026-09-30'
 GROUP BY emp_id;

-- clean up the benchmark table
DROP TABLE attendance_bench;

-- Index overview
SELECT table_name, index_name, GROUP_CONCAT(column_name ORDER BY seq_in_index) AS columns_in_index
  FROM information_schema.statistics
 WHERE table_schema = 'payroll_db'
   AND table_name IN ('attendance', 'payroll', 'leave_request')
 GROUP BY table_name, index_name
 ORDER BY table_name, index_name;
