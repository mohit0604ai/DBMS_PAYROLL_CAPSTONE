#!/usr/bin/env python3
"""
Payroll & Attendance System - role-based command line application (Phase 5)

* Log in with a MySQL account.  The role is read from the database
  (role_hr_admin or role_employee) - the application does not decide what you
  may do; MySQL does (Phase 4 RBAC).
* Every business rule (validation, tax, transactions) lives in the database
  (Phases 1-4).  This program only calls the same tables, views and stored
  procedures - it never re-implements them.

Run:   python app/payroll_cli.py
Demo logins (created by sql/06_security_rbac.sql):
       hr_admin / HrAdmin@2026!          (HR / Admin)
       emp3     / Emp@3#2026             (Employee, Ananya Iyer)   emp1..emp12 exist
"""
import datetime as dt
import getpass
import os
import sys
import warnings

try:
    import mysql.connector
    from mysql.connector import Error
except ImportError:                                    # pragma: no cover
    sys.exit("mysql-connector-python is missing.  Install it with:\n"
             "    pip install -r app/requirements.txt")

warnings.filterwarnings("ignore", category=DeprecationWarning)   # connector deprecation notice is harmless
DB_NAME = os.environ.get("PAYROLL_DB", "payroll_db")


# --------------------------------------------------------------------------- helpers
def show_table(columns, rows):
    """Print rows as an aligned text table."""
    if not rows:
        print("  (no rows)")
        return
    data = [[("" if v is None else str(v)) for v in row] for row in rows]
    widths = [max(len(str(c)), *(len(r[i]) for r in data)) for i, c in enumerate(columns)]
    line = "+-" + "-+-".join("-" * w for w in widths) + "-+"
    print(line)
    print("| " + " | ".join(str(c).ljust(w) for c, w in zip(columns, widths)) + " |")
    print(line)
    for r in data:
        print("| " + " | ".join(r[i].ljust(widths[i]) for i in range(len(columns))) + " |")
    print(line)
    print(f"  {len(rows)} row(s)")


def query(conn, sql, params=None):
    cur = conn.cursor()
    cur.execute(sql, params or ())
    cols = [c[0] for c in cur.description] if cur.description else []
    rows = cur.fetchall() if cur.description else []
    cur.close()
    show_table(cols, rows)


def call(conn, proc, args=()):
    """Call a stored procedure, print every result set it returns, commit."""
    cur = conn.cursor()
    try:
        cur.callproc(proc, args)
        for result in cur.stored_results():
            show_table(result.column_names, result.fetchall())
        conn.commit()
    except Error:
        conn.rollback()
        raise
    finally:
        cur.close()


def guarded(fn):
    """Show database errors (trigger / constraint / privilege) in plain words."""
    def wrapper(conn, *a, **kw):
        try:
            return fn(conn, *a, **kw)
        except Error as exc:
            print(f"\n  [DATABASE REJECTED THE REQUEST]  error {exc.errno}: {exc.msg}\n")
        except ValueError as exc:
            print(f"\n  [INVALID INPUT]  {exc}\n")
    return wrapper


def ask(prompt, default=None):
    text = input(f"{prompt}" + (f" [{default}]" if default is not None else "") + ": ").strip()
    return text if text else (default if default is not None else "")


def ask_int(prompt, default=None):
    raw = ask(prompt, default)
    try:
        return int(raw)
    except ValueError:
        raise ValueError(f"'{raw}' is not a whole number")


def ask_date(prompt, default=None):
    raw = ask(prompt + " (YYYY-MM-DD)", default)
    try:
        return dt.date.fromisoformat(raw)
    except ValueError:
        raise ValueError(f"'{raw}' is not a valid date (use YYYY-MM-DD)")


def ask_money(prompt):
    raw = ask(prompt)
    try:
        return float(raw)
    except ValueError:
        raise ValueError(f"'{raw}' is not a number")


def ask_period():
    today = dt.date.today()
    return ask_int("Year", today.year), ask_int("Month (1-12)", today.month)


def banner(title):
    print("\n" + "=" * 64 + f"\n  {title}\n" + "=" * 64)


# --------------------------------------------------------------------------- login
def login():
    banner("Payroll & Attendance System  -  TechNova Solutions")
    host = ask("MySQL host", "localhost")
    user = ask("Username")
    password = getpass.getpass("Password: ")
    # Connect WITHOUT selecting the database: an employee's privileges come from a role
    # that is not active yet, so MySQL would refuse "USE payroll_db" at connect time.
    conn = mysql.connector.connect(host=host, user=user, password=password, autocommit=False)
    cur = conn.cursor()
    cur.execute("SET ROLE ALL")
    cur.execute(f"USE `{DB_NAME}`")
    cur.execute("SELECT CURRENT_ROLE()")
    role_text = cur.fetchone()[0] or ""
    cur.close()
    if "role_hr_admin" in role_text:
        role = "HR"
    elif "role_employee" in role_text:
        role = "EMPLOYEE"
    else:
        conn.close()
        raise SystemExit("This account has no payroll role - access denied.")
    return conn, user, role


# --------------------------------------------------------------------------- HR / ADMIN
@guarded
def hr_list_employees(conn):
    query(conn, """SELECT e.emp_id, e.emp_code, e.full_name, d.dept_name, e.designation,
                          e.join_date, e.status
                     FROM employee e JOIN department d ON d.dept_id = e.dept_id
                    ORDER BY e.emp_id""")


@guarded
def hr_add_employee(conn):
    print("Add a new employee (employee row + first salary structure, one transaction)")
    code = ask("Employee code (e.g. EMP013)")
    name = ask("Full name")
    email = ask("Email")
    phone = ask("Phone", "")
    query(conn, "SELECT dept_name FROM department ORDER BY dept_name")
    dept = ask("Department (as listed)")
    desig = ask("Designation")
    join = ask_date("Join date")
    basic = ask_money("Basic salary (monthly)")
    hra = ask_money("HRA")
    allow = ask_money("Allowances")
    cur = conn.cursor()
    try:
        res = cur.callproc("sp_add_employee", (code, name, email, phone or None, dept, desig,
                                               join, basic, hra, allow, 0))
        new_id = res[-1]
        conn.commit()
    finally:
        cur.close()
    print(f"\n  Employee created with emp_id = {new_id}")
    if ask("Create a login for this employee now? (y/n)", "y").lower().startswith("y"):
        pwd = getpass.getpass("  Choose an initial password (min 8 chars): ")
        call(conn, "sp_provision_login", (new_id, pwd))
        print(f"  Login 'emp{new_id}' created.")


@guarded
def hr_mark_attendance(conn):
    emp = ask_int("Employee id")
    day = ask_date("Date", dt.date.today().isoformat())
    status = ask("Status (PRESENT/LATE/HALF_DAY/ABSENT/ON_LEAVE)", "PRESENT").upper()
    cin = cout = None
    if status in ("PRESENT", "LATE", "HALF_DAY"):
        cin = ask("Check-in  (HH:MM:SS)", "09:00:00")
        cout = ask("Check-out (HH:MM:SS, blank = none)", "") or None
    cur = conn.cursor()
    try:
        cur.execute("INSERT INTO attendance (emp_id, att_date, check_in, check_out, status) "
                    "VALUES (%s, %s, %s, %s, %s)", (emp, day, cin, cout, status))
        conn.commit()
        cur.execute("SELECT status FROM attendance WHERE emp_id=%s AND att_date=%s", (emp, day))
        print(f"\n  Saved.  Recorded status: {cur.fetchone()[0]}")
    except Error:
        conn.rollback()
        raise
    finally:
        cur.close()


@guarded
def hr_leave_menu(conn):
    print("  1) List leave requests   2) Submit leave request   3) Approve / reject a PENDING request")
    choice = ask("Choice")
    if choice == "1":
        query(conn, """SELECT l.leave_id, e.emp_code, e.full_name, l.leave_type, l.start_date,
                              l.end_date, l.status, l.approved_by
                         FROM leave_request l JOIN employee e ON e.emp_id = l.emp_id
                        ORDER BY l.leave_id""")
    elif choice == "2":
        emp = ask_int("Employee id")
        ltype = ask("Type (CASUAL/SICK/EARNED/UNPAID)", "CASUAL").upper()
        start = ask_date("Start date")
        end = ask_date("End date")
        reason = ask("Reason", "")
        cur = conn.cursor()
        try:
            cur.execute("INSERT INTO leave_request (emp_id, leave_type, start_date, end_date, status, reason) "
                        "VALUES (%s, %s, %s, %s, 'PENDING', %s)", (emp, ltype, start, end, reason or None))
            conn.commit()
            print("\n  Leave request saved with status PENDING.")
        except Error:
            conn.rollback()
            raise
        finally:
            cur.close()
    elif choice == "3":
        leave_id = ask_int("Leave request id")
        approver = ask_int("Your employee id (approver)")
        decision = ask("Decision (APPROVED/REJECTED)", "APPROVED").upper()
        call(conn, "sp_decide_leave", (leave_id, approver, decision))


@guarded
def hr_update_salary(conn):
    emp = ask_int("Employee id")
    basic = ask_money("New basic salary")
    hra = ask_money("New HRA")
    allow = ask_money("New allowances")
    eff = ask_date("Effective from")
    call(conn, "sp_update_salary", (emp, basic, hra, allow, eff))


@guarded
def hr_run_payroll(conn):
    year, month = ask_period()
    if ask(f"Generate payroll for ALL active employees for {year}-{month:02d}? (y/n)", "n").lower().startswith("y"):
        call(conn, "sp_run_monthly_payroll", (year, month))


@guarded
def hr_reports(conn):
    print("  1) Monthly attendance summary   2) Salary slip (one employee)")
    print("  3) Salary register (all)        4) Late-marks report   5) Department payroll cost")
    choice = ask("Choice")
    if choice == "1":
        y, m = ask_period()
        call(conn, "sp_rpt_monthly_attendance", (y, m))
    elif choice == "2":
        emp = ask_int("Employee id")
        y, m = ask_period()
        call(conn, "sp_rpt_salary_slip", (emp, y, m))
    elif choice == "3":
        y, m = ask_period()
        call(conn, "sp_rpt_salary_slip", (None, y, m))
    elif choice == "4":
        y, m = ask_period()
        call(conn, "sp_rpt_late_marks", (y, m, ask_int("Minimum late marks", 1)))
    elif choice == "5":
        query(conn, """SELECT d.dept_name, p.pay_year, p.pay_month, COUNT(*) AS employees_paid,
                              SUM(p.gross_earned) AS gross_cost, SUM(p.tax_deduction) AS tax_withheld,
                              SUM(p.net_pay) AS net_paid
                         FROM payroll p JOIN employee e ON e.emp_id = p.emp_id
                         JOIN department d ON d.dept_id = e.dept_id
                        GROUP BY d.dept_name, p.pay_year, p.pay_month
                        ORDER BY p.pay_year, p.pay_month, d.dept_name""")


@guarded
def hr_audit(conn):
    query(conn, "SELECT log_id, table_name, action, record_id, details, changed_by, changed_at "
                "FROM audit_log ORDER BY log_id DESC LIMIT 20")


def hr_menu(conn, user):
    actions = {
        "1": ("List employees", hr_list_employees),
        "2": ("Add employee", hr_add_employee),
        "3": ("Mark attendance", hr_mark_attendance),
        "4": ("Leave requests", hr_leave_menu),
        "5": ("Update salary structure", hr_update_salary),
        "6": ("Run monthly payroll", hr_run_payroll),
        "7": ("Reports", hr_reports),
        "8": ("Audit log (last 20)", hr_audit),
    }
    while True:
        banner(f"HR / ADMIN MENU   (logged in as {user})")
        for k, (label, _) in actions.items():
            print(f"  {k}) {label}")
        print("  0) Logout")
        choice = ask("Choice")
        if choice == "0":
            return
        if choice in actions:
            actions[choice][1](conn)
        else:
            print("  Unknown option.")


# --------------------------------------------------------------------------- EMPLOYEE
@guarded
def emp_profile(conn):
    query(conn, "SELECT * FROM v_my_profile")


@guarded
def emp_attendance(conn):
    y, m = ask_period()
    first = dt.date(y, m, 1)
    last = (dt.date(y + (m == 12), m % 12 + 1, 1) - dt.timedelta(days=1))
    query(conn, "SELECT att_date, check_in, check_out, status FROM v_my_attendance "
                "WHERE att_date BETWEEN %s AND %s ORDER BY att_date", (first, last))
    query(conn, "SELECT status, COUNT(*) AS days FROM v_my_attendance "
                "WHERE att_date BETWEEN %s AND %s GROUP BY status", (first, last))


@guarded
def emp_leaves(conn):
    query(conn, "SELECT leave_type, start_date, end_date, status, reason FROM v_my_leaves "
                "ORDER BY start_date DESC")


@guarded
def emp_salary(conn):
    query(conn, "SELECT pay_period, basic_salary, hra, allowances, paid_days, unpaid_days, "
                "gross_earned, pf_deduction, tax_deduction, net_pay FROM v_my_payroll "
                "ORDER BY pay_period DESC")


def employee_menu(conn, user):
    actions = {
        "1": ("My profile", emp_profile),
        "2": ("My attendance for a month", emp_attendance),
        "3": ("My leave requests", emp_leaves),
        "4": ("My salary slips", emp_salary),
    }
    while True:
        banner(f"EMPLOYEE MENU   (logged in as {user})  -  read-only, own records")
        for k, (label, _) in actions.items():
            print(f"  {k}) {label}")
        print("  0) Logout")
        choice = ask("Choice")
        if choice == "0":
            return
        if choice in actions:
            actions[choice][1](conn)
        else:
            print("  Unknown option.")


# --------------------------------------------------------------------------- main
def main():
    try:
        conn, user, role = login()
    except Error as exc:
        sys.exit(f"Login failed: {exc.msg}")
    try:
        if role == "HR":
            hr_menu(conn, user)
        else:
            employee_menu(conn, user)
    except (KeyboardInterrupt, EOFError):
        print()
    finally:
        conn.close()
        print("Logged out.")


if __name__ == "__main__":
    main()
