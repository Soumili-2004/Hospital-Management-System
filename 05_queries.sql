-- =====================================================================
-- Hospital Management System  |  05_queries.sql
-- Database : MySQL 8.0+
-- Purpose  : 28 analytical & operational SQL queries grouped into Basic,
--            Intermediate, and Advanced sections. Every query is
--            compatible with ONLY_FULL_GROUP_BY and includes the
--            business question it answers.
-- =====================================================================
USE hospital_db;

-- =====================================================================
-- SECTION 1: BASIC QUERIES (Q1 - Q8)
-- Filtering, sorting, aggregates, GROUP BY, and HAVING
-- =====================================================================

-- Q1 [Basic - Filtering & Sorting]
-- Business question: Which Cardiology and Neurology doctors charge a
-- consultation fee above 1,200, ordered from highest fee to lowest?
SELECT  d.doctor_id,
        d.name             AS doctor_name,
        dep.name           AS department_name,
        d.specialization,
        d.consultation_fee,
        d.hire_date
FROM    doctor d
JOIN    department dep ON dep.department_id = d.department_id
WHERE   dep.name IN ('Cardiology', 'Neurology')
  AND   d.consultation_fee > 1200.00
ORDER BY d.consultation_fee DESC, d.name ASC;

-- Q2 [Basic - Filtering & Date Comparison]
-- Business question: Which medicines are low on stock (< 25 units) or
-- already expired so pharmacy procurement can reorder/quarantine them?
SELECT  medicine_id,
        name               AS medicine_name,
        manufacturer,
        stock_quantity,
        unit_price,
        expiry_date
FROM    medicine
WHERE   stock_quantity < 25
   OR   expiry_date < CURDATE()
ORDER BY expiry_date ASC, stock_quantity ASC;

-- Q3 [Basic - Aggregates & GROUP BY]
-- Business question: How many registered patients fall into each blood
-- group, and what are the earliest and latest registration dates?
SELECT  COALESCE(blood_group, 'Unknown') AS blood_group,
        COUNT(*)                         AS patient_count,
        MIN(registered_on)               AS first_registered,
        MAX(registered_on)               AS last_registered
FROM    patient
GROUP BY blood_group
ORDER BY patient_count DESC;

-- Q4 [Basic - GROUP BY & HAVING]
-- Business question: Which rooms have hosted at least 3 admissions,
-- and what is their room type and daily rate?
SELECT  r.room_id,
        r.room_number,
        r.room_type,
        r.daily_rate,
        COUNT(adm.admission_id) AS total_admissions
FROM    room r
JOIN    admission adm ON adm.room_id = r.room_id
GROUP BY r.room_id, r.room_number, r.room_type, r.daily_rate
HAVING  COUNT(adm.admission_id) >= 3
ORDER BY total_admissions DESC, r.room_number ASC;

-- Q5 [Basic - Aggregates by Status]
-- Business question: What is the bill count, total amount billed,
-- average bill, and largest single bill across each billing status?
SELECT  status,
        COUNT(*)                     AS bill_count,
        ROUND(SUM(total_amount), 2)  AS total_billed,
        ROUND(AVG(total_amount), 2)  AS avg_bill_amount,
        MAX(total_amount)            AS max_bill_amount
FROM    bill
GROUP BY status
ORDER BY total_billed DESC;

-- Q6 [Basic - GROUP BY & HAVING on Payments]
-- Business question: Which payment methods have processed more than 20
-- transactions, and how much revenue has each method collected?
SELECT  method,
        COUNT(*)               AS transaction_count,
        ROUND(SUM(amount), 2)  AS total_collected,
        ROUND(AVG(amount), 2)  AS avg_payment
FROM    payment
GROUP BY method
HAVING  COUNT(*) > 20
ORDER BY total_collected DESC;

-- Q7 [Basic - Multi-criteria Filtering & NULL Handling]
-- Business question: Which senior patients (born before 1955) living in
-- Kolkata are missing an email address on file for outreach updates?
SELECT  patient_id,
        name          AS patient_name,
        date_of_birth,
        phone,
        address
FROM    patient
WHERE   date_of_birth < '1955-01-01'
  AND   address LIKE '%Kolkata%'
  AND   email IS NULL
ORDER BY date_of_birth ASC;

-- Q8 [Basic - Aggregates & HAVING on Lab Orders]
-- Business question: Which diagnostic lab tests have been ordered at
-- least 10 times, and what is the gross billing value of those orders?
SELECT  lt.test_id,
        lt.name                         AS test_name,
        lt.price                        AS unit_price,
        COUNT(lo.lab_order_id)          AS times_ordered,
        COUNT(lo.lab_order_id) * lt.price AS gross_test_value
FROM    lab_test lt
JOIN    lab_order lo ON lo.test_id = lt.test_id
GROUP BY lt.test_id, lt.name, lt.price
HAVING  COUNT(lo.lab_order_id) >= 10
ORDER BY times_ordered DESC, gross_test_value DESC;


-- =====================================================================
-- SECTION 2: INTERMEDIATE QUERIES (Q9 - Q17)
-- Multi-table joins (INNER, LEFT, self-join), subqueries, CASE, dates
-- =====================================================================

-- Q9 [Intermediate - Multi-table INNER JOIN & Date Filtering]
-- Business question: What are the line-by-line prescription details and
-- medicine costs for prescriptions issued in the last 30 days?
SELECT  pr.prescription_id,
        pr.issued_on,
        p.name                          AS patient_name,
        d.name                          AS doctor_name,
        m.name                          AS medicine_name,
        pi.dosage,
        pi.duration_days,
        pi.quantity,
        m.unit_price,
        ROUND(pi.quantity * m.unit_price, 2) AS line_cost
FROM    prescription pr
JOIN    appointment a       ON a.appointment_id  = pr.appointment_id
JOIN    patient p           ON p.patient_id      = a.patient_id
JOIN    doctor d            ON d.doctor_id       = a.doctor_id
JOIN    prescription_item pi ON pi.prescription_id = pr.prescription_id
JOIN    medicine m          ON m.medicine_id     = pi.medicine_id
WHERE   pr.issued_on >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
ORDER BY pr.issued_on DESC, pr.prescription_id ASC;

-- Q10 [Intermediate - LEFT JOIN for Missing Relationships]
-- Business question: Which registered patients have never booked an
-- appointment, and have any of them been admitted directly?
SELECT  p.patient_id,
        p.name          AS patient_name,
        p.phone,
        p.registered_on,
        COUNT(adm.admission_id) AS admission_count
FROM    patient p
LEFT JOIN appointment a  ON a.patient_id  = p.patient_id
LEFT JOIN admission adm  ON adm.patient_id = p.patient_id
WHERE   a.appointment_id IS NULL
GROUP BY p.patient_id, p.name, p.phone, p.registered_on
ORDER BY p.registered_on DESC;

-- Q11 [Intermediate - Self-Join]
-- Business question: Which doctors charge a higher consultation fee than
-- their own department head?
SELECT  d.doctor_id,
        d.name              AS doctor_name,
        dep.name            AS department_name,
        d.consultation_fee  AS doctor_fee,
        hd.name             AS head_doctor_name,
        hd.consultation_fee AS head_doctor_fee,
        d.consultation_fee - hd.consultation_fee AS fee_difference
FROM    doctor d
JOIN    department dep ON dep.department_id = d.department_id
JOIN    doctor hd      ON hd.doctor_id      = dep.head_doctor_id
WHERE   d.doctor_id <> hd.doctor_id
  AND   d.consultation_fee > hd.consultation_fee
ORDER BY fee_difference DESC;

-- Q12 [Intermediate - CASE Expression & Date Functions]
-- Business question: What is the demographic breakdown of patients by
-- age group and gender?
SELECT  CASE
            WHEN TIMESTAMPDIFF(YEAR, date_of_birth, CURDATE()) < 18 THEN 'Child (<18)'
            WHEN TIMESTAMPDIFF(YEAR, date_of_birth, CURDATE()) BETWEEN 18 AND 39 THEN 'Young Adult (18-39)'
            WHEN TIMESTAMPDIFF(YEAR, date_of_birth, CURDATE()) BETWEEN 40 AND 59 THEN 'Middle-Aged (40-59)'
            ELSE 'Senior (60+)'
        END AS age_bracket,
        gender,
        COUNT(*) AS patient_count
FROM    patient
GROUP BY age_bracket, gender
ORDER BY FIELD(age_bracket, 'Child (<18)', 'Young Adult (18-39)', 'Middle-Aged (40-59)', 'Senior (60+)'),
         gender;

-- Q13 [Intermediate - Multi-table LEFT JOIN & Conditional Aggregation]
-- Business question: For every department, how many doctors, completed
-- visits, cancellations/no-shows, and outpatient billed dollars exist?
SELECT  dep.department_id,
        dep.name                                                  AS department_name,
        COUNT(DISTINCT d.doctor_id)                               AS doctor_count,
        COUNT(DISTINCT a.appointment_id)                          AS total_appointments,
        COUNT(DISTINCT CASE WHEN a.status = 'Completed' THEN a.appointment_id END) AS completed_visits,
        COUNT(DISTINCT CASE WHEN a.status IN ('Cancelled', 'No-Show') THEN a.appointment_id END) AS missed_visits,
        ROUND(COALESCE(SUM(b.total_amount), 0), 2)                AS outpatient_billed
FROM    department dep
LEFT JOIN doctor d      ON d.department_id  = dep.department_id
LEFT JOIN appointment a ON a.doctor_id      = d.doctor_id
LEFT JOIN bill b        ON b.appointment_id = a.appointment_id
GROUP BY dep.department_id, dep.name
ORDER BY outpatient_billed DESC, completed_visits DESC;

-- Q14 [Intermediate - Scalar Subquery]
-- Business question: Which pending or in-progress lab orders are for
-- high-cost tests (priced above the average lab test price)?
SELECT  lo.lab_order_id,
        lo.ordered_on,
        lo.status,
        p.name   AS patient_name,
        d.name   AS ordered_by_doctor,
        lt.name  AS test_name,
        lt.price AS test_price
FROM    lab_order lo
JOIN    patient p   ON p.patient_id  = lo.patient_id
JOIN    doctor d    ON d.doctor_id   = lo.ordered_by_doctor_id
JOIN    lab_test lt ON lt.test_id    = lo.test_id
WHERE   lo.status <> 'Completed'
  AND   lt.price > (SELECT AVG(price) FROM lab_test)
ORDER BY lt.price DESC, lo.ordered_on ASC;

-- Q15 [Intermediate - Multi-table JOIN & Balance Aging]
-- Business question: Which patients have unpaid balances on Pending or
-- Partial bills, and how many days overdue is each bill?
SELECT  b.bill_id,
        p.patient_id,
        p.name                                    AS patient_name,
        p.phone,
        b.issued_on,
        DATEDIFF(CURDATE(), b.issued_on)          AS days_outstanding,
        b.status,
        b.total_amount,
        COALESCE(SUM(py.amount), 0)               AS amount_paid,
        b.total_amount - COALESCE(SUM(py.amount), 0) AS balance_due
FROM    bill b
JOIN    patient p     ON p.patient_id = b.patient_id
LEFT JOIN payment py  ON py.bill_id   = b.bill_id
WHERE   b.status IN ('Pending', 'Partial')
GROUP BY b.bill_id, p.patient_id, p.name, p.phone, b.issued_on, b.status, b.total_amount
HAVING  balance_due > 0
ORDER BY balance_due DESC, days_outstanding DESC;

-- Q16 [Intermediate - Date Functions & Monthly Trend]
-- Business question: Over the last 12 months, how many appointments were
-- completed vs cancelled vs no-show each month?
SELECT  DATE_FORMAT(appointment_datetime, '%Y-%m') AS appt_month,
        COUNT(*)                                   AS total_appointments,
        SUM(status = 'Completed')                  AS completed_count,
        SUM(status = 'Cancelled')                  AS cancelled_count,
        SUM(status = 'No-Show')                    AS no_show_count,
        SUM(status = 'Scheduled')                  AS scheduled_count
FROM    appointment
WHERE   appointment_datetime >= DATE_SUB(DATE_FORMAT(CURDATE(), '%Y-%m-01'), INTERVAL 11 MONTH)
  AND   appointment_datetime <  DATE_ADD(CURDATE(), INTERVAL 1 DAY)
GROUP BY DATE_FORMAT(appointment_datetime, '%Y-%m')
ORDER BY appt_month ASC;

-- Q17 [Intermediate - Correlated NOT EXISTS Subquery]
-- Business question: Which active (non-expired) medicines have not been
-- prescribed at all in the last 180 days?
SELECT  m.medicine_id,
        m.name          AS medicine_name,
        m.manufacturer,
        m.stock_quantity,
        m.unit_price,
        m.expiry_date
FROM    medicine m
WHERE   m.expiry_date >= CURDATE()
  AND   NOT EXISTS (
            SELECT 1
            FROM   prescription_item pi
            JOIN   prescription pr ON pr.prescription_id = pi.prescription_id
            WHERE  pi.medicine_id = m.medicine_id
              AND  pr.issued_on >= DATE_SUB(CURDATE(), INTERVAL 180 DAY)
        )
ORDER BY m.stock_quantity DESC, m.name ASC;


-- =====================================================================
-- SECTION 3: ADVANCED QUERIES (Q18 - Q28)
-- Window functions (RANK, DENSE_RANK, ROW_NUMBER, LAG/LEAD, SUM() OVER),
-- recursive & non-recursive CTEs, cohort/outlier/operational analytics
-- =====================================================================

-- Q18 [Advanced - Recursive CTE: Zero-Filled 30-Day Calendar]
-- Business question: For every single day in the last 30 days (including
-- days with zero activity), how many appointments occurred by outcome?
WITH RECURSIVE date_calendar AS (
    SELECT DATE_SUB(CURDATE(), INTERVAL 29 DAY) AS cal_date
    UNION ALL
    SELECT DATE_ADD(cal_date, INTERVAL 1 DAY)
    FROM   date_calendar
    WHERE  cal_date < CURDATE()
)
SELECT  dc.cal_date,
        DAYNAME(dc.cal_date)                       AS weekday_name,
        COUNT(a.appointment_id)                    AS total_appointments,
        COALESCE(SUM(a.status = 'Completed'), 0)   AS completed_count,
        COALESCE(SUM(a.status = 'No-Show'), 0)     AS no_show_count,
        COALESCE(SUM(a.status = 'Cancelled'), 0)   AS cancelled_count
FROM    date_calendar dc
LEFT JOIN appointment a ON DATE(a.appointment_datetime) = dc.cal_date
GROUP BY dc.cal_date
ORDER BY dc.cal_date ASC;

-- Q19 [Advanced - CTE + LAG + Running Total SUM() OVER: MoM Revenue Growth]
-- Business question: What is the monthly billed revenue, cumulative
-- running total revenue, previous month's revenue, and MoM growth %?
WITH monthly_revenue AS (
    SELECT  DATE_FORMAT(issued_on, '%Y-%m') AS revenue_month,
            COUNT(*)                        AS bills_issued,
            ROUND(SUM(total_amount), 2)     AS monthly_billed
    FROM    bill
    GROUP BY DATE_FORMAT(issued_on, '%Y-%m')
)
SELECT  revenue_month,
        bills_issued,
        monthly_billed,
        SUM(monthly_billed) OVER (ORDER BY revenue_month) AS cumulative_revenue,
        LAG(monthly_billed) OVER (ORDER BY revenue_month) AS prev_month_billed,
        ROUND(
            100.0 * (monthly_billed - LAG(monthly_billed) OVER (ORDER BY revenue_month))
            / NULLIF(LAG(monthly_billed) OVER (ORDER BY revenue_month), 0),
            2
        ) AS mom_growth_pct
FROM    monthly_revenue
ORDER BY revenue_month ASC;

-- Q20 [Advanced - CTE + ROW_NUMBER & DENSE_RANK: Top 3 Doctors per Department]
-- Business question: Who are the top 3 doctors in each department ranked
-- by completed appointments (with consultation revenue as tie-breaker)?
WITH doctor_performance AS (
    SELECT  dep.department_id,
            dep.name                                  AS department_name,
            d.doctor_id,
            d.name                                    AS doctor_name,
            COUNT(a.appointment_id)                   AS completed_appointments,
            ROUND(COALESCE(SUM(b.total_amount), 0), 2) AS outpatient_revenue
    FROM    department dep
    JOIN    doctor d            ON d.department_id  = dep.department_id
    LEFT JOIN appointment a     ON a.doctor_id      = d.doctor_id
                               AND a.status         = 'Completed'
    LEFT JOIN bill b            ON b.appointment_id = a.appointment_id
    GROUP BY dep.department_id, dep.name, d.doctor_id, d.name
),
ranked_doctors AS (
    SELECT  department_name,
            doctor_id,
            doctor_name,
            completed_appointments,
            outpatient_revenue,
            ROW_NUMBER() OVER (
                PARTITION BY department_id
                ORDER BY completed_appointments DESC, outpatient_revenue DESC, doctor_name ASC
            ) AS dept_row_num,
            DENSE_RANK() OVER (
                PARTITION BY department_id
                ORDER BY completed_appointments DESC
            ) AS appt_tie_rank
    FROM    doctor_performance
)
SELECT  department_name,
        dept_row_num AS dept_rank,
        appt_tie_rank,
        doctor_name,
        completed_appointments,
        outpatient_revenue
FROM    ranked_doctors
WHERE   dept_row_num <= 3
ORDER BY department_name ASC, dept_row_num ASC;

-- Q21 [Advanced - CTE + LAG/LEAD: Patient Readmission Within 30 Days]
-- Business question: Which patients were readmitted within 30 days of a
-- prior hospital discharge, and what were the previous and new diagnoses?
WITH admission_sequence AS (
    SELECT  adm.admission_id,
            adm.patient_id,
            p.name                                                          AS patient_name,
            adm.admitted_on,
            adm.discharged_on,
            adm.diagnosis,
            LAG(adm.admission_id)  OVER (PARTITION BY adm.patient_id ORDER BY adm.admitted_on) AS prev_admission_id,
            LAG(adm.discharged_on) OVER (PARTITION BY adm.patient_id ORDER BY adm.admitted_on) AS prev_discharged_on,
            LAG(adm.diagnosis)     OVER (PARTITION BY adm.patient_id ORDER BY adm.admitted_on) AS prev_diagnosis,
            LEAD(adm.admitted_on)  OVER (PARTITION BY adm.patient_id ORDER BY adm.admitted_on) AS next_admitted_on
    FROM    admission adm
    JOIN    patient p ON p.patient_id = adm.patient_id
)
SELECT  patient_id,
        patient_name,
        prev_admission_id,
        prev_discharged_on,
        prev_diagnosis,
        admission_id                              AS readmission_id,
        admitted_on                               AS readmitted_on,
        diagnosis                                 AS readmission_diagnosis,
        DATEDIFF(admitted_on, prev_discharged_on) AS days_between_stays,
        next_admitted_on
FROM    admission_sequence
WHERE   prev_discharged_on IS NOT NULL
  AND   DATEDIFF(admitted_on, prev_discharged_on) BETWEEN 0 AND 30
ORDER BY days_between_stays ASC, patient_name ASC;

-- Q22 [Advanced - Window RANK: No-Show Rate by Doctor]
-- Business question: What is each doctor's no-show rate across past
-- finalized visits (Completed + No-Show), ranked from highest to lowest?
WITH doctor_noshow AS (
    SELECT  d.doctor_id,
            d.name                                AS doctor_name,
            dep.name                              AS department_name,
            COUNT(a.appointment_id)               AS total_appointments,
            SUM(a.status = 'Completed')           AS completed_count,
            SUM(a.status = 'No-Show')             AS no_show_count,
            ROUND(
                100.0 * SUM(a.status = 'No-Show')
                / NULLIF(SUM(a.status IN ('Completed', 'No-Show')), 0),
                2
            ) AS no_show_rate_pct
    FROM    doctor d
    JOIN    department dep  ON dep.department_id = d.department_id
    LEFT JOIN appointment a ON a.doctor_id       = d.doctor_id
    GROUP BY d.doctor_id, d.name, dep.name
    HAVING  SUM(a.status IN ('Completed', 'No-Show')) > 0
)
SELECT  RANK() OVER (ORDER BY no_show_rate_pct DESC, no_show_count DESC) AS risk_rank,
        doctor_name,
        department_name,
        total_appointments,
        completed_count,
        no_show_count,
        no_show_rate_pct
FROM    doctor_noshow
ORDER BY risk_rank ASC, doctor_name ASC;

-- Q23 [Advanced - Weekday Pattern & Window Ranking: No-Show Rate by Weekday]
-- Business question: Which days of the week experience the highest
-- no-show and cancellation rates?
WITH weekday_stats AS (
    SELECT  DAYOFWEEK(appointment_datetime) AS weekday_num,
            DAYNAME(appointment_datetime)   AS weekday_name,
            COUNT(*)                        AS total_appointments,
            SUM(status = 'Completed')       AS completed_count,
            SUM(status = 'No-Show')         AS no_show_count,
            SUM(status = 'Cancelled')       AS cancelled_count,
            ROUND(
                100.0 * SUM(status = 'No-Show')
                / NULLIF(SUM(status IN ('Completed', 'No-Show')), 0),
                2
            ) AS no_show_rate_pct,
            ROUND(
                100.0 * SUM(status = 'Cancelled') / COUNT(*),
                2
            ) AS cancellation_rate_pct
    FROM    appointment
    GROUP BY DAYOFWEEK(appointment_datetime), DAYNAME(appointment_datetime)
)
SELECT  weekday_name,
        total_appointments,
        completed_count,
        no_show_count,
        cancelled_count,
        no_show_rate_pct,
        cancellation_rate_pct,
        RANK() OVER (ORDER BY no_show_rate_pct DESC) AS no_show_rank
FROM    weekday_stats
ORDER BY (weekday_num + 5) % 7 ASC;   -- Monday through Sunday

-- Q24 [Advanced - Window DENSE_RANK: Average Length of Stay by Diagnosis]
-- Business question: What is the average, minimum, and maximum length of
-- stay by diagnosis, and how does each diagnosis rank by total bed-days?
SELECT  diagnosis,
        COUNT(*)                                                  AS discharged_cases,
        ROUND(AVG(GREATEST(DATEDIFF(discharged_on, admitted_on), 1)), 2) AS avg_stay_days,
        MIN(GREATEST(DATEDIFF(discharged_on, admitted_on), 1))    AS min_stay_days,
        MAX(GREATEST(DATEDIFF(discharged_on, admitted_on), 1))    AS max_stay_days,
        SUM(GREATEST(DATEDIFF(discharged_on, admitted_on), 1))    AS total_bed_days,
        DENSE_RANK() OVER (
            ORDER BY AVG(GREATEST(DATEDIFF(discharged_on, admitted_on), 1)) DESC
        ) AS avg_stay_rank
FROM    admission
WHERE   discharged_on IS NOT NULL
GROUP BY diagnosis
ORDER BY avg_stay_days DESC, total_bed_days DESC;

-- Q25 [Advanced - Window Share & Ranking: Top Prescribed Medicines & Revenue]
-- Business question: Which medicines are prescribed most frequently, and
-- what share of total pharmacy revenue does each generate?
WITH medicine_sales AS (
    SELECT  m.medicine_id,
            m.name                                AS medicine_name,
            m.manufacturer,
            m.unit_price,
            COUNT(DISTINCT pi.prescription_id)    AS prescription_count,
            SUM(pi.quantity)                      AS total_units_dispensed,
            ROUND(SUM(pi.quantity * m.unit_price), 2) AS total_revenue
    FROM    medicine m
    JOIN    prescription_item pi ON pi.medicine_id = m.medicine_id
    GROUP BY m.medicine_id, m.name, m.manufacturer, m.unit_price
)
SELECT  RANK() OVER (ORDER BY total_revenue DESC)         AS revenue_rank,
        RANK() OVER (ORDER BY total_units_dispensed DESC) AS volume_rank,
        medicine_name,
        manufacturer,
        unit_price,
        prescription_count,
        total_units_dispensed,
        total_revenue,
        ROUND(
            100.0 * total_revenue / SUM(total_revenue) OVER (),
            2
        ) AS pct_of_pharmacy_revenue
FROM    medicine_sales
ORDER BY total_revenue DESC
LIMIT   15;

-- Q26 [Advanced - Partitioned Window Stats: High-Billing Patients vs Dept Average]
-- Business question: Which patients have outpatient bills more than 1.5x
-- their department's average outpatient bill?
WITH dept_bill_stats AS (
    SELECT  b.bill_id,
            b.issued_on,
            p.patient_id,
            p.name                                                  AS patient_name,
            dep.department_id,
            dep.name                                                AS department_name,
            d.name                                                  AS doctor_name,
            b.total_amount,
            ROUND(AVG(b.total_amount) OVER (PARTITION BY dep.department_id), 2)         AS dept_avg_bill,
            ROUND(STDDEV_SAMP(b.total_amount) OVER (PARTITION BY dep.department_id), 2) AS dept_stddev_bill
    FROM    bill b
    JOIN    patient p      ON p.patient_id      = b.patient_id
    JOIN    appointment a  ON a.appointment_id  = b.appointment_id
    JOIN    doctor d       ON d.doctor_id       = a.doctor_id
    JOIN    department dep ON dep.department_id = d.department_id
)
SELECT  bill_id,
        issued_on,
        patient_id,
        patient_name,
        department_name,
        doctor_name,
        total_amount,
        dept_avg_bill,
        ROUND(total_amount / NULLIF(dept_avg_bill, 0), 2) AS ratio_to_dept_avg,
        ROUND(
            (total_amount - dept_avg_bill) / NULLIF(dept_stddev_bill, 0),
            2
        ) AS dept_z_score
FROM    dept_bill_stats
WHERE   total_amount > 1.5 * dept_avg_bill
ORDER BY ratio_to_dept_avg DESC, total_amount DESC;

-- Q27 [Advanced - Window Mean & StdDev: Inpatient Admission Bill Outliers]
-- Business question: Which inpatient admission bills are statistical
-- outliers (> 1.5 standard deviations above the mean inpatient bill)?
WITH inpatient_bill_stats AS (
    SELECT  b.bill_id,
            p.patient_id,
            p.name                                            AS patient_name,
            adm.admission_id,
            adm.diagnosis,
            r.room_type,
            b.total_amount,
            ROUND(AVG(b.total_amount) OVER (), 2)             AS mean_inpatient_bill,
            ROUND(STDDEV_SAMP(b.total_amount) OVER (), 2)     AS stddev_inpatient_bill
    FROM    bill b
    JOIN    patient p     ON p.patient_id   = b.patient_id
    JOIN    admission adm ON adm.admission_id = b.admission_id
    JOIN    room r        ON r.room_id      = adm.room_id
)
SELECT  bill_id,
        patient_id,
        patient_name,
        admission_id,
        diagnosis,
        room_type,
        total_amount,
        mean_inpatient_bill,
        stddev_inpatient_bill,
        ROUND((total_amount - mean_inpatient_bill) / NULLIF(stddev_inpatient_bill, 0), 2) AS z_score
FROM    inpatient_bill_stats
WHERE   total_amount > mean_inpatient_bill + 1.5 * stddev_inpatient_bill
ORDER BY total_amount DESC;

-- Q28 [Advanced - Activity Gap Analysis: Doctors Inactive for 90+ Days]
-- Business question: Which doctors have had zero appointments in the
-- last 90 days (including those who have never seen a patient)?
WITH doctor_last_visit AS (
    SELECT  d.doctor_id,
            d.name                     AS doctor_name,
            dep.name                   AS department_name,
            d.specialization,
            d.hire_date,
            COUNT(a.appointment_id)    AS lifetime_appointments,
            MAX(a.appointment_datetime) AS last_appointment_dt
    FROM    doctor d
    JOIN    department dep  ON dep.department_id = d.department_id
    LEFT JOIN appointment a ON a.doctor_id       = d.doctor_id
    GROUP BY d.doctor_id, d.name, dep.name, d.specialization, d.hire_date
)
SELECT  doctor_id,
        doctor_name,
        department_name,
        specialization,
        hire_date,
        lifetime_appointments,
        last_appointment_dt,
        CASE
            WHEN last_appointment_dt IS NULL THEN NULL
            ELSE DATEDIFF(CURDATE(), DATE(last_appointment_dt))
        END AS days_since_last_appointment,
        CASE
            WHEN last_appointment_dt IS NULL THEN 'Never had an appointment'
            ELSE 'Inactive 90+ days'
        END AS inactivity_reason
FROM    doctor_last_visit
WHERE   last_appointment_dt IS NULL
   OR   last_appointment_dt < DATE_SUB(CURDATE(), INTERVAL 90 DAY)
ORDER BY lifetime_appointments ASC, last_appointment_dt ASC;
