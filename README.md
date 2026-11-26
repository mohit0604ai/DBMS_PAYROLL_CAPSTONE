# Payroll & Attendance System (DBMS Capstone)

Full-lifecycle DBMS application for a mid-sized IT firm (fictional "TechNova Solutions"):
data modelling → SQL/procedural logic → reports & optimisation → security & testing → role-based application.
Database: **MySQL 8.0.19+** (InnoDB). App: **Python 3.9+** with `mysql-connector-python`.

> **Verification status:** all scripts were run on MySQL 8.0 (MySQL Workbench, Windows). `08_tests.sql`: 57 of 57 tests PASS.
> `09_verify_expected.sql`: 36 of 36 payslips match an independent Python calculation (0 mismatches). The CLI was tested as
> `hr_admin` and as an employee (`emp3`).

## Folder layout
| Path | Phase | Content |
|------|-------|---------|
| `docs/er_diagram.png`, `Payroll_Attendance_Capstone_Report.docx` | 1, 5 | ER diagram, and the final report with all screenshots |
| `sql/01_schema.sql` | 1-2 | DDL: 8 tables, PK/FK/UNIQUE/CHECK |
| `sql/02_routines_triggers.sql` | 2 | functions (working days, tax, paid days), `sp_generate_payroll`, `sp_run_monthly_payroll`, validation triggers |
| `sql/03_sample_data.sql` | 2 | 12 employees, 780 attendance rows (Aug-Oct 2026), leaves, payroll Aug+Sep |
| `sql/04_reports.sql` | 3 | monthly attendance summary, salary slip, late-marks report |
| `sql/05_indexes_explain.sql` | 3 | indexes + EXPLAIN / EXPLAIN ANALYZE before/after (real data and 300k-row copy) |
| `sql/06_security_rbac.sql` | 4 | roles, own-record views, users |
| `sql/07_transactions.sql` | 4 | `sp_update_salary`, `sp_decide_leave`, `sp_add_employee`, COMMIT/ROLLBACK demo |
| `sql/08_tests.sql`, `tests/` | 4 | ~55 self-checking tests + RBAC tests per login |
| `sql/09_verify_expected.sql` | 4 | DB payroll vs independent Python calculation |
| `app/payroll_cli.py` | 5 | HR and Employee menus |
| `tools/generate_sample_data.py` | - | regenerates 03 and 09 and `docs/expected_payroll.csv` |

## Run it
```bash
./run_all.sh                       # Linux/macOS/Git Bash: runs 01..09 + RBAC tests, saves output_traces/*.txt
powershell -ExecutionPolicy Bypass -File .\run_all.ps1   # Windows PowerShell version
pip install -r app/requirements.txt
python app/payroll_cli.py          # log in as hr_admin or emp1..emp12
```
Demo logins: `hr_admin / HrAdmin@2026!`, `emp3 / Emp@3#2026` (pattern `emp<N> / Emp@<N>#2026`). Change for real use.
Run the scripts on a fresh server session; `01_schema.sql` drops and recreates `payroll_db`.
Dates: sample data is in the past only if you run it after 30 Oct 2026.

## Business rules
Working days = Mon-Fri. Paid days = PRESENT + LATE + ½ HALF_DAY + ON_LEAVE (paid leave types); everything else unpaid.
Earned gross = gross × paid/working. PF = 12% of basic (pro-rated). Tax = monthly TDS from slabs on annualised earned gross
(0% ≤ 3L, 5% ≤ 7L, 10% ≤ 10L, 15% ≤ 12L, 20% ≤ 15L, 30% above; no cess/rebate). Check-in after 09:30:00 = LATE.

## Screenshots to take for submission
`output_traces/04_reports.txt`, `05_indexes_explain.txt` (before/after plans), `08_tests.txt` (all PASS), `09_verify_expected.txt`,
`rbac_employee_tests.txt` (denials), and the CLI for both roles.

## Notes
* Script `05_indexes_explain.sql` creates a temporary 300,000-row table to measure the index; re-running it on the same database is safe now.
* `08_tests.sql` must be run on a fresh database: re-run `01, 02, 03, 04, 06, 07` first.
* Employees log in with their own MySQL account. The app runs `SET ROLE ALL` after connecting, so no default role is needed.
* `screenshots/` holds the screenshots used in the report.
