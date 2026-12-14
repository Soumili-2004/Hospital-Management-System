-- =====================================================================
-- Hospital Management System  |  07_security_and_admin.sql
-- Database : MySQL 8.0+
-- Purpose  : Implements Role-Based Access Control (RBAC) with least-
--            privilege GRANTs, maps sample user accounts to roles, and
--            documents production backup & restore commands.
-- Note     : Must be executed as a privileged DBA account (e.g. root).
-- =====================================================================
USE hospital_db;

-- =====================================================================
-- 1. CREATE ROLES (MySQL 8.0 native role support)
-- =====================================================================
CREATE ROLE IF NOT EXISTS
    'receptionist',
    'doctor_role',
    'billing_clerk',
    'hospital_admin';


-- =====================================================================
-- 2. LEAST-PRIVILEGE GRANTS PER ROLE
-- =====================================================================

-- ---------------------------------------------------------------------
-- Role 1: receptionist
-- Duties: Register/update patients, manage appointment slots, check
--         doctor schedules and room occupancy. No access to billing
--         mutations, prescriptions, or audit_log.
-- ---------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE ON hospital_db.patient     TO 'receptionist';
GRANT SELECT, INSERT, UPDATE ON hospital_db.appointment TO 'receptionist';
GRANT SELECT                 ON hospital_db.department  TO 'receptionist';
GRANT SELECT                 ON hospital_db.doctor      TO 'receptionist';
GRANT SELECT                 ON hospital_db.room        TO 'receptionist';
GRANT SELECT                 ON hospital_db.admission   TO 'receptionist';

GRANT SELECT ON hospital_db.v_doctor_schedule_today TO 'receptionist';
GRANT SELECT ON hospital_db.v_doctor_schedule_week  TO 'receptionist';
GRANT SELECT ON hospital_db.v_current_inpatients    TO 'receptionist';
GRANT SELECT ON hospital_db.v_patient_summary       TO 'receptionist';

GRANT EXECUTE ON PROCEDURE hospital_db.book_appointment TO 'receptionist';
GRANT EXECUTE ON PROCEDURE hospital_db.admit_patient    TO 'receptionist';
GRANT EXECUTE ON FUNCTION  hospital_db.calculate_age    TO 'receptionist';


-- ---------------------------------------------------------------------
-- Role 2: doctor_role
-- Duties: View patient profiles, schedules, and inpatients; write
--         prescriptions; order lab tests and enter results; update
--         visit status/reason only (column-level UPDATE).
-- ---------------------------------------------------------------------
GRANT SELECT ON hospital_db.patient    TO 'doctor_role';
GRANT SELECT ON hospital_db.department TO 'doctor_role';
GRANT SELECT ON hospital_db.doctor     TO 'doctor_role';
GRANT SELECT ON hospital_db.appointment TO 'doctor_role';
GRANT SELECT ON hospital_db.room       TO 'doctor_role';
GRANT SELECT ON hospital_db.admission  TO 'doctor_role';
GRANT SELECT ON hospital_db.medicine   TO 'doctor_role';
GRANT SELECT ON hospital_db.lab_test   TO 'doctor_role';

GRANT UPDATE (status, reason) ON hospital_db.appointment TO 'doctor_role';
GRANT SELECT, INSERT, UPDATE  ON hospital_db.prescription      TO 'doctor_role';
GRANT SELECT, INSERT, UPDATE  ON hospital_db.prescription_item TO 'doctor_role';
GRANT SELECT, INSERT, UPDATE  ON hospital_db.lab_order         TO 'doctor_role';

GRANT SELECT ON hospital_db.v_doctor_schedule_today TO 'doctor_role';
GRANT SELECT ON hospital_db.v_doctor_schedule_week  TO 'doctor_role';
GRANT SELECT ON hospital_db.v_current_inpatients    TO 'doctor_role';
GRANT SELECT ON hospital_db.v_medicine_alerts       TO 'doctor_role';
GRANT SELECT ON hospital_db.v_patient_summary       TO 'doctor_role';

GRANT EXECUTE ON FUNCTION hospital_db.calculate_age TO 'doctor_role';


-- ---------------------------------------------------------------------
-- Role 3: billing_clerk
-- Duties: Discharge billing, viewing outstanding balances, and
--         recording payments. Payment rows are append-only (no UPDATE
--         or DELETE) to preserve financial integrity.
-- ---------------------------------------------------------------------
GRANT SELECT ON hospital_db.patient    TO 'billing_clerk';
GRANT SELECT ON hospital_db.department TO 'billing_clerk';
GRANT SELECT ON hospital_db.doctor     TO 'billing_clerk';
GRANT SELECT ON hospital_db.appointment TO 'billing_clerk';
GRANT SELECT ON hospital_db.admission  TO 'billing_clerk';
GRANT SELECT ON hospital_db.room       TO 'billing_clerk';

GRANT SELECT, INSERT, UPDATE ON hospital_db.bill    TO 'billing_clerk';
GRANT SELECT, INSERT         ON hospital_db.payment TO 'billing_clerk';

GRANT SELECT ON hospital_db.v_outstanding_bills   TO 'billing_clerk';
GRANT SELECT ON hospital_db.v_patient_outstanding TO 'billing_clerk';
GRANT SELECT ON hospital_db.v_department_revenue  TO 'billing_clerk';
GRANT SELECT ON hospital_db.v_current_inpatients  TO 'billing_clerk';

GRANT EXECUTE ON PROCEDURE hospital_db.discharge_patient           TO 'billing_clerk';
GRANT EXECUTE ON PROCEDURE hospital_db.record_payment              TO 'billing_clerk';
GRANT EXECUTE ON FUNCTION  hospital_db.patient_outstanding_balance TO 'billing_clerk';


-- ---------------------------------------------------------------------
-- Role 4: hospital_admin
-- Duties: Full schema, data, routine, and audit oversight scoped strictly
--         to hospital_db (no global server privileges).
-- ---------------------------------------------------------------------
GRANT ALL PRIVILEGES ON hospital_db.* TO 'hospital_admin' WITH GRANT OPTION;


-- =====================================================================
-- 3. CREATE SAMPLE USERS & ASSIGN DEFAULT ROLES
--    (Replace demo passwords with a secrets manager in production)
-- =====================================================================
CREATE USER IF NOT EXISTS 'frontdesk_user'@'localhost' IDENTIFIED BY 'HMS_FrontDesk!2026';
CREATE USER IF NOT EXISTS 'dr_sandeep'@'localhost'     IDENTIFIED BY 'HMS_Doctor!2026';
CREATE USER IF NOT EXISTS 'billing_user'@'localhost'   IDENTIFIED BY 'HMS_Billing!2026';
CREATE USER IF NOT EXISTS 'hms_admin'@'localhost'      IDENTIFIED BY 'HMS_Admin!2026';

GRANT 'receptionist'   TO 'frontdesk_user'@'localhost';
GRANT 'doctor_role'    TO 'dr_sandeep'@'localhost';
GRANT 'billing_clerk'  TO 'billing_user'@'localhost';
GRANT 'hospital_admin' TO 'hms_admin'@'localhost';

-- Activate assigned roles automatically on connection
SET DEFAULT ROLE ALL TO
    'frontdesk_user'@'localhost',
    'dr_sandeep'@'localhost',
    'billing_user'@'localhost',
    'hms_admin'@'localhost';


-- =====================================================================
-- 4. VERIFY GRANTS (quick sanity check output)
-- =====================================================================
SHOW GRANTS FOR 'receptionist';
SHOW GRANTS FOR 'doctor_role';
SHOW GRANTS FOR 'billing_clerk';


-- =====================================================================
-- 5. BACKUP & RESTORE REFERENCE COMMANDS (run in OS shell, not SQL)
-- =====================================================================
/*
-- A. Consistent full logical backup (includes views, routines, triggers)
--    --single-transaction uses InnoDB MVCC snapshot without locking reads.
mysqldump -u root -p ^
    --databases hospital_db ^
    --single-transaction ^
    --routines ^
    --triggers ^
    --events ^
    --set-gtid-purged=OFF ^
    > hospital_db_backup_20261214.sql

-- B. Compressed backup on Linux/macOS:
mysqldump -u root -p --databases hospital_db --single-transaction --routines --triggers | gzip > hospital_db_backup.sql.gz

-- C. Restore from plain .sql dump onto a MySQL 8.0 server:
mysql -u root -p < hospital_db_backup_20261214.sql

-- D. Restore from compressed dump on Linux/macOS:
gunzip < hospital_db_backup.sql.gz | mysql -u root -p

-- E. Point-in-Time Recovery (PITR) using binary logs (if enabled):
--    Restore the last full backup, then replay binlogs up to the exact
--    timestamp before an accidental DELETE/DROP:
mysqlbinlog --stop-datetime="2026-12-14 14:30:00" /var/lib/mysql/binlog.000012 | mysql -u root -p hospital_db
*/
