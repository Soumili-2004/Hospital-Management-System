# Hospital Management System — MySQL 8.0 Database Project

A portfolio-grade, pure-SQL **Hospital Management System (HMS)** database built for **MySQL 8.0+**. The project models end-to-end hospital operations—from patient registration, doctor scheduling, and inpatient room admissions to pharmacy inventory, diagnostic lab orders, itemized billing, payment reconciliation, RBAC security, and executive analytics.

---

## Business Context

A mid-sized multi-specialty hospital needs a reliable relational data layer that enforces clinical and financial invariants inside the database itself while supporting operational dashboards and executive reporting:

- **Front Desk & Scheduling:** Prevent double-booked doctor slots and manage 20-minute appointment windows.
- **Inpatient Ward Management:** Track room availability across General, Private, and ICU wards, block admissions into occupied rooms, and compute stay charges atomically at discharge.
- **Pharmacy & Diagnostics:** Automatically deduct medicine stock on prescription, block expired or out-of-stock dispenses, and track lab test orders from request to result.
- **Revenue Cycle & Auditability:** Support itemized outpatient/inpatient billing, partial payments, overpayment prevention, and tamper-evident JSON audit logging on sensitive changes.

---

## Entity-Relationship Diagram

```mermaid
erDiagram
    DEPARTMENT ||--o{ DOCTOR : employs
    DEPARTMENT }o--o| DOCTOR : "headed by (head_doctor_id)"
    PATIENT ||--o{ APPOINTMENT : books
    DOCTOR ||--o{ APPOINTMENT : conducts
    PATIENT ||--o{ ADMISSION : undergoes
    ROOM ||--o{ ADMISSION : hosts
    APPOINTMENT ||--o| PRESCRIPTION : generates
    PRESCRIPTION ||--|{ PRESCRIPTION_ITEM : contains
    MEDICINE ||--o{ PRESCRIPTION_ITEM : "dispensed in"
    PATIENT ||--o{ LAB_ORDER : receives
    LAB_TEST ||--o{ LAB_ORDER : defines
    DOCTOR ||--o{ LAB_ORDER : orders
    PATIENT ||--o{ BILL : billed_to
    APPOINTMENT ||--o| BILL : "billed via"
    ADMISSION ||--o| BILL : "billed via"
    BILL ||--o{ PAYMENT : settled_by

    DEPARTMENT {
        int department_id PK
        varchar name UK
        tinyint floor
        int head_doctor_id FK
    }
    DOCTOR {
        int doctor_id PK
        varchar name
        varchar specialization
        int department_id FK
        varchar phone
        varchar email UK
        date hire_date
        decimal consultation_fee
    }
    PATIENT {
        int patient_id PK
        varchar name
        enum gender
        date date_of_birth
        enum blood_group
        varchar phone
        varchar email
        varchar address
        date registered_on
    }
    APPOINTMENT {
        int appointment_id PK
        int patient_id FK
        int doctor_id FK
        datetime appointment_datetime
        enum status
        varchar reason
    }
    ROOM {
        int room_id PK
        varchar room_number UK
        enum room_type
        decimal daily_rate
        boolean is_occupied
    }
    ADMISSION {
        int admission_id PK
        int patient_id FK
        int room_id FK
        date admitted_on
        date discharged_on
        varchar diagnosis
    }
    MEDICINE {
        int medicine_id PK
        varchar name UK
        varchar manufacturer
        decimal unit_price
        int stock_quantity
        date expiry_date
    }
    PRESCRIPTION {
        int prescription_id PK
        int appointment_id FK
        date issued_on
    }
    PRESCRIPTION_ITEM {
        int prescription_id PK,FK
        int medicine_id PK,FK
        varchar dosage
        smallint duration_days
        int quantity
    }
    LAB_TEST {
        int test_id PK
        varchar name UK
        decimal price
    }
    LAB_ORDER {
        int lab_order_id PK
        int patient_id FK
        int test_id FK
        int ordered_by_doctor_id FK
        date ordered_on
        varchar result
        enum status
    }
    BILL {
        int bill_id PK
        int patient_id FK
        int appointment_id FK
        int admission_id FK
        decimal total_amount
        enum status
        date issued_on
    }
    PAYMENT {
        int payment_id PK
        int bill_id FK
        decimal amount
        enum method
        date paid_on
    }
    AUDIT_LOG {
        bigint audit_id PK
        varchar table_name
        enum action
        int record_id
        text old_value
        text new_value
        timestamp changed_at
    }
```

---

## Tables & Design Decisions

### Table Catalog

| Table | Purpose | Key Constraints / Relationships |
|---|---|---|
| `department` | Hospital clinical departments | `name` UNIQUE, `floor` CHECK (0–20), `head_doctor_id` FK added via `ALTER TABLE` to resolve circular dependency with `doctor` |
| `doctor` | Physicians and consultation fees | `email` UNIQUE, `consultation_fee > 0`, `ON DELETE RESTRICT` on `department_id` |
| `patient` | Patient demographics and contacts | `gender` & `blood_group` ENUMs, `registered_on` defaults to `CURRENT_DATE` |
| `appointment` | Outpatient visits & slots | `status` ENUM (`Scheduled`, `Completed`, `Cancelled`, `No-Show`), FK `ON DELETE RESTRICT` |
| `room` | Inpatient beds (`General`, `Private`, `ICU`) | `room_number` UNIQUE, `daily_rate > 0` |
| `admission` | Inpatient stays from admit to discharge | `discharged_on IS NULL OR discharged_on >= admitted_on` |
| `medicine` | Pharmacy stock and expiry tracking | `name` UNIQUE, `unit_price > 0`, `stock_quantity >= 0` |
| `prescription` | One prescription per appointment | `appointment_id` UNIQUE FK (`ON DELETE CASCADE`) |
| `prescription_item` | Medicines inside a prescription | Composite PK `(prescription_id, medicine_id)`, `duration_days > 0`, `quantity > 0` |
| `lab_test` | Master catalog of diagnostic tests | `name` UNIQUE, `price > 0` |
| `lab_order` | Patient diagnostic orders & results | Links `patient`, `lab_test`, and ordering `doctor`; `status` ENUM |
| `bill` | Outpatient or inpatient invoice | Nullable `appointment_id` / `admission_id` FKs (`ON DELETE SET NULL`), `total_amount >= 0` |
| `payment` | Installment/full payments against a bill | `amount > 0`, `method` ENUM (`Cash`, `Card`, `UPI`, `Insurance`, `Net Banking`) |
| `audit_log` | Immutable change history | Populated by triggers using `JSON_OBJECT`; intentionally has no FKs so logs survive deletions |

### Normalization & Deliberate Denormalization

- **3NF Compliance:** Every non-key attribute depends strictly on its table's primary key (`prescription_item` separates line items from `prescription`; `lab_test` normalizes test names/prices out of `lab_order`; `department` normalizes floor/head details out of `doctor`).
- **Deliberate Denormalization #1 (`room.is_occupied`):** Technically derivable via `EXISTS (SELECT 1 FROM admission WHERE room_id = r.room_id AND discharged_on IS NULL)`. Maintained synchronously inside the `admit_patient` / `discharge_patient` transactions (with `FOR UPDATE` row locking) so front-desk bed-availability lookups are $O(1)$ without scanning `admission`.
- **Deliberate Denormalization #2 (`bill.status`):** Derivable by summing `payment.amount` vs `bill.total_amount`. Maintained atomically by `record_payment` so aging/collection queries filter directly on an indexed `(issued_on, status)` composite index without aggregating `payment` on every read.

### Indexing Strategy

- **Base Indexes (`01_schema.sql`):** Composite indexes on `(doctor_id, appointment_datetime)`, `(patient_id, appointment_datetime)`, `(issued_on, status)`, `(bill_id, paid_on)`, `(table_name, record_id)`, plus single-column indexes on `patient.phone`, `patient.name`, `appointment.status`, `admission.discharged_on`, and `medicine.expiry_date`.
- **Workload-Driven Tuning (`06_performance.sql`):** Adds covering and sargable composite indexes (`idx_appt_dt_status`, `idx_lab_order_status_test_dt`, `idx_pi_med_qty_presc`) and demonstrates `EXPLAIN` plan shifts from full table scans to index range/covering scans.

---

## How to Run (Execution Order)

Ensure you have **MySQL 8.0+** running and execute the scripts sequentially as a privileged user (e.g., `root`) on a fresh server:

```bash
mysql -u root -p < 01_schema.sql
mysql -u root -p < 02_seed_data.sql
mysql -u root -p < 03_views.sql
mysql -u root -p < 04_procedures_functions_triggers.sql
mysql -u root -p < 05_queries.sql
mysql -u root -p < 06_performance.sql
mysql -u root -p < 07_security_and_admin.sql
```

> **Windows PowerShell note:** Use `Get-Content <file.sql> | mysql -u root -p` or `SOURCE <path/to/file.sql>;` inside the `mysql` CLI, since `<` redirection behaves differently in PowerShell 5.1.

---

## Highlights (Advanced SQL Features Demonstrated)

- **Schema & Data Integrity:** Circular FK resolution via `ALTER TABLE`, composite primary keys, `CHECK` constraints, `ENUM` domains, `ON UPDATE CASCADE / ON DELETE RESTRICT` rules.
- **Transactional Stored Procedures (`04_procedures_functions_triggers.sql`):** `START TRANSACTION`, `SELECT ... FOR UPDATE` pessimistic locking against race conditions, `DECLARE EXIT HANDLER FOR SQLEXCEPTION` with `GET DIAGNOSTICS` and `ROLLBACK`, custom `SIGNAL SQLSTATE '45000'` validation.
- **Triggers & JSON Auditing:** `BEFORE/AFTER INSERT/UPDATE/DELETE` triggers enforcing stock deduction, expiry blocking, double-booking protection, room-occupancy safety, and `JSON_OBJECT` diff logging in `audit_log`.
- **Analytical SQL (`05_queries.sql`):** 28 queries spanning `WITH RECURSIVE` date-series generation, `RANK()`, `DENSE_RANK()`, `ROW_NUMBER()`, `LAG()` / `LEAD()`, running totals (`SUM() OVER`), partitioned window `AVG()` and `STDDEV_SAMP()` outlier detection, readmission cohort analysis, and MoM growth.
- **Query Tuning (`06_performance.sql`):** Before/after `EXPLAIN` plans showing full table scan elimination (`ALL` -> `range`), predicate sargability rewrites, and covering index scans (`Using index`).
- **Security & Ops (`07_security_and_admin.sql`):** MySQL 8.0 `CREATE ROLE`, column-level `UPDATE (status, reason)` grants, append-only `payment` grants, `SET DEFAULT ROLE ALL`, and `mysqldump` / `mysqlbinlog` recovery examples.

---

## Sample Query Outputs (from Seeded Dataset)

*Note: Seed dates in `02_seed_data.sql` are anchored dynamically to `CURDATE()` so the dataset remains current regardless of when it is loaded.*

### 1. Low-Stock & Expired Medicines (`05_queries.sql` — Q2)

| medicine_id | medicine_name | manufacturer | stock_quantity | unit_price | expiry_date |
|---:|---|---|---:|---:|---|
| 33 | Tramadol 50mg | Sun Pharma | 232 | 9.00 | `CURDATE() - 30d` (Expired) |
| 12 | Diclofenac 50mg | Novartis | 103 | 4.00 | `CURDATE() - 17d` (Expired) |
| 34 | Clotrimazole Cream | Glenmark | 5 | 65.00 | `CURDATE() + 380d` |
| 5 | Metformin 500mg | USV | 10 | 3.00 | `CURDATE() + 422d` |
| 26 | Insulin Glargine Pen | Sanofi | 5 | 780.00 | `CURDATE() + 670d` |
| 15 | Montelukast 10mg | Cipla | 7 | 13.00 | `CURDATE() + 773d` |
| 40 | Multivitamin | Mankind | 19 | 6.50 | `CURDATE() + 876d` |

### 2. Patients With Zero Appointments (`05_queries.sql` — Q10)

| patient_id | patient_name | phone | registered_on | admission_count |
|---:|---|---|---|---:|
| 200 | Karthik Verma | 9186694155 | `CURDATE() - 179d` | 0 |

### 3. Patient Readmissions Within 30 Days (`05_queries.sql` — Q21)

| patient_id | patient_name | prev_diagnosis | readmission_diagnosis | days_between_stays |
|---:|---|---|---|---:|
| 47 | Sneha Chopra | Gestational diabetes | Gestational diabetes | 5 |
| 173 | Pallavi Nair | Chronic kidney disease | Chronic kidney disease | 9 |
| 152 | Kunal Reddy | Acute appendicitis | Acute appendicitis | 14 |
| 128 | Manoj Reddy | Chemotherapy cycle | Chemotherapy cycle | 16 |
| 61 | Gautam Rao | Acute myocardial infarction | Acute myocardial infarction | 20 |
| 67 | Rina Chopra | Fracture of femur | Fracture of femur | 26 |

### 4. Doctors With No Appointments in Last 90+ Days (`05_queries.sql` — Q28)

| doctor_id | doctor_name | department_name | specialization | inactivity_reason |
|---:|---|---|---|---|
| 30 | Dr. Debashis Chatterjee | Emergency | Emergency Physician | Never had an appointment |
| 26 | Dr. Debashis Banerjee | Oncology | Oncologist | Inactive 90+ days |
| 27 | Dr. Manoj Rao | Oncology | Oncologist | Inactive 90+ days |
| 28 | Dr. Sneha Ghosh | Emergency | Emergency Physician | Inactive 90+ days |
| 29 | Dr. Meera Pillai | Emergency | Emergency Physician | Inactive 90+ days |

---

## Possible Future Improvements

1. **Doctor Shift & Leave Calendar:** Add a `doctor_schedule` table (weekday shifts, start/end hours, leave dates) so `book_appointment` validates against each doctor's actual roster instead of a fixed `09:00–16:40` window.
2. **Itemized Bill Line Table (`bill_item`):** Break `bill.total_amount` into normalized line items (consultation fee, bed charges, pharmacy items, lab orders) to eliminate manual `extra_charges` inputs at discharge.
3. **Insurance Claims & Pre-Authorization:** Add `insurance_policy` and `insurance_claim` tables to track insurer approvals, deductibles, and partial claim rejections.
4. **Table Partitioning:** Range-partition `audit_log` and `appointment` by year/month once row counts exceed tens of millions to keep archival and pruning fast.
5. **Automated Event Scheduler:** Enable a MySQL `EVENT` to flag overdue bills and refresh summary materialized tables nightly.
