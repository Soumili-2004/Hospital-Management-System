-- =====================================================================
-- Hospital Management System  |  01_schema.sql
-- Database : MySQL 8.0+
-- Purpose  : Creates the database, all tables, constraints and indexes.
-- Run order: 01 -> 02 -> 03 -> 04 -> 05 -> 06 -> 07
-- =====================================================================

DROP DATABASE IF EXISTS hospital_db;
CREATE DATABASE hospital_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE hospital_db;

-- ---------------------------------------------------------------------
-- 1. DEPARTMENT  (head_doctor_id FK is added after DOCTOR exists,
--    because department <-> doctor reference each other)
-- ---------------------------------------------------------------------
CREATE TABLE department (
    department_id   INT AUTO_INCREMENT PRIMARY KEY,
    name            VARCHAR(80)  NOT NULL UNIQUE,
    floor           TINYINT      NOT NULL DEFAULT 1,
    head_doctor_id  INT          NULL,
    CONSTRAINT chk_dept_floor CHECK (floor BETWEEN 0 AND 20)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 2. DOCTOR
-- ---------------------------------------------------------------------
CREATE TABLE doctor (
    doctor_id        INT AUTO_INCREMENT PRIMARY KEY,
    name             VARCHAR(100)  NOT NULL,
    specialization   VARCHAR(80)   NOT NULL,
    department_id    INT           NOT NULL,
    phone            VARCHAR(20)   NOT NULL,
    email            VARCHAR(120)  NOT NULL UNIQUE,
    hire_date        DATE          NOT NULL,
    consultation_fee DECIMAL(10,2) NOT NULL,
    CONSTRAINT chk_doctor_fee CHECK (consultation_fee > 0),
    CONSTRAINT fk_doctor_dept FOREIGN KEY (department_id)
        REFERENCES department(department_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

ALTER TABLE department
    ADD CONSTRAINT fk_dept_head FOREIGN KEY (head_doctor_id)
        REFERENCES doctor(doctor_id)
        ON UPDATE CASCADE ON DELETE SET NULL;

-- ---------------------------------------------------------------------
-- 3. PATIENT
-- ---------------------------------------------------------------------
CREATE TABLE patient (
    patient_id     INT AUTO_INCREMENT PRIMARY KEY,
    name           VARCHAR(100) NOT NULL,
    gender         ENUM('Male','Female','Other') NOT NULL,
    date_of_birth  DATE         NOT NULL,
    blood_group    ENUM('A+','A-','B+','B-','AB+','AB-','O+','O-') NULL,
    phone          VARCHAR(20)  NOT NULL,
    email          VARCHAR(120) NULL,
    address        VARCHAR(255) NULL,
    registered_on  DATE         NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT chk_patient_dob CHECK (date_of_birth <= '2100-01-01')
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 4. APPOINTMENT
-- ---------------------------------------------------------------------
CREATE TABLE appointment (
    appointment_id       INT AUTO_INCREMENT PRIMARY KEY,
    patient_id           INT      NOT NULL,
    doctor_id            INT      NOT NULL,
    appointment_datetime DATETIME NOT NULL,
    status               ENUM('Scheduled','Completed','Cancelled','No-Show')
                         NOT NULL DEFAULT 'Scheduled',
    reason               VARCHAR(255) NULL,
    CONSTRAINT fk_appt_patient FOREIGN KEY (patient_id)
        REFERENCES patient(patient_id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_appt_doctor  FOREIGN KEY (doctor_id)
        REFERENCES doctor(doctor_id)   ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 5. ROOM
-- ---------------------------------------------------------------------
CREATE TABLE room (
    room_id      INT AUTO_INCREMENT PRIMARY KEY,
    room_number  VARCHAR(10)   NOT NULL UNIQUE,
    room_type    ENUM('General','Private','ICU') NOT NULL,
    daily_rate   DECIMAL(10,2) NOT NULL,
    is_occupied  BOOLEAN       NOT NULL DEFAULT FALSE,
    CONSTRAINT chk_room_rate CHECK (daily_rate > 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 6. ADMISSION
-- ---------------------------------------------------------------------
CREATE TABLE admission (
    admission_id  INT AUTO_INCREMENT PRIMARY KEY,
    patient_id    INT      NOT NULL,
    room_id       INT      NOT NULL,
    admitted_on   DATE     NOT NULL,
    discharged_on DATE     NULL,
    diagnosis     VARCHAR(150) NOT NULL,
    CONSTRAINT chk_adm_dates CHECK (discharged_on IS NULL OR discharged_on >= admitted_on),
    CONSTRAINT fk_adm_patient FOREIGN KEY (patient_id)
        REFERENCES patient(patient_id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_adm_room    FOREIGN KEY (room_id)
        REFERENCES room(room_id)       ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 7. MEDICINE
-- ---------------------------------------------------------------------
CREATE TABLE medicine (
    medicine_id    INT AUTO_INCREMENT PRIMARY KEY,
    name           VARCHAR(100)  NOT NULL UNIQUE,
    manufacturer   VARCHAR(100)  NOT NULL,
    unit_price     DECIMAL(10,2) NOT NULL,
    stock_quantity INT           NOT NULL DEFAULT 0,
    expiry_date    DATE          NOT NULL,
    CONSTRAINT chk_med_price CHECK (unit_price > 0),
    CONSTRAINT chk_med_stock CHECK (stock_quantity >= 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 8. PRESCRIPTION + PRESCRIPTION_ITEM
-- ---------------------------------------------------------------------
CREATE TABLE prescription (
    prescription_id INT AUTO_INCREMENT PRIMARY KEY,
    appointment_id  INT  NOT NULL UNIQUE,         -- one prescription per visit
    issued_on       DATE NOT NULL,
    CONSTRAINT fk_presc_appt FOREIGN KEY (appointment_id)
        REFERENCES appointment(appointment_id) ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE prescription_item (
    prescription_id INT NOT NULL,
    medicine_id     INT NOT NULL,
    dosage          VARCHAR(50) NOT NULL,
    duration_days   SMALLINT    NOT NULL,
    quantity        INT         NOT NULL,
    PRIMARY KEY (prescription_id, medicine_id),   -- composite key
    CONSTRAINT chk_pi_duration CHECK (duration_days > 0),
    CONSTRAINT chk_pi_qty      CHECK (quantity > 0),
    CONSTRAINT fk_pi_presc FOREIGN KEY (prescription_id)
        REFERENCES prescription(prescription_id) ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_pi_med   FOREIGN KEY (medicine_id)
        REFERENCES medicine(medicine_id)         ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 9. LAB_TEST + LAB_ORDER
-- ---------------------------------------------------------------------
CREATE TABLE lab_test (
    test_id INT AUTO_INCREMENT PRIMARY KEY,
    name    VARCHAR(100)  NOT NULL UNIQUE,
    price   DECIMAL(10,2) NOT NULL,
    CONSTRAINT chk_test_price CHECK (price > 0)
) ENGINE=InnoDB;

CREATE TABLE lab_order (
    lab_order_id        INT AUTO_INCREMENT PRIMARY KEY,
    patient_id          INT  NOT NULL,
    test_id             INT  NOT NULL,
    ordered_by_doctor_id INT NOT NULL,
    ordered_on          DATE NOT NULL,
    result              VARCHAR(255) NULL,
    status              ENUM('Ordered','In Progress','Completed') NOT NULL DEFAULT 'Ordered',
    CONSTRAINT fk_lo_patient FOREIGN KEY (patient_id)
        REFERENCES patient(patient_id)   ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_lo_test    FOREIGN KEY (test_id)
        REFERENCES lab_test(test_id)     ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_lo_doctor  FOREIGN KEY (ordered_by_doctor_id)
        REFERENCES doctor(doctor_id)     ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 10. BILL + PAYMENT
-- ---------------------------------------------------------------------
CREATE TABLE bill (
    bill_id        INT AUTO_INCREMENT PRIMARY KEY,
    patient_id     INT NOT NULL,
    appointment_id INT NULL,
    admission_id   INT NULL,
    total_amount   DECIMAL(12,2) NOT NULL,
    status         ENUM('Pending','Partial','Paid') NOT NULL DEFAULT 'Pending',
    issued_on      DATE NOT NULL,
    CONSTRAINT chk_bill_total CHECK (total_amount >= 0),
    CONSTRAINT fk_bill_patient FOREIGN KEY (patient_id)
        REFERENCES patient(patient_id)         ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_bill_appt    FOREIGN KEY (appointment_id)
        REFERENCES appointment(appointment_id) ON UPDATE CASCADE ON DELETE SET NULL,
    CONSTRAINT fk_bill_adm     FOREIGN KEY (admission_id)
        REFERENCES admission(admission_id)     ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE payment (
    payment_id INT AUTO_INCREMENT PRIMARY KEY,
    bill_id    INT NOT NULL,
    amount     DECIMAL(12,2) NOT NULL,
    method     ENUM('Cash','Card','UPI','Insurance','Net Banking') NOT NULL,
    paid_on    DATE NOT NULL,
    CONSTRAINT chk_pay_amount CHECK (amount > 0),
    CONSTRAINT fk_pay_bill FOREIGN KEY (bill_id)
        REFERENCES bill(bill_id) ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 11. AUDIT_LOG  (filled by triggers; no FKs on purpose so history
--     survives even if the audited row is deleted)
-- ---------------------------------------------------------------------
CREATE TABLE audit_log (
    audit_id   BIGINT AUTO_INCREMENT PRIMARY KEY,
    table_name VARCHAR(50) NOT NULL,
    action     ENUM('INSERT','UPDATE','DELETE') NOT NULL,
    record_id  INT NOT NULL,
    old_value  TEXT NULL,
    new_value  TEXT NULL,
    changed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- INDEXES (FK columns are auto-indexed by InnoDB; these cover query patterns)
-- ---------------------------------------------------------------------
-- Doctor calendar lookups and double-booking checks
CREATE INDEX idx_appt_doctor_dt   ON appointment (doctor_id, appointment_datetime);
-- Patient visit history, newest first
CREATE INDEX idx_appt_patient_dt  ON appointment (patient_id, appointment_datetime);
-- Filter appointments by status (no-show / cancellation reports)
CREATE INDEX idx_appt_status      ON appointment (status);
-- Front-desk search by phone number
CREATE INDEX idx_patient_phone    ON patient (phone);
-- Patient search by name
CREATE INDEX idx_patient_name     ON patient (name);
-- Find currently admitted patients (discharged_on IS NULL)
CREATE INDEX idx_adm_discharge    ON admission (discharged_on);
-- Revenue and aging reports by issue date
CREATE INDEX idx_bill_issued      ON bill (issued_on, status);
-- Payments timeline per bill
CREATE INDEX idx_payment_bill_dt  ON payment (bill_id, paid_on);
-- Pharmacy stock/expiry alerts
CREATE INDEX idx_med_expiry       ON medicine (expiry_date);
-- Audit trail lookups by table and record
CREATE INDEX idx_audit_lookup     ON audit_log (table_name, record_id);
