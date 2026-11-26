# Test assets

| File | Run as | What it proves |
|------|--------|----------------|
| `../sql/08_tests.sql` | root | 50+ self-checking tests (valid / invalid / boundary) for functions, triggers, constraints, transactions. Results land in table `test_log`. |
| `rbac_employee_tests.sql` | `emp3` | employee sees only own data; base tables, writes, procedures, DDL are denied |
| `rbac_hr_tests.sql` | `hr_admin` | HR has full data access + procedures, but no DDL / user management |
| `../sql/09_verify_expected.sql` | root | DB payroll == independent Python calculation (36 payslips) |

`../run_all.sh` runs everything in order and stores each output in `../output_traces/`.
