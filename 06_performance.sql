-- =====================================================================
-- Hospital Management System  |  06_performance.sql
-- Database : MySQL 8.0+
-- Purpose  : Demonstrates query tuning on 3 slow-prone analytical
--            queries from 05_queries.sql using EXPLAIN before and
--            after adding targeted composite / covering indexes.
-- Note     : Designed to run once top-to-bottom on a fresh database
--            after 01_schema.sql through 05_queries.sql.
-- =====================================================================
USE hospital_db;

-- Refresh optimizer statistics before inspecting query plans
ANALYZE TABLE appointment, lab_order, lab_test, prescription_item, medicine;


-- =====================================================================
-- CASE 1: Monthly Appointment Outcome Trend (05_queries.sql - Q16)
-- Problem : 01_schema.sql indexes (doctor_id, appointment_datetime) and
--           (status), but no index leads with appointment_datetime.
--           Filtering across all doctors for a date range forces a
--           full table scan or full secondary index scan.
-- =====================================================================

-- 1A. EXPLAIN BEFORE adding index
EXPLAIN
SELECT  DATE_FORMAT(appointment_datetime, '%Y-%m') AS appt_month,
        COUNT(*)                                   AS total_appointments,
        SUM(status = 'Completed')                  AS completed_count,
        SUM(status = 'Cancelled')                  AS cancelled_count,
        SUM(status = 'No-Show')                    AS no_show_count
FROM    appointment
WHERE   appointment_datetime >= DATE_SUB(DATE_FORMAT(CURDATE(), '%Y-%m-01'), INTERVAL 11 MONTH)
  AND   appointment_datetime <  DATE_ADD(CURDATE(), INTERVAL 1 DAY)
GROUP BY DATE_FORMAT(appointment_datetime, '%Y-%m')
ORDER BY appt_month ASC;

/*
Expected EXPLAIN BEFORE (typical on 500+ rows, scales linearly to millions):
+----+-------------+-------------+------+---------------+------+---------+------+------+----------------------------------------------+
| id | select_type | table       | type | possible_keys | key  | key_len | ref  | rows | Extra                                        |
+----+-------------+-------------+------+---------------+------+---------+------+------+----------------------------------------------+
|  1 | SIMPLE      | appointment | ALL  | NULL          | NULL | NULL    | NULL |  500 | Using where; Using temporary; Using filesort |
+----+-------------+-------------+------+---------------+------+---------+------+------+----------------------------------------------+

Plain-language diagnosis:
- type = ALL and key = NULL means MySQL reads every single row in the
  appointment table (full table scan), even though we only want the
  last 12 months.
- On a hospital database with years of history (millions of visits),
  this gets slower every month.
*/

-- 1B. Add a covering composite index leading with appointment_datetime
CREATE INDEX idx_appt_dt_status
    ON appointment (appointment_datetime, status);

ANALYZE TABLE appointment;

-- 1C. EXPLAIN AFTER adding index
EXPLAIN
SELECT  DATE_FORMAT(appointment_datetime, '%Y-%m') AS appt_month,
        COUNT(*)                                   AS total_appointments,
        SUM(status = 'Completed')                  AS completed_count,
        SUM(status = 'Cancelled')                  AS cancelled_count,
        SUM(status = 'No-Show')                    AS no_show_count
FROM    appointment
WHERE   appointment_datetime >= DATE_SUB(DATE_FORMAT(CURDATE(), '%Y-%m-01'), INTERVAL 11 MONTH)
  AND   appointment_datetime <  DATE_ADD(CURDATE(), INTERVAL 1 DAY)
GROUP BY DATE_FORMAT(appointment_datetime, '%Y-%m')
ORDER BY appt_month ASC;

/*
Expected EXPLAIN AFTER:
+----+-------------+-------------+-------+--------------------+--------------------+---------+------+------+-----------------------------------------------------------+
| id | select_type | table       | type  | possible_keys      | key                | key_len | ref  | rows | Extra                                                     |
+----+-------------+-------------+-------+--------------------+--------------------+---------+------+------+-----------------------------------------------------------+
|  1 | SIMPLE      | appointment | range | idx_appt_dt_status | idx_appt_dt_status | 5       | NULL | ~250 | Using where; Using index; Using temporary; Using filesort |
+----+-------------+-------------+-------+--------------------+--------------------+---------+------+------+-----------------------------------------------------------+

Plain-language improvement:
- type changed from ALL (full table scan) to range (B-tree range seek)
  using idx_appt_dt_status.
- "Using index" means it is a COVERING INDEX: both columns needed by
  the query (appointment_datetime and status) live inside the index
  itself, so MySQL never needs to touch the main table data pages.
*/


-- =====================================================================
-- CASE 2: High-Cost Unfinished Lab Orders Queue (05_queries.sql - Q14)
-- Problem : lab_order only has single-column FK indexes on patient_id,
--           test_id, and ordered_by_doctor_id. Filtering by status and
--           sorting by ordered_on forces a scan + filesort.
-- =====================================================================

-- 2A. EXPLAIN BEFORE adding index
EXPLAIN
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
WHERE   lo.status IN ('Ordered', 'In Progress')
  AND   lt.price > (SELECT AVG(price) FROM lab_test)
ORDER BY lt.price DESC, lo.ordered_on ASC;

/*
Expected EXPLAIN BEFORE:
+----+-------------+----------+--------+-----------------------------+---------+---------+------------------------+------+----------------------------------------------+
| id | select_type | table    | type   | possible_keys               | key     | key_len | ref                    | rows | Extra                                        |
+----+-------------+----------+--------+-----------------------------+---------+---------+------------------------+------+----------------------------------------------+
|  1 | PRIMARY     | lt       | ALL    | PRIMARY                     | NULL    | NULL    | NULL                   |   20 | Using where; Using temporary; Using filesort |
|  1 | PRIMARY     | lo       | ref    | fk_lo_patient,fk_lo_test... | fk_lo_test | 4    | hospital_db.lt.test_id |   10 | Using where                                  |
|  1 | PRIMARY     | p        | eq_ref | PRIMARY                     | PRIMARY | 4       | hospital_db.lo.patient_id | 1 | NULL                                         |
|  1 | PRIMARY     | d        | eq_ref | PRIMARY                     | PRIMARY | 4       | hospital_db.lo.ordered_by_doctor_id | 1 | NULL                           |
|  2 | SUBQUERY    | lab_test | ALL    | NULL                        | NULL    | NULL    | NULL                   |   20 | NULL                                         |
+----+-------------+----------+--------+-----------------------------+---------+---------+------------------------+------+----------------------------------------------+

Plain-language diagnosis:
- Notice we also rewrote `status <> 'Completed'` to the equivalent
  sargable predicate `status IN ('Ordered', 'In Progress')`.
- Without an index on lab_order(status, test_id, ordered_on), MySQL
  cannot start from the tiny active queue ('Ordered', 'In Progress');
  instead it scans lab_test and pulls ALL historical lab_order rows per
  test (even thousands of old Completed orders), then filters status.
*/

-- 2B. Add a composite index on lab_order starting with status
CREATE INDEX idx_lab_order_status_test_dt
    ON lab_order (status, test_id, ordered_on);

ANALYZE TABLE lab_order, lab_test;

-- 2C. EXPLAIN AFTER adding index
EXPLAIN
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
WHERE   lo.status IN ('Ordered', 'In Progress')
  AND   lt.price > (SELECT AVG(price) FROM lab_test)
ORDER BY lt.price DESC, lo.ordered_on ASC;

/*
Expected EXPLAIN AFTER:
+----+-------------+----------+--------+-------------------------------------------+------------------------------+---------+----------------------------+------+-----------------------------------------------------------+
| id | select_type | table    | type   | possible_keys                             | key                          | key_len | ref                        | rows | Extra                                                     |
+----+-------------+----------+--------+-------------------------------------------+------------------------------+---------+----------------------------+------+-----------------------------------------------------------+
|  1 | PRIMARY     | lo       | range  | idx_lab_order_status_test_dt,fk_lo_...    | idx_lab_order_status_test_dt | 1       | NULL                       |  ~35 | Using index condition; Using temporary; Using filesort    |
|  1 | PRIMARY     | lt       | eq_ref | PRIMARY                                   | PRIMARY                      | 4       | hospital_db.lo.test_id     |    1 | Using where                                               |
|  1 | PRIMARY     | p        | eq_ref | PRIMARY                                   | PRIMARY                      | 4       | hospital_db.lo.patient_id  |    1 | NULL                                                      |
|  1 | PRIMARY     | d        | eq_ref | PRIMARY                                   | PRIMARY                      | 4       | hospital_db.lo.ordered_by_doctor_id | 1 | NULL                                             |
|  2 | SUBQUERY    | lab_test | ALL    | NULL                                      | NULL                         | NULL    | NULL                       |   20 | NULL                                                      |
+----+-------------+----------+--------+-------------------------------------------+------------------------------+---------+----------------------------+------+-----------------------------------------------------------+

Plain-language improvement:
- MySQL flips the join order: it drives from lab_order using
  idx_lab_order_status_test_dt (type = range) to isolate only the
  active 'Ordered' and 'In Progress' rows (~15-20% of the table, and
  <1% in a multi-year production system).
- Each remaining row then does a single O(1) primary-key eq_ref lookup
  into lab_test, patient, and doctor.
*/


-- =====================================================================
-- CASE 3: Most Prescribed Medicines & Revenue (05_queries.sql - Q25)
-- Problem : prescription_item has PRIMARY KEY (prescription_id, medicine_id)
--           and FK index (medicine_id). Grouping by medicine_id to sum
--           quantity still forces a random table lookup per row to read
--           quantity from the clustered index.
-- =====================================================================

-- 3A. EXPLAIN BEFORE adding index
EXPLAIN
SELECT  m.medicine_id,
        m.name                                    AS medicine_name,
        COUNT(DISTINCT pi.prescription_id)        AS prescription_count,
        SUM(pi.quantity)                          AS total_units_dispensed,
        ROUND(SUM(pi.quantity * m.unit_price), 2) AS total_revenue
FROM    medicine m
JOIN    prescription_item pi ON pi.medicine_id = m.medicine_id
GROUP BY m.medicine_id, m.name, m.unit_price
ORDER BY total_revenue DESC
LIMIT   15;

/*
Expected EXPLAIN BEFORE:
+----+-------------+-------+------+---------------+-----------+---------+--------------------------+------+---------------------------------+
| id | select_type | table | type | possible_keys | key       | key_len | ref                      | rows | Extra                           |
+----+-------------+-------+------+---------------+-----------+---------+--------------------------+------+---------------------------------+
|  1 | SIMPLE      | m     | ALL  | PRIMARY       | NULL      | NULL    | NULL                     |   40 | Using temporary; Using filesort |
|  1 | SIMPLE      | pi    | ref  | fk_pi_med     | fk_pi_med | 4       | hospital_db.m.medicine_id |   8 | NULL                            |
+----+-------------+-------+------+---------------+-----------+---------+--------------------------+------+---------------------------------+

Plain-language diagnosis:
- Notice Extra is NULL on table `pi`: MySQL uses fk_pi_med to find
  matching rows for each medicine_id, and then MUST jump back to the
  primary clustered B-tree for every single row just to read `quantity`
  (and `prescription_id` is stored as the clustered PK suffix, but
  `quantity` is not in fk_pi_med).
*/

-- 3B. Add a covering index including quantity and prescription_id
CREATE INDEX idx_pi_med_qty_presc
    ON prescription_item (medicine_id, quantity, prescription_id);

ANALYZE TABLE prescription_item, medicine;

-- 3C. EXPLAIN AFTER adding index
EXPLAIN
SELECT  m.medicine_id,
        m.name                                    AS medicine_name,
        COUNT(DISTINCT pi.prescription_id)        AS prescription_count,
        SUM(pi.quantity)                          AS total_units_dispensed,
        ROUND(SUM(pi.quantity * m.unit_price), 2) AS total_revenue
FROM    medicine m
JOIN    prescription_item pi ON pi.medicine_id = m.medicine_id
GROUP BY m.medicine_id, m.name, m.unit_price
ORDER BY total_revenue DESC
LIMIT   15;

/*
Expected EXPLAIN AFTER:
+----+-------------+-------+------+--------------------------------+----------------------+---------+---------------------------+------+---------------------------------+
| id | select_type | table | type | possible_keys                  | key                  | key_len | ref                       | rows | Extra                           |
+----+-------------+-------+------+--------------------------------+----------------------+---------+---------------------------+------+---------------------------------+
|  1 | SIMPLE      | m     | ALL  | PRIMARY                        | NULL                 | NULL    | NULL                      |   40 | Using temporary; Using filesort |
|  1 | SIMPLE      | pi    | ref  | fk_pi_med,idx_pi_med_qty_presc | idx_pi_med_qty_presc | 4       | hospital_db.m.medicine_id |   8  | Using index                     |
+----+-------------+-------+------+--------------------------------+----------------------+---------+---------------------------+------+---------------------------------+

Plain-language improvement:
- Extra on `pi` changes from NULL to "Using index" (covering index
  scan). All three columns referenced on prescription_item
  (medicine_id, quantity, prescription_id) are satisfied directly from
  the compact secondary index without touching the main table rows,
  cutting random disk I/O dramatically at scale.
*/
