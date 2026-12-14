-- =====================================================================
-- Hospital Management System  |  03_views.sql
-- Purpose : Reusable reporting views for front-desk, doctors, billing
--           and pharmacy. Views hide join complexity from end users.
-- =====================================================================
USE hospital_db;

-- ---------------------------------------------------------------------
-- 1. Doctor schedule for TODAY (what a doctor sees when they log in)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_doctor_schedule_today AS
SELECT  d.doctor_id,
        d.name                       AS doctor_name,
        dep.name                     AS department,
        a.appointment_id,
        TIME(a.appointment_datetime) AS appointment_time,
        p.name                       AS patient_name,
        p.phone                      AS patient_phone,
        a.reason,
        a.status
FROM    appointment a
JOIN    doctor      d   ON d.doctor_id      = a.doctor_id
JOIN    department  dep ON dep.department_id = d.department_id
JOIN    patient     p   ON p.patient_id     = a.patient_id
WHERE   DATE(a.appointment_datetime) = CURDATE()
  AND   a.status <> 'Cancelled'
ORDER BY d.name, a.appointment_datetime;

-- ---------------------------------------------------------------------
-- 2. Doctor schedule for the NEXT 7 DAYS (upcoming, still scheduled)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_doctor_schedule_week AS
SELECT  d.doctor_id,
        d.name                   AS doctor_name,
        a.appointment_datetime,
        p.name                   AS patient_name,
        a.reason,
        a.status
FROM    appointment a
JOIN    doctor  d ON d.doctor_id  = a.doctor_id
JOIN    patient p ON p.patient_id = a.patient_id
WHERE   a.appointment_datetime >= NOW()
  AND   a.appointment_datetime <  DATE_ADD(CURDATE(), INTERVAL 7 DAY)
  AND   a.status = 'Scheduled'
ORDER BY d.name, a.appointment_datetime;

-- ---------------------------------------------------------------------
-- 3. Current inpatients with room and days admitted so far
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_current_inpatients AS
SELECT  adm.admission_id,
        p.patient_id,
        p.name                               AS patient_name,
        TIMESTAMPDIFF(YEAR, p.date_of_birth, CURDATE()) AS age,
        r.room_number,
        r.room_type,
        adm.diagnosis,
        adm.admitted_on,
        GREATEST(DATEDIFF(CURDATE(), adm.admitted_on), 1) AS days_admitted,
        GREATEST(DATEDIFF(CURDATE(), adm.admitted_on), 1) * r.daily_rate AS room_charges_so_far
FROM    admission adm
JOIN    patient p ON p.patient_id = adm.patient_id
JOIN    room    r ON r.room_id    = adm.room_id
WHERE   adm.discharged_on IS NULL;

-- ---------------------------------------------------------------------
-- 4. Outstanding bills per bill (total, paid, balance) - only unpaid ones
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_outstanding_bills AS
SELECT  b.bill_id,
        p.patient_id,
        p.name                                   AS patient_name,
        p.phone,
        b.issued_on,
        DATEDIFF(CURDATE(), b.issued_on)         AS days_overdue,
        b.total_amount,
        COALESCE(pay.paid, 0)                    AS amount_paid,
        b.total_amount - COALESCE(pay.paid, 0)   AS balance_due,
        b.status
FROM    bill b
JOIN    patient p ON p.patient_id = b.patient_id
LEFT JOIN (SELECT bill_id, SUM(amount) AS paid FROM payment GROUP BY bill_id) pay
       ON pay.bill_id = b.bill_id
WHERE   b.status IN ('Pending','Partial');

-- ---------------------------------------------------------------------
-- 5. Outstanding balance rolled up per patient
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_patient_outstanding AS
SELECT  patient_id, patient_name, phone,
        COUNT(*)          AS unpaid_bills,
        SUM(balance_due)  AS total_due,
        MAX(days_overdue) AS oldest_bill_days
FROM    v_outstanding_bills
GROUP BY patient_id, patient_name, phone;

-- ---------------------------------------------------------------------
-- 6. Department revenue summary (consultation + inpatient billing,
--    amounts actually collected vs billed)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_department_revenue AS
SELECT  dep.department_id,
        dep.name                          AS department,
        COUNT(DISTINCT b.bill_id)         AS bills_issued,
        SUM(b.total_amount)               AS billed_amount,
        COALESCE(SUM(pay.paid), 0)        AS collected_amount,
        SUM(b.total_amount) - COALESCE(SUM(pay.paid), 0) AS pending_amount
FROM    bill b
JOIN    appointment a   ON a.appointment_id = b.appointment_id
JOIN    doctor d        ON d.doctor_id      = a.doctor_id
JOIN    department dep  ON dep.department_id = d.department_id
LEFT JOIN (SELECT bill_id, SUM(amount) AS paid FROM payment GROUP BY bill_id) pay
       ON pay.bill_id = b.bill_id
GROUP BY dep.department_id, dep.name;

-- ---------------------------------------------------------------------
-- 7. Pharmacy alerts: low stock, expiring within 60 days, or expired
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_medicine_alerts AS
SELECT  medicine_id, name, manufacturer, stock_quantity, expiry_date,
        CASE
            WHEN expiry_date < CURDATE()                              THEN 'EXPIRED'
            WHEN expiry_date <= DATE_ADD(CURDATE(), INTERVAL 60 DAY)  THEN 'EXPIRING SOON'
            WHEN stock_quantity < 25                                  THEN 'LOW STOCK'
        END AS alert_type
FROM    medicine
WHERE   expiry_date <= DATE_ADD(CURDATE(), INTERVAL 60 DAY)
   OR   stock_quantity < 25;

-- ---------------------------------------------------------------------
-- 8. Patient 360: one row per patient with visit and billing summary
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_patient_summary AS
SELECT  p.patient_id,
        p.name,
        p.gender,
        TIMESTAMPDIFF(YEAR, p.date_of_birth, CURDATE()) AS age,
        p.blood_group,
        COUNT(DISTINCT a.appointment_id)                                   AS total_appointments,
        COUNT(DISTINCT CASE WHEN a.status = 'Completed' THEN a.appointment_id END) AS completed_visits,
        COUNT(DISTINCT adm.admission_id)                                   AS admissions,
        MAX(a.appointment_datetime)                                        AS last_appointment
FROM    patient p
LEFT JOIN appointment a   ON a.patient_id   = p.patient_id
LEFT JOIN admission   adm ON adm.patient_id = p.patient_id
GROUP BY p.patient_id, p.name, p.gender, p.date_of_birth, p.blood_group;
