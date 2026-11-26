-- =====================================================================
-- Cross-check: payroll computed by the SQL procedures vs an INDEPENDENT
-- Python calculation (tools/generate_sample_data.py).  GENERATED FILE.
-- Run AFTER 08_tests.sql (which generates the October payroll).
-- Tolerance: 0.01 (rounding differences between DECIMAL and Python Decimal).
-- =====================================================================
USE payroll_db;
DROP TEMPORARY TABLE IF EXISTS expected_payroll;
CREATE TEMPORARY TABLE expected_payroll (
  emp_code VARCHAR(12), pay_year SMALLINT, pay_month TINYINT, working_days INT,
  paid_days DECIMAL(4,1), gross_earned DECIMAL(12,2), pf_deduction DECIMAL(12,2),
  tax_deduction DECIMAL(12,2), net_pay DECIMAL(12,2));
INSERT INTO expected_payroll VALUES
('EMP001', 2026, 8, 21, 21, 138000.00, 10800.00, 15566.67, 111633.33),
('EMP002', 2026, 8, 21, 19.0, 51752.38, 4125.71, 1337.62, 46289.05),
('EMP003', 2026, 8, 21, 19.5, 137428.57, 10585.71, 15395.24, 111447.62),
('EMP004', 2026, 8, 21, 20.5, 89809.52, 7028.57, 5138.09, 77642.86),
('EMP005', 2026, 8, 21, 21, 78800.00, 6240.00, 3713.33, 68846.67),
('EMP006', 2026, 8, 21, 19.5, 161571.43, 12257.14, 22638.10, 126676.19),
('EMP007', 2026, 8, 21, 19, 65323.81, 5211.43, 2365.71, 57746.67),
('EMP008', 2026, 8, 21, 19.5, 121642.86, 9471.43, 10995.24, 101176.19),
('EMP009', 2026, 8, 21, 19.5, 50142.86, 3900.00, 1257.14, 44985.72),
('EMP010', 2026, 8, 21, 20.5, 97619.05, 7614.29, 6309.52, 83695.24),
('EMP011', 2026, 8, 21, 19.5, 77071.43, 6128.57, 3540.48, 67402.38),
('EMP012', 2026, 8, 21, 20, 105523.81, 8228.57, 7771.43, 89523.81),
('EMP001', 2026, 9, 22, 20.0, 125454.55, 9818.18, 11803.03, 103833.34),
('EMP002', 2026, 9, 22, 21, 54600.00, 4352.73, 1480.00, 48767.27),
('EMP003', 2026, 9, 22, 20, 134545.45, 10363.64, 14530.30, 109651.51),
('EMP004', 2026, 9, 22, 21.5, 89909.09, 7036.36, 5153.03, 77719.70),
('EMP005', 2026, 9, 22, 21.5, 77009.09, 6098.18, 3534.24, 67376.67),
('EMP006', 2026, 9, 22, 20, 158181.82, 12000.00, 21621.21, 124560.61),
('EMP007', 2026, 9, 22, 20, 65636.36, 5236.36, 2396.97, 58003.03),
('EMP008', 2026, 9, 22, 22, 131000.00, 10200.00, 13466.67, 107333.33),
('EMP009', 2026, 9, 22, 19.5, 47863.64, 3722.73, 1143.18, 42997.73),
('EMP010', 2026, 9, 22, 19.5, 88636.36, 6913.64, 4962.12, 76760.60),
('EMP011', 2026, 9, 22, 21.0, 79227.27, 6300.00, 3756.06, 69171.21),
('EMP012', 2026, 9, 22, 21.5, 108281.82, 8443.64, 8323.03, 91515.15),
('EMP001', 2026, 10, 22, 20.0, 125454.55, 9818.18, 11803.03, 103833.34),
('EMP002', 2026, 10, 22, 20.5, 53300.00, 4249.09, 1415.00, 47635.91),
('EMP003', 2026, 10, 22, 22, 148000.00, 11400.00, 18566.67, 118033.33),
('EMP004', 2026, 10, 22, 22, 101400.00, 7920.00, 6946.67, 86533.33),
('EMP005', 2026, 10, 22, 21, 75218.18, 5956.36, 3355.15, 65906.67),
('EMP006', 2026, 10, 22, 20.5, 162136.36, 12300.00, 22807.57, 127028.79),
('EMP007', 2026, 10, 22, 22, 72200.00, 5760.00, 3053.33, 63386.67),
('EMP008', 2026, 10, 22, 22, 131000.00, 10200.00, 13466.67, 107333.33),
('EMP009', 2026, 10, 22, 21, 51545.45, 4009.09, 1327.27, 46209.09),
('EMP010', 2026, 10, 22, 21, 95454.55, 7445.45, 5984.85, 82024.25),
('EMP011', 2026, 10, 22, 21, 79227.27, 6300.00, 3756.06, 69171.21),
('EMP012', 2026, 10, 22, 22, 110800.00, 8640.00, 8826.67, 93333.33);

SELECT COUNT(*) AS expected_rows,
       (SELECT COUNT(*) FROM payroll) AS payroll_rows_in_db FROM expected_payroll;

SELECT '--- rows where DB and Python disagree (empty = everything matches) ---' AS check_name;
SELECT x.emp_code, x.pay_year, x.pay_month,
       p.paid_days AS db_paid, x.paid_days AS py_paid,
       p.gross_earned AS db_gross, x.gross_earned AS py_gross,
       p.pf_deduction AS db_pf, x.pf_deduction AS py_pf,
       p.tax_deduction AS db_tax, x.tax_deduction AS py_tax,
       p.net_pay AS db_net, x.net_pay AS py_net
  FROM expected_payroll x
  JOIN employee e ON e.emp_code = x.emp_code
  LEFT JOIN payroll p ON p.emp_id = e.emp_id AND p.pay_year = x.pay_year AND p.pay_month = x.pay_month
 WHERE p.payroll_id IS NULL
    OR p.working_days <> x.working_days
    OR p.paid_days <> x.paid_days
    OR ABS(p.gross_earned - x.gross_earned) > 0.01
    OR ABS(p.pf_deduction - x.pf_deduction) > 0.01
    OR ABS(p.tax_deduction - x.tax_deduction) > 0.01
    OR ABS(p.net_pay - x.net_pay) > 0.01;

SELECT COUNT(*) AS matching_payslips
  FROM expected_payroll x
  JOIN employee e ON e.emp_code = x.emp_code
  JOIN payroll p ON p.emp_id = e.emp_id AND p.pay_year = x.pay_year AND p.pay_month = x.pay_month
 WHERE p.working_days = x.working_days AND p.paid_days = x.paid_days
   AND ABS(p.gross_earned - x.gross_earned) <= 0.01 AND ABS(p.pf_deduction - x.pf_deduction) <= 0.01
   AND ABS(p.tax_deduction - x.tax_deduction) <= 0.01 AND ABS(p.net_pay - x.net_pay) <= 0.01;
