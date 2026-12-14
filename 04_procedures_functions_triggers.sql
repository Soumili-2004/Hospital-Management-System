-- =====================================================================
-- Hospital Management System  |  04_procedures_functions_triggers.sql
-- Purpose : Business logic inside the database: transactional stored
--           procedures, helper functions and data-integrity triggers.
-- Note    : Run as a user allowed to create triggers (e.g. root).
-- =====================================================================
USE hospital_db;

DROP PROCEDURE IF EXISTS book_appointment;
DROP PROCEDURE IF EXISTS admit_patient;
DROP PROCEDURE IF EXISTS discharge_patient;
DROP PROCEDURE IF EXISTS record_payment;
DROP FUNCTION  IF EXISTS calculate_age;
DROP FUNCTION  IF EXISTS patient_outstanding_balance;
DROP TRIGGER   IF EXISTS trg_appointment_bi_no_double_booking;
DROP TRIGGER   IF EXISTS trg_appointment_bu_no_double_booking;
DROP TRIGGER   IF EXISTS trg_prescription_item_bi_check_stock;
DROP TRIGGER   IF EXISTS trg_prescription_item_bu_check_stock;
DROP TRIGGER   IF EXISTS trg_prescription_item_ai_reduce_stock;
DROP TRIGGER   IF EXISTS trg_prescription_item_au_adjust_stock;
DROP TRIGGER   IF EXISTS trg_prescription_item_ad_restore_stock;
DROP TRIGGER   IF EXISTS trg_admission_bi_room_free;
DROP TRIGGER   IF EXISTS trg_bill_au_audit;
DROP TRIGGER   IF EXISTS trg_patient_au_audit;
DROP TRIGGER   IF EXISTS trg_patient_ad_audit;

DELIMITER $$

-- =====================================================================
-- FUNCTIONS
-- =====================================================================

-- Age in completed years for a given date of birth
CREATE FUNCTION calculate_age(p_dob DATE)
RETURNS INT
NO SQL
BEGIN
    RETURN TIMESTAMPDIFF(YEAR, p_dob, CURDATE());
END$$

-- Total amount a patient still owes across all bills
CREATE FUNCTION patient_outstanding_balance(p_patient_id INT)
RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
    DECLARE v_billed DECIMAL(12,2);
    DECLARE v_paid   DECIMAL(12,2);

    SELECT COALESCE(SUM(total_amount), 0) INTO v_billed
    FROM bill WHERE patient_id = p_patient_id;

    SELECT COALESCE(SUM(py.amount), 0) INTO v_paid
    FROM payment py JOIN bill b ON b.bill_id = py.bill_id
    WHERE b.patient_id = p_patient_id;

    RETURN v_billed - v_paid;
END$$

-- =====================================================================
-- STORED PROCEDURES
-- All procedures: validate -> do work in ONE transaction -> ROLLBACK and
-- return a clear message on any failure (never leaves half-done data).
-- =====================================================================

-- ---------------------------------------------------------------------
-- book_appointment: books a slot, refusing double-bookings
--   Usage: CALL book_appointment(5, 3, '2027-01-20 10:20:00', 'Checkup', @id, @msg);
--          SELECT @id, @msg;
-- ---------------------------------------------------------------------
CREATE PROCEDURE book_appointment(
    IN  p_patient_id INT,
    IN  p_doctor_id  INT,
    IN  p_datetime   DATETIME,
    IN  p_reason     VARCHAR(255),
    OUT p_appointment_id INT,
    OUT p_message    VARCHAR(255))
BEGIN
    DECLARE v_msg TEXT;
    DECLARE v_doc INT DEFAULT NULL;
    DECLARE v_cnt INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET p_appointment_id = NULL;
        SET p_message = CONCAT('FAILED: ', v_msg);
    END;

    SET p_appointment_id = NULL;
    START TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM patient WHERE patient_id = p_patient_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Patient does not exist';
    END IF;
    IF p_diagnosis IS NULL OR TRIM(p_diagnosis) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Diagnosis is required';
    END IF;

    -- Lock the doctor's row so two receptionists cannot book the same slot at once
    SELECT doctor_id INTO v_doc FROM doctor WHERE doctor_id = p_doctor_id FOR UPDATE;
    IF v_doc IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Doctor does not exist';
    END IF;

    IF p_datetime IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Appointment datetime is required';
    END IF;
    IF p_datetime < NOW() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot book an appointment in the past';
    END IF;
    IF TIME(p_datetime) < '09:00:00' OR TIME(p_datetime) > '16:40:00'
       OR MINUTE(p_datetime) NOT IN (0,20,40) OR SECOND(p_datetime) <> 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Slots run 09:00-16:40 in 20-minute steps (e.g. 10:20:00)';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM appointment
    WHERE doctor_id = p_doctor_id AND appointment_datetime = p_datetime
      AND status IN ('Scheduled','Completed');
    IF v_cnt > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Doctor already has an appointment in this slot';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM appointment
    WHERE patient_id = p_patient_id AND appointment_datetime = p_datetime
      AND status IN ('Scheduled','Completed');
    IF v_cnt > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Patient already has an appointment at this time';
    END IF;

    INSERT INTO appointment (patient_id, doctor_id, appointment_datetime, status, reason)
    VALUES (p_patient_id, p_doctor_id, p_datetime, 'Scheduled', p_reason);

    SET p_appointment_id = LAST_INSERT_ID();
    COMMIT;
    SET p_message = CONCAT('SUCCESS: appointment #', p_appointment_id, ' booked');
END$$

-- ---------------------------------------------------------------------
-- admit_patient: creates an admission and marks the room occupied
--   Usage: CALL admit_patient(12, 7, 'Pneumonia', @adm, @msg);
-- ---------------------------------------------------------------------
CREATE PROCEDURE admit_patient(
    IN  p_patient_id INT,
    IN  p_room_id    INT,
    IN  p_diagnosis  VARCHAR(150),
    OUT p_admission_id INT,
    OUT p_message    VARCHAR(255))
BEGIN
    DECLARE v_msg  TEXT;
    DECLARE v_occ  BOOLEAN DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET p_admission_id = NULL;
        SET p_message = CONCAT('FAILED: ', v_msg);
    END;

    SET p_admission_id = NULL;
    START TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM patient WHERE patient_id = p_patient_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Patient does not exist';
    END IF;
    IF p_diagnosis IS NULL OR TRIM(p_diagnosis) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Diagnosis is required';
    END IF;
    IF EXISTS (SELECT 1 FROM admission WHERE patient_id = p_patient_id AND discharged_on IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Patient is already admitted';
    END IF;

    SELECT is_occupied INTO v_occ FROM room WHERE room_id = p_room_id FOR UPDATE;
    IF v_occ IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room does not exist';
    END IF;
    IF v_occ THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already occupied';
    END IF;

    INSERT INTO admission (patient_id, room_id, admitted_on, discharged_on, diagnosis)
    VALUES (p_patient_id, p_room_id, CURDATE(), NULL, p_diagnosis);
    SET p_admission_id = LAST_INSERT_ID();

    UPDATE room SET is_occupied = TRUE WHERE room_id = p_room_id;

    COMMIT;
    SET p_message = CONCAT('SUCCESS: admission #', p_admission_id, ' created');
END$$

-- ---------------------------------------------------------------------
-- discharge_patient: closes the admission, frees the room and generates
--   the bill (room charges = days x daily rate, minimum 1 day, plus any
--   extra treatment charges passed in).
--   Usage: CALL discharge_patient(61, 2500, @bill, @total, @msg);
-- ---------------------------------------------------------------------
CREATE PROCEDURE discharge_patient(
    IN  p_admission_id INT,
    IN  p_extra_charges DECIMAL(12,2),
    OUT p_bill_id  INT,
    OUT p_total    DECIMAL(12,2),
    OUT p_message  VARCHAR(255))
BEGIN
    DECLARE v_msg     TEXT;
    DECLARE v_patient INT;
    DECLARE v_room    INT;
    DECLARE v_admit   DATE;
    DECLARE v_out     DATE;
    DECLARE v_rate    DECIMAL(10,2);
    DECLARE v_days    INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET p_bill_id = NULL; SET p_total = NULL;
        SET p_message = CONCAT('FAILED: ', v_msg);
    END;

    SET p_bill_id = NULL; SET p_total = NULL;
    SET p_extra_charges = COALESCE(p_extra_charges, 0);
    IF p_extra_charges < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Extra charges cannot be negative';
    END IF;

    START TRANSACTION;

    SELECT patient_id, room_id, admitted_on, discharged_on
      INTO v_patient, v_room, v_admit, v_out
      FROM admission WHERE admission_id = p_admission_id FOR UPDATE;

    IF v_patient IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Admission does not exist';
    END IF;
    IF v_out IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Patient is already discharged';
    END IF;

    SELECT daily_rate INTO v_rate FROM room WHERE room_id = v_room FOR UPDATE;
    SET v_days  = GREATEST(DATEDIFF(CURDATE(), v_admit), 1);
    SET p_total = v_days * v_rate + p_extra_charges;

    UPDATE admission SET discharged_on = CURDATE() WHERE admission_id = p_admission_id;
    UPDATE room      SET is_occupied   = FALSE      WHERE room_id      = v_room;

    INSERT INTO bill (patient_id, appointment_id, admission_id, total_amount, status, issued_on)
    VALUES (v_patient, NULL, p_admission_id, p_total, 'Pending', CURDATE());
    SET p_bill_id = LAST_INSERT_ID();

    COMMIT;
    SET p_message = CONCAT('SUCCESS: discharged after ', v_days, ' day(s); bill #', p_bill_id,
                           ' total ', p_total);
END$$

-- ---------------------------------------------------------------------
-- record_payment: adds a payment, blocks overpayment and updates the
--   bill status automatically (Pending -> Partial -> Paid).
--   Usage: CALL record_payment(10, 500.00, 'UPI', @msg);
-- ---------------------------------------------------------------------
CREATE PROCEDURE record_payment(
    IN  p_bill_id INT,
    IN  p_amount  DECIMAL(12,2),
    IN  p_method  VARCHAR(20),
    OUT p_message VARCHAR(255))
BEGIN
    DECLARE v_msg   TEXT;
    DECLARE v_total DECIMAL(12,2) DEFAULT NULL;
    DECLARE v_paid  DECIMAL(12,2);
    DECLARE v_new   DECIMAL(12,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET p_message = CONCAT('FAILED: ', v_msg);
    END;

    START TRANSACTION;

    SELECT total_amount INTO v_total FROM bill WHERE bill_id = p_bill_id FOR UPDATE;
    IF v_total IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bill does not exist';
    END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment amount must be greater than zero';
    END IF;
    IF p_method IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment method is required';
    END IF;

    SELECT COALESCE(SUM(amount), 0) INTO v_paid FROM payment WHERE bill_id = p_bill_id;
    IF v_paid >= v_total THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bill is already fully paid';
    END IF;
    SET v_new = v_paid + p_amount;

    IF v_new > v_total THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Overpayment blocked: amount exceeds the balance due';
    END IF;

    INSERT INTO payment (bill_id, amount, method, paid_on)
    VALUES (p_bill_id, p_amount, p_method, CURDATE());

    UPDATE bill
       SET status = CASE WHEN v_new = v_total THEN 'Paid' ELSE 'Partial' END
     WHERE bill_id = p_bill_id;

    COMMIT;
    SET p_message = CONCAT('SUCCESS: paid ', p_amount, '; balance now ', v_total - v_new);
END$$

-- =====================================================================
-- TRIGGERS
-- =====================================================================

-- Safety net: even a plain INSERT cannot double-book a doctor
CREATE TRIGGER trg_appointment_bi_no_double_booking
BEFORE INSERT ON appointment FOR EACH ROW
BEGIN
    IF NEW.status IN ('Scheduled','Completed') AND EXISTS (
        SELECT 1 FROM appointment
        WHERE doctor_id = NEW.doctor_id
          AND appointment_datetime = NEW.appointment_datetime
          AND status IN ('Scheduled','Completed')) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Doctor already booked for this slot';
    END IF;
END$$

-- Prevent rescheduling or re-activating an appointment into an occupied slot
CREATE TRIGGER trg_appointment_bu_no_double_booking
BEFORE UPDATE ON appointment FOR EACH ROW
BEGIN
    IF NEW.status IN ('Scheduled','Completed') AND EXISTS (
        SELECT 1 FROM appointment
        WHERE doctor_id = NEW.doctor_id
          AND appointment_datetime = NEW.appointment_datetime
          AND status IN ('Scheduled','Completed')
          AND appointment_id <> NEW.appointment_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Doctor already booked for this slot';
    END IF;
END$$

-- Block prescribing medicine that is out of stock or expired
CREATE TRIGGER trg_prescription_item_bi_check_stock
BEFORE INSERT ON prescription_item FOR EACH ROW
BEGIN
    DECLARE v_stock INT;
    DECLARE v_exp   DATE;
    SELECT stock_quantity, expiry_date INTO v_stock, v_exp
      FROM medicine WHERE medicine_id = NEW.medicine_id FOR UPDATE;
    IF v_stock < NEW.quantity THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient medicine stock for this prescription';
    END IF;
    IF v_exp < CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Medicine has expired and cannot be prescribed';
    END IF;
END$$

-- Validate stock when a prescription item's quantity or medicine is updated
CREATE TRIGGER trg_prescription_item_bu_check_stock
BEFORE UPDATE ON prescription_item FOR EACH ROW
BEGIN
    DECLARE v_stock INT;
    DECLARE v_exp   DATE;
    DECLARE v_needed INT;
    SELECT stock_quantity, expiry_date INTO v_stock, v_exp
      FROM medicine WHERE medicine_id = NEW.medicine_id FOR UPDATE;
    SET v_needed = IF(NEW.medicine_id = OLD.medicine_id, NEW.quantity - OLD.quantity, NEW.quantity);
    IF v_needed > 0 AND v_stock < v_needed THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient medicine stock for updated quantity';
    END IF;
    IF v_needed > 0 AND v_exp < CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Medicine has expired and cannot be prescribed';
    END IF;
END$$

-- Reduce stock when an item is prescribed
CREATE TRIGGER trg_prescription_item_ai_reduce_stock
AFTER INSERT ON prescription_item FOR EACH ROW
BEGIN
    UPDATE medicine SET stock_quantity = stock_quantity - NEW.quantity
     WHERE medicine_id = NEW.medicine_id;
END$$

-- Adjust stock when a prescription item's quantity or medicine changes
CREATE TRIGGER trg_prescription_item_au_adjust_stock
AFTER UPDATE ON prescription_item FOR EACH ROW
BEGIN
    IF NEW.medicine_id = OLD.medicine_id THEN
        IF NEW.quantity <> OLD.quantity THEN
            UPDATE medicine SET stock_quantity = stock_quantity - (NEW.quantity - OLD.quantity)
             WHERE medicine_id = NEW.medicine_id;
        END IF;
    ELSE
        UPDATE medicine SET stock_quantity = stock_quantity + OLD.quantity
         WHERE medicine_id = OLD.medicine_id;
        UPDATE medicine SET stock_quantity = stock_quantity - NEW.quantity
         WHERE medicine_id = NEW.medicine_id;
    END IF;
END$$

-- Put stock back if a prescription item is removed
CREATE TRIGGER trg_prescription_item_ad_restore_stock
AFTER DELETE ON prescription_item FOR EACH ROW
BEGIN
    UPDATE medicine SET stock_quantity = stock_quantity + OLD.quantity
     WHERE medicine_id = OLD.medicine_id;
END$$

-- Prevent admitting a patient into an occupied room
CREATE TRIGGER trg_admission_bi_room_free
BEFORE INSERT ON admission FOR EACH ROW
BEGIN
    IF NEW.discharged_on IS NULL AND (
        (SELECT is_occupied FROM room WHERE room_id = NEW.room_id)
        OR EXISTS (SELECT 1 FROM admission WHERE room_id = NEW.room_id AND discharged_on IS NULL)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is occupied; choose another room';
    END IF;
END$$

-- Audit trail: bill changes (amount / status)
CREATE TRIGGER trg_bill_au_audit
AFTER UPDATE ON bill FOR EACH ROW
BEGIN
    IF NOT (OLD.total_amount <=> NEW.total_amount AND OLD.status <=> NEW.status) THEN
        INSERT INTO audit_log (table_name, action, record_id, old_value, new_value)
        VALUES ('bill', 'UPDATE', NEW.bill_id,
                JSON_OBJECT('total_amount', OLD.total_amount, 'status', OLD.status),
                JSON_OBJECT('total_amount', NEW.total_amount, 'status', NEW.status));
    END IF;
END$$

-- Audit trail: patient contact / identity changes
CREATE TRIGGER trg_patient_au_audit
AFTER UPDATE ON patient FOR EACH ROW
BEGIN
    IF NOT (OLD.name <=> NEW.name AND OLD.phone <=> NEW.phone AND OLD.email <=> NEW.email
            AND OLD.address <=> NEW.address AND OLD.blood_group <=> NEW.blood_group) THEN
        INSERT INTO audit_log (table_name, action, record_id, old_value, new_value)
        VALUES ('patient', 'UPDATE', NEW.patient_id,
                JSON_OBJECT('name', OLD.name, 'phone', OLD.phone, 'email', OLD.email,
                            'address', OLD.address, 'blood_group', OLD.blood_group),
                JSON_OBJECT('name', NEW.name, 'phone', NEW.phone, 'email', NEW.email,
                            'address', NEW.address, 'blood_group', NEW.blood_group));
    END IF;
END$$

-- Audit trail: patient deletions
CREATE TRIGGER trg_patient_ad_audit
AFTER DELETE ON patient FOR EACH ROW
BEGIN
    INSERT INTO audit_log (table_name, action, record_id, old_value, new_value)
    VALUES ('patient', 'DELETE', OLD.patient_id,
            JSON_OBJECT('name', OLD.name, 'phone', OLD.phone, 'date_of_birth', OLD.date_of_birth), NULL);
END$$

DELIMITER ;
