# SMAP Course Registration (BIW33103 Distributed Database)

Project title no. 8: **High-Concurrency University Course Registration & Timetable System**.
Built with PHP 8 and MariaDB/MySQL. No internet connection is needed during the demo.

## Set up with XAMPP

1. Copy the `smap` folder to `C:\xampp\htdocs\smap`.
2. Start **Apache** and **MySQL** in the XAMPP Control Panel.
3. Load the single script file. In the XAMPP **Shell**:

   ```
   mysql -u root < C:\xampp\htdocs\smap\database\smap_all.sql
   ```

   Add `-p` if your root user has a password. You can also use phpMyAdmin > Import.
4. Open <http://localhost/smap>.

The script deletes and re-creates only these: databases `smap_global`, `smap_site_a`, `smap_site_b`, `smap_site_c`, user `smap_app`, and roles `smap_student`, `smap_staff`, `smap_dba`. Run it again at any time to reset the demo.

If MySQL is not on port 3306, change `app/config.php`.

## Demo accounts (password for all: `Demo@123`)

| Username | Who | Use it to show |
|---|---|---|
| `AI240101` | Year 3 Web Technology student, Site A | 7 registered courses, 19 credits, slip, timetable |
| `AE250101` | Year 2 Electronic student, Site B | Course recommendations (Accept Selected / Reject All) |
| `AN250101` | Year 2 student, Site C | Used by the two-phase commit test |
| `staff01` | Academic office | Sections, registration period, queries, reports |
| `admin` | Database administrator | Fragments, replicas, 2PC, locks, serializability |

Registration is open for 30 days after the script is run. To show the closed page, sign in as `staff01` > Registration Period > **Use official dates (closed)**.

## Distributed design

| Site | Database | Faculties |
|---|---|---|
| A | `smap_site_a` | FSKTM, FPTP, FPTV, PPB, PPUK, plus contact data and login accounts |
| B | `smap_site_b` | FKAAB, FKEE, FKMP |
| C | `smap_site_c` | FTK, FAST (Pagoh) |
| Coordinator | `smap_global` | Global views, procedures, 2PC log |

| Technique | Tables | Why |
|---|---|---|
| Primary horizontal | `student`, `lecturer`, `section` | Each faculty mostly works with its own rows |
| Derived horizontal | `registration`, `completed_course`, `recommendation`, `reg_audit` follow the student. `class_slot` follows the section | A student's page reads one site |
| Vertical | `student` (academic) and `student_contact` (IC, address, phone, Site A only) | Private data is needed less often and is kept in one protected place |
| Full replication | `faculty`, `programme`, `course`, `prerequisite`, `academic_term` | Read very often, changed rarely. Triggers copy from Site A. The copies at B and C are read-only |

**Say this honestly in the presentation:** the three sites are three separate databases on one MySQL server, which is what the rubric asks for ("site schemas A/B/C"). On real separate servers the procedure calls between sites would go through a network link. The two-phase commit is implemented in our own procedures with a log, not with MySQL's built-in XA. The site layout is our design, not UTHM's real architecture.

3NF note: in `registration`, `section_id` determines `course_code` and `term_id`. Both are part of the primary key, so the table is in 3NF (not BCNF). We keep them because the section may be stored at another site.

`student_contact` keeps `district` and `state` next to `postcode`. This is deliberate: students type their own address, and we do not hold an official postcode table, so postcode is not treated as a determinant.

Isolation: the website uses READ COMMITTED with `SELECT ... FOR UPDATE` on the student and section rows. The default REPEATABLE READ also locks index gaps, which caused deadlocks when many students registered together.

## Where each rubric item is

Search the script for `[MEMBER 1`, `[MEMBER 2` or `[MEMBER 3` to find each person's parts.

| Rubric | In `database/smap_all.sql` | On the website |
|---|---|---|
| DDL, constraints, site schemas | Parts 2, 3 | Fragments & Replicas |
| Replication and fragment placement | Parts 4, 5 | Fragments & Replicas (two tests) |
| Distributed records | Part 5 | Fragments & Replicas |
| Transaction control | `two_session_tests.sql` | Locks & Concurrency |
| Serializability | Part 9 | Serializability Test |
| 2PC | Parts 7, 14 | Two-Phase Commit |
| Extra effort (indexes, views, functions, custom errors, roles) | Parts 2, 6, 8, 13 | Different menus for each role |

| | Member 1 | Member 2 | Member 3 |
|---|---|---|---|
| Queries | `q1_programme_performance` (strategic), `q2_long_class_days` (operational) | `q3_next_semester_demand` (tactical), `q4_cross_site` (strategic) | `q5_lecturer_load` (tactical), `q6_peak_time` (operational) |
| Procedures | `sp_register_course`, `sp_drop_course` | `sp_change_section`, `sp_update_address` | `sp_respond_recommendation`, `sp_open_section` |
| Triggers | `trg_student_fragment` (+ `_update`), `trg_reg_credit_limit` | `trg_section_seat_guard`, `trg_reg_audit_add/change/drop` | `trg_slot_room_clash` (+ `_update`, also checks the lecturer), `trg_repl_course_insert/update/delete` |
| Reports (cursor) | `rpt_faculty_summary`, `rpt_class_list` | `rpt_student_statement`, `rpt_credit_exception` | `rpt_course_demand`, `rpt_audit_trail` |

## 10-minute demo order

1. Run `smap_all.sql` and show the self-test output (1 min).
2. `AE250101`: update address, accept recommended courses, add, change section, delete, slip (3 min).
3. `admin` > Fragments & Replicas: run both tests (1.5 min).
4. Two-Phase Commit: Commit, Abort, then Site crash and recovery (1.5 min).
5. Locks & Concurrency: Last-seat race, then Deadlock (1.5 min).
6. Serializability S2 and S3, one query, one report (1.5 min).

## Sample data

All people, IC numbers, phone numbers, class times and registrations are made up. Some course codes and names come from the SMAP manual and registration page; the others are examples. Replace them with real data from your interview if you have it. Do not put real passwords in this system.
