-- =====================================================================
-- PHASE 1 / PHASE 2 (DDL)  -  Payroll & Attendance System
-- Target : MySQL 8.0.19+ (InnoDB)      Run as : a privileged user (root)
-- Note   : This is the Phase 1 relational schema, implemented as DDL.
--          It is used UNCHANGED by Phases 2-5.
-- =====================================================================
DROP DATABASE IF EXISTS payroll_db;
CREATE DATABASE payroll_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE payroll_db;

-- ---------------------------------------------------------------------
-- DEPARTMENT : lookup entity (removes the transitive dependency
--              emp_id -> dept_id -> dept_name  => 3NF)
-- ---------------------------------------------------------------------
CREATE TABLE department (
    dept_id    INT UNSIGNED NOT NULL AUTO_INCREMENT,
    dept_name  VARCHAR(60)  NOT NULL,
    CONSTRAINT pk_department PRIMARY KEY (dept_id),
    CONSTRAINT uq_department_name UNIQUE (dept_name)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- EMPLOYEE
-- ---------------------------------------------------------------------
CREATE TABLE employee (
    emp_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    emp_code     VARCHAR(12)  NOT NULL,
    full_name    VARCHAR(100) NOT NULL,
    email        VARCHAR(120) NOT NULL,
    phone        VARCHAR(15)  NULL,
    dept_id      INT UNSIGNED NOT NULL,
    designation  VARCHAR(60)  NOT NULL,
    join_date    DATE         NOT NULL,
    status       ENUM('ACTIVE','INACTIVE') NOT NULL DEFAULT 'ACTIVE',
    CONSTRAINT pk_employee PRIMARY KEY (emp_id),
    CONSTRAINT uq_employee_code  UNIQUE (emp_code),
    CONSTRAINT uq_employee_email UNIQUE (email),
    CONSTRAINT fk_employee_dept FOREIGN KEY (dept_id) REFERENCES department (dept_id),
    CONSTRAINT chk_employee_email CHECK (email LIKE '_%@_%.__%')
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- SALARY : salary STRUCTURE history (one row per revision).
--          effective_to IS NULL  => the current structure.
-- ---------------------------------------------------------------------
CREATE TABLE salary (
    salary_id       INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    emp_id          INT UNSIGNED  NOT NULL,
    basic_salary    DECIMAL(10,2) NOT NULL,
    hra             DECIMAL(10,2) NOT NULL DEFAULT 0,
    allowances      DECIMAL(10,2) NOT NULL DEFAULT 0,
    effective_from  DATE          NOT NULL,
    effective_to    DATE          NULL,
    CONSTRAINT pk_salary PRIMARY KEY (salary_id),
    CONSTRAINT uq_salary_emp_from UNIQUE (emp_id, effective_from),
    CONSTRAINT uq_salary_id_emp   UNIQUE (salary_id, emp_id),   -- target of payroll's composite FK
    CONSTRAINT fk_salary_emp FOREIGN KEY (emp_id) REFERENCES employee (emp_id),
    CONSTRAINT chk_salary_basic  CHECK (basic_salary > 0),
    CONSTRAINT chk_salary_hra    CHECK (hra >= 0),
    CONSTRAINT chk_salary_allow  CHECK (allowances >= 0),
    CONSTRAINT chk_salary_dates  CHECK (effective_to IS NULL OR effective_to >= effective_from)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- ATTENDANCE : one row per employee per working day.
-- ---------------------------------------------------------------------
CREATE TABLE attendance (
    att_id     BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    emp_id     INT UNSIGNED    NOT NULL,
    att_date   DATE            NOT NULL,
    check_in   TIME            NULL,
    check_out  TIME            NULL,
    status     ENUM('PRESENT','LATE','HALF_DAY','ABSENT','ON_LEAVE') NOT NULL,
    CONSTRAINT pk_attendance PRIMARY KEY (att_id),
    CONSTRAINT uq_attendance_emp_date UNIQUE (emp_id, att_date),   -- no duplicate entries
    CONSTRAINT fk_attendance_emp FOREIGN KEY (emp_id) REFERENCES employee (emp_id),
    CONSTRAINT chk_attendance_times CHECK (check_in IS NULL OR check_out IS NULL OR check_out > check_in)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- LEAVE_REQUEST
-- ---------------------------------------------------------------------
CREATE TABLE leave_request (
    leave_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
    emp_id       INT UNSIGNED NOT NULL,
    leave_type   ENUM('CASUAL','SICK','EARNED','UNPAID') NOT NULL,
    start_date   DATE NOT NULL,
    end_date     DATE NOT NULL,
    status       ENUM('PENDING','APPROVED','REJECTED') NOT NULL DEFAULT 'PENDING',
    reason       VARCHAR(255) NULL,
    applied_on   DATE NOT NULL DEFAULT (CURDATE()),
    approved_by  INT UNSIGNED NULL,
    CONSTRAINT pk_leave PRIMARY KEY (leave_id),
    CONSTRAINT fk_leave_emp      FOREIGN KEY (emp_id)      REFERENCES employee (emp_id),
    CONSTRAINT fk_leave_approver FOREIGN KEY (approved_by) REFERENCES employee (emp_id),
    CONSTRAINT chk_leave_dates CHECK (end_date >= start_date)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- PAYROLL : one frozen payslip snapshot per employee per month.
--   (salary_id, emp_id) is a composite FK so a payslip can never point
--   at another employee's salary structure.
-- ---------------------------------------------------------------------
CREATE TABLE payroll (
    payroll_id    INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    emp_id        INT UNSIGNED  NOT NULL,
    salary_id     INT UNSIGNED  NOT NULL,
    pay_year      SMALLINT      NOT NULL,
    pay_month     TINYINT       NOT NULL,
    working_days  TINYINT UNSIGNED NOT NULL,
    paid_days     DECIMAL(4,1)  NOT NULL,
    unpaid_days   DECIMAL(4,1)  NOT NULL,
    gross_earned  DECIMAL(12,2) NOT NULL,
    pf_deduction  DECIMAL(12,2) NOT NULL,
    tax_deduction DECIMAL(12,2) NOT NULL,
    net_pay       DECIMAL(12,2) NOT NULL,
    generated_on  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_payroll PRIMARY KEY (payroll_id),
    CONSTRAINT uq_payroll_period UNIQUE (emp_id, pay_year, pay_month),
    CONSTRAINT fk_payroll_salary FOREIGN KEY (salary_id, emp_id) REFERENCES salary (salary_id, emp_id),
    CONSTRAINT fk_payroll_emp    FOREIGN KEY (emp_id) REFERENCES employee (emp_id),
    CONSTRAINT chk_payroll_month CHECK (pay_month BETWEEN 1 AND 12),
    CONSTRAINT chk_payroll_days  CHECK (paid_days >= 0 AND unpaid_days >= 0),
    CONSTRAINT chk_payroll_money CHECK (gross_earned >= 0 AND pf_deduction >= 0 AND tax_deduction >= 0 AND net_pay >= 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- Support tables (security + audit)
-- ---------------------------------------------------------------------
-- maps a MySQL login (e.g. 'emp3') to the employee it belongs to; used by
-- the "own records only" views in Phase 4
CREATE TABLE db_user_map (
    emp_id   INT UNSIGNED NOT NULL,
    db_user  VARCHAR(32)  NOT NULL,
    CONSTRAINT pk_db_user_map PRIMARY KEY (emp_id),
    CONSTRAINT uq_db_user UNIQUE (db_user),
    CONSTRAINT fk_db_user_emp FOREIGN KEY (emp_id) REFERENCES employee (emp_id)
) ENGINE=InnoDB;

CREATE TABLE audit_log (
    log_id      BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    table_name  VARCHAR(40)  NOT NULL,
    action      VARCHAR(10)  NOT NULL,
    record_id   BIGINT UNSIGNED NOT NULL,
    details     VARCHAR(500) NULL,
    changed_by  VARCHAR(100) NOT NULL,
    changed_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_audit_log PRIMARY KEY (log_id)
) ENGINE=InnoDB;
