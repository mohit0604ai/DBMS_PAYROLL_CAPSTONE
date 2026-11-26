#!/usr/bin/env python3
"""
Generates sql/03_sample_data.sql (Phase 2 sample data) and
docs/expected_payroll.csv (an INDEPENDENT Python calculation of the payroll the
SQL procedures should produce, used to cross-check the database results).

Data set : 12 employees, 4 departments, Aug-Oct 2026 attendance (every weekday),
           8 leave requests, 1 salary revision.   Seeded => reproducible.
"""
import csv
import datetime as dt
import random
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
D = Decimal
random.seed(2026)

# ----------------------------------------------------------------- master data
DEPTS = ["HR", "Engineering", "Finance", "Sales"]

# emp_id, code, name, dept, designation, join_date, basic, hra, allowances
EMPLOYEES = [
    (1,  "EMP001", "Neha Sharma",    "HR",          "HR Manager",              "2019-03-11", 90000, 36000, 12000),
    (2,  "EMP002", "Rohit Verma",    "HR",          "HR Executive",            "2022-06-20", 38000, 15200,  4000),
    (3,  "EMP003", "Ananya Iyer",    "Engineering", "Senior Software Engineer","2020-01-13", 95000, 38000, 15000),
    (4,  "EMP004", "Karan Mehta",    "Engineering", "Software Engineer",       "2023-02-06", 60000, 24000,  8000),
    (5,  "EMP005", "Priya Nair",     "Engineering", "QA Engineer",             "2022-09-12", 52000, 20800,  6000),
    (6,  "EMP006", "Arjun Singh",    "Engineering", "Tech Lead",               "2018-07-02",110000, 44000, 20000),
    (7,  "EMP007", "Sneha Kulkarni", "Finance",     "Accountant",              "2021-04-05", 48000, 19200,  5000),
    (8,  "EMP008", "Vikram Rao",     "Finance",     "Finance Manager",         "2017-11-20", 85000, 34000, 12000),
    (9,  "EMP009", "Meera Joshi",    "Sales",       "Sales Executive",         "2024-01-08", 35000, 14000,  5000),
    (10, "EMP010", "Rahul Gupta",    "Sales",       "Account Manager",         "2021-08-16", 65000, 26000,  9000),
    (11, "EMP011", "Divya Menon",    "Engineering", "UI/UX Designer",          "2023-10-09", 55000, 22000,  6000),
    (12, "EMP012", "Aditya Kapoor",  "Engineering", "DevOps Engineer",         "2024-05-13", 72000, 28800, 10000),
]
PHONES = {i: f"98{(10000000 + i * 1234567) % 100000000:08d}" for i in range(1, 13)}

# one revision: emp 4 gets a raise from 2026-10-01
OLD_STRUCT_END = {4: "2026-09-30"}
RAISE = {4: (66000, 26400, 9000, "2026-10-01")}

# leave_id order matters (tests refer to ids)
# emp, type, start, end, status, approver, reason, applied_on
LEAVES = [
    (3,  "CASUAL", "2026-08-12", "2026-08-13", "APPROVED", 1, "Family function",          "2026-08-05"),  # 1
    (4,  "SICK",   "2026-09-07", "2026-09-09", "APPROVED", 1, "Viral fever",              "2026-09-07"),  # 2
    (5,  "EARNED", "2026-10-12", "2026-10-16", "APPROVED", 1, "Vacation",                 "2026-09-28"),  # 3
    (6,  "UNPAID", "2026-09-21", "2026-09-22", "APPROVED", 1, "Personal work",            "2026-09-14"),  # 4
    (7,  "SICK",   "2026-08-24", "2026-08-25", "APPROVED", 8, "Dental surgery",           "2026-08-24"),  # 5
    (9,  "CASUAL", "2026-10-26", "2026-10-26", "APPROVED", 1, "Bank work",                "2026-10-20"),  # 6
    (10, "CASUAL", "2026-09-28", "2026-09-28", "PENDING",  None, "Relative visiting",     "2026-09-25"),  # 7
    (8,  "EARNED", "2026-10-05", "2026-10-06", "REJECTED", 1, "Peak quarter-end work",    "2026-10-01"),  # 8
    (12, "CASUAL", "2026-11-02", "2026-11-03", "PENDING",  None, "Wedding",               "2026-10-28"),  # 9
]
PAID_LEAVE_TYPES = {"CASUAL", "SICK", "EARNED"}

# deterministic overrides for test cases
FORCE_PRESENT = {(10, dt.date(2026, 9, 28))}      # pending leave day on which emp10 actually worked

START, END = dt.date(2026, 8, 3), dt.date(2026, 10, 30)   # attendance window


def d(s):
    return dt.date.fromisoformat(s)


def weekdays(a, b):
    x = a
    while x <= b:
        if x.weekday() < 5:
            yield x
        x += dt.timedelta(days=1)


def working_days(y, m):
    first = dt.date(y, m, 1)
    last = (dt.date(y + (m == 12), m % 12 + 1, 1) - dt.timedelta(days=1))
    return sum(1 for _ in weekdays(first, last))


def hhmm(minutes):
    return f"{minutes // 60:02d}:{minutes % 60:02d}:00"


# ------------------------------------------------------------ attendance data
leave_of = {}      # (emp, date) -> leave type
for (e, t, s, en, st, *_r) in LEAVES:
    if st == "APPROVED":
        for day in weekdays(d(s), d(en)):
            leave_of[(e, day)] = t

attendance = []    # (emp, date, in, out, status)
for emp in EMPLOYEES:
    eid = emp[0]
    for day in weekdays(START, END):
        if (eid, day) in leave_of:
            attendance.append((eid, day, None, None, "ON_LEAVE"))
            continue
        r = random.random()
        if (eid, day) in FORCE_PRESENT:
            r = 0.0
        if r < 0.80:                                   # on time
            cin = random.randint(8 * 60 + 40, 9 * 60 + 29)
            cout = random.randint(17 * 60 + 30, 19 * 60 + 15)
            attendance.append((eid, day, hhmm(cin), hhmm(cout), "PRESENT"))
        elif r < 0.90:                                 # late
            cin = random.randint(9 * 60 + 31, 10 * 60 + 25)
            cout = random.randint(18 * 60 + 30, 19 * 60 + 30)
            attendance.append((eid, day, hhmm(cin), hhmm(cout), "LATE"))
        elif r < 0.94:                                 # half day
            cin = random.randint(9 * 60, 9 * 60 + 25)
            cout = random.randint(13 * 60, 13 * 60 + 30)
            attendance.append((eid, day, hhmm(cin), hhmm(cout), "HALF_DAY"))
        elif r < 0.97:                                 # absent
            attendance.append((eid, day, None, None, "ABSENT"))
        else:                                          # on time again
            cin = random.randint(8 * 60 + 50, 9 * 60 + 20)
            cout = random.randint(17 * 60 + 30, 18 * 60 + 30)
            attendance.append((eid, day, hhmm(cin), hhmm(cout), "PRESENT"))

# --------------------------------------------------------------- write SQL
out = []
w = out.append
w("-- =====================================================================")
w("-- PHASE 2 : Sample data  (GENERATED by tools/generate_sample_data.py)")
w("-- 12 employees / 4 departments / attendance for every weekday Aug-Oct 2026")
w("-- All rows pass through the Phase 2 triggers, so the data is validated.")
w("-- =====================================================================")
w("USE payroll_db;")
w("")
w("INSERT INTO department (dept_name) VALUES " + ", ".join(f"('{x}')" for x in DEPTS) + ";")
w("")
w("INSERT INTO employee (emp_id, emp_code, full_name, email, phone, dept_id, designation, join_date) VALUES")
rows = []
for (eid, code, name, dept, desg, join, *_s) in EMPLOYEES:
    email = name.lower().replace(" ", ".") + "@technova.example"
    rows.append(f"({eid}, '{code}', '{name}', '{email}', '{PHONES[eid]}', "
                f"(SELECT dept_id FROM department WHERE dept_name = '{dept}'), '{desg}', '{join}')")
w(",\n".join(rows) + ";")
w("")
w("-- salary structures (employee 4 has a revision effective 2026-10-01)")
w("INSERT INTO salary (emp_id, basic_salary, hra, allowances, effective_from, effective_to) VALUES")
rows = []
for (eid, code, name, dept, desg, join, basic, hra, allow) in EMPLOYEES:
    eff_to = f"'{OLD_STRUCT_END[eid]}'" if eid in OLD_STRUCT_END else "NULL"
    rows.append(f"({eid}, {basic}.00, {hra}.00, {allow}.00, '{join}', {eff_to})")
for eid, (basic, hra, allow, eff) in RAISE.items():
    rows.append(f"({eid}, {basic}.00, {hra}.00, {allow}.00, '{eff}', NULL)")
w(",\n".join(rows) + ";")
w("")
w("-- leave requests (loaded BEFORE attendance so ON_LEAVE rows can be validated)")
w("INSERT INTO leave_request (emp_id, leave_type, start_date, end_date, status, reason, applied_on, approved_by) VALUES")
rows = []
for (e, t, s, en, st, ap, reason, applied) in LEAVES:
    rows.append(f"({e}, '{t}', '{s}', '{en}', '{st}', '{reason}', '{applied}', {ap if ap else 'NULL'})")
w(",\n".join(rows) + ";")
w("")
w("-- attendance: one INSERT per employee per month")
by = {}
for (eid, day, cin, cout, st) in attendance:
    by.setdefault((eid, day.month), []).append((day, cin, cout, st))
for (eid, month), items in sorted(by.items()):
    w(f"INSERT INTO attendance (emp_id, att_date, check_in, check_out, status) VALUES")
    vals = []
    for (day, cin, cout, st) in items:
        ci = f"'{cin}'" if cin else "NULL"
        co = f"'{cout}'" if cout else "NULL"
        vals.append(f"({eid}, '{day}', {ci}, {co}, '{st}')")
    w(",\n".join(vals) + ";")
w("")
w("-- payroll for August and September 2026 (October is generated in Phase 4 tests / by HR in the app)")
w("CALL sp_run_monthly_payroll(2026, 8);")
w("CALL sp_run_monthly_payroll(2026, 9);")
w("")
w("-- quick sanity check")
w("SELECT (SELECT COUNT(*) FROM department)    AS departments,")
w("       (SELECT COUNT(*) FROM employee)      AS employees,")
w("       (SELECT COUNT(*) FROM leave_request) AS leave_requests,")
w("       (SELECT COUNT(*) FROM attendance)    AS attendance_rows,")
w("       (SELECT COUNT(*) FROM payroll)       AS payslips;")
(ROOT / "sql" / "03_sample_data.sql").write_text("\n".join(out) + "\n", encoding="utf-8")

# ------------------------------------------------- independent expected payroll
def q2(x):
    return x.quantize(D("0.01"), rounding=ROUND_HALF_UP)


def monthly_tax(monthly):
    a = monthly * 12
    t = (D("0.05") * max(D(0), min(a, D(700000)) - 300000)
         + D("0.10") * max(D(0), min(a, D(1000000)) - 700000)
         + D("0.15") * max(D(0), min(a, D(1200000)) - 1000000)
         + D("0.20") * max(D(0), min(a, D(1500000)) - 1200000)
         + D("0.30") * max(D(0), a - 1500000))
    return q2(t / 12)


def struct_on(eid, day):
    base = next(e for e in EMPLOYEES if e[0] == eid)
    if eid in RAISE and day >= d(RAISE[eid][3]):
        b, h, a, _ = RAISE[eid]
        return D(b), D(h), D(a)
    return D(base[6]), D(base[7]), D(base[8])


expected = []
for (y, m) in [(2026, 8), (2026, 9), (2026, 10)]:
    wd = working_days(y, m)
    last = dt.date(y, m + 1, 1) - dt.timedelta(days=1)
    for emp in EMPLOYEES:
        eid = emp[0]
        paid = D(0)
        for (e, day, cin, cout, st) in attendance:
            if e != eid or day.year != y or day.month != m:
                continue
            if st in ("PRESENT", "LATE"):
                paid += 1
            elif st == "HALF_DAY":
                paid += D("0.5")
            elif st == "ON_LEAVE" and leave_of[(e, day)] in PAID_LEAVE_TYPES:
                paid += 1
        paid = min(paid, D(wd))
        basic, hra, allow = struct_on(eid, last)
        gross = basic + hra + allow
        earned = q2(gross * paid / wd)
        pf = q2(D("0.12") * basic * paid / wd)
        tax = monthly_tax(earned)
        net = max(earned - pf - tax, D(0))
        expected.append([emp[1], emp[2], y, m, wd, paid, D(wd) - paid, earned, pf, tax, net])

with open(ROOT / "docs" / "expected_payroll.csv", "w", newline="", encoding="utf-8") as fh:
    cw = csv.writer(fh)
    cw.writerow(["emp_code", "full_name", "pay_year", "pay_month", "working_days", "paid_days",
                 "unpaid_days", "gross_earned", "pf_deduction", "tax_deduction", "net_pay"])
    cw.writerows(expected)

# ----------------------------------------- SQL that cross-checks DB vs Python
v = []
v.append("-- =====================================================================")
v.append("-- Cross-check: payroll computed by the SQL procedures vs an INDEPENDENT")
v.append("-- Python calculation (tools/generate_sample_data.py).  GENERATED FILE.")
v.append("-- Run AFTER 08_tests.sql (which generates the October payroll).")
v.append("-- Tolerance: 0.01 (rounding differences between DECIMAL and Python Decimal).")
v.append("-- =====================================================================")
v.append("USE payroll_db;")
v.append("DROP TEMPORARY TABLE IF EXISTS expected_payroll;")
v.append("CREATE TEMPORARY TABLE expected_payroll (")
v.append("  emp_code VARCHAR(12), pay_year SMALLINT, pay_month TINYINT, working_days INT,")
v.append("  paid_days DECIMAL(4,1), gross_earned DECIMAL(12,2), pf_deduction DECIMAL(12,2),")
v.append("  tax_deduction DECIMAL(12,2), net_pay DECIMAL(12,2));")
v.append("INSERT INTO expected_payroll VALUES")
v.append(",\n".join(f"('{r[0]}', {r[2]}, {r[3]}, {r[4]}, {r[5]}, {r[7]}, {r[8]}, {r[9]}, {r[10]})" for r in expected) + ";")
v.append("")
v.append("SELECT COUNT(*) AS expected_rows,")
v.append("       (SELECT COUNT(*) FROM payroll) AS payroll_rows_in_db FROM expected_payroll;")
v.append("")
v.append("SELECT '--- rows where DB and Python disagree (empty = everything matches) ---' AS check_name;")
v.append("SELECT x.emp_code, x.pay_year, x.pay_month,")
v.append("       p.paid_days AS db_paid, x.paid_days AS py_paid,")
v.append("       p.gross_earned AS db_gross, x.gross_earned AS py_gross,")
v.append("       p.pf_deduction AS db_pf, x.pf_deduction AS py_pf,")
v.append("       p.tax_deduction AS db_tax, x.tax_deduction AS py_tax,")
v.append("       p.net_pay AS db_net, x.net_pay AS py_net")
v.append("  FROM expected_payroll x")
v.append("  JOIN employee e ON e.emp_code = x.emp_code")
v.append("  LEFT JOIN payroll p ON p.emp_id = e.emp_id AND p.pay_year = x.pay_year AND p.pay_month = x.pay_month")
v.append(" WHERE p.payroll_id IS NULL")
v.append("    OR p.working_days <> x.working_days")
v.append("    OR p.paid_days <> x.paid_days")
v.append("    OR ABS(p.gross_earned - x.gross_earned) > 0.01")
v.append("    OR ABS(p.pf_deduction - x.pf_deduction) > 0.01")
v.append("    OR ABS(p.tax_deduction - x.tax_deduction) > 0.01")
v.append("    OR ABS(p.net_pay - x.net_pay) > 0.01;")
v.append("")
v.append("SELECT COUNT(*) AS matching_payslips")
v.append("  FROM expected_payroll x")
v.append("  JOIN employee e ON e.emp_code = x.emp_code")
v.append("  JOIN payroll p ON p.emp_id = e.emp_id AND p.pay_year = x.pay_year AND p.pay_month = x.pay_month")
v.append(" WHERE p.working_days = x.working_days AND p.paid_days = x.paid_days")
v.append("   AND ABS(p.gross_earned - x.gross_earned) <= 0.01 AND ABS(p.pf_deduction - x.pf_deduction) <= 0.01")
v.append("   AND ABS(p.tax_deduction - x.tax_deduction) <= 0.01 AND ABS(p.net_pay - x.net_pay) <= 0.01;")
(ROOT / "sql" / "09_verify_expected.sql").write_text("\n".join(v) + "\n", encoding="utf-8")

print("attendance rows :", len(attendance))
print("working days    :", {m: working_days(2026, m) for m in (2, 8, 9, 10)})
print("status counts   :", {s: sum(1 for a in attendance if a[4] == s) for s in
                            ("PRESENT", "LATE", "HALF_DAY", "ABSENT", "ON_LEAVE")})
print("expected rows   :", len(expected))
print("tax(25000)=%s tax(50000)=%s tax(100000)=%s" % (monthly_tax(D(25000)), monthly_tax(D(50000)), monthly_tax(D(100000))))
