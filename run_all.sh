#!/usr/bin/env bash
# Runs every phase in order and stores the output in output_traces/ (for screenshots).
# Usage:  MYSQL_ROOT_USER=root ./run_all.sh     (you will be asked for the root password once)
set -u
cd "$(dirname "$0")"
U="${MYSQL_ROOT_USER:-root}"
if [ -z "${MYSQL_PWD:-}" ]; then read -r -s -p "MySQL password for $U: " MYSQL_PWD; echo; export MYSQL_PWD; fi
mkdir -p output_traces
run() {  # file  flags
  echo ">> $1"
  mysql -u"$U" --table --force $2 < "$1" 2>&1 | tee "output_traces/$(basename "${1%.sql}").txt" > /dev/null
}
run sql/01_schema.sql
run sql/02_routines_triggers.sql
run sql/03_sample_data.sql
run sql/04_reports.sql -v
run sql/05_indexes_explain.sql -v
run sql/06_security_rbac.sql
run sql/07_transactions.sql -v
run sql/08_tests.sql
run sql/09_verify_expected.sql
echo ">> RBAC test as employee emp3"
MYSQL_PWD='Emp@3#2026' mysql -uemp3 --table --force -v payroll_db < tests/rbac_employee_tests.sql 2>&1 > output_traces/rbac_employee_tests.txt
echo ">> RBAC test as hr_admin"
MYSQL_PWD='HrAdmin@2026!' mysql -uhr_admin --table --force -v payroll_db < tests/rbac_hr_tests.sql 2>&1 > output_traces/rbac_hr_tests.txt
echo "Done. Open output_traces/*.txt and take your screenshots."
