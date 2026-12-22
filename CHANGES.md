# Corrections made to the original project

## Bugs
1. **Deadlocks when many students register together.** `app/core.php`: website connections use READ COMMITTED.
2. **2PC recovery could get stuck** after staff lowered a seat limit. `trg_section_seat_guard` now also counts promised seats (`prepared_op`).
3. **Error 1267 in the MySQL shell** for queries such as `WHERE site_code='A'`. The site code in the nine global views now has a fixed collation.
4. **One failing transaction stopped recovery of all others.** `sp_2pc_recover` logs the failure and continues. `sp_commit_local` no longer uses UPDATE ... JOIN for the seat counter, because MariaDB handlers cannot catch a CHECK error from it.

## Stronger rules
5. Fragmentation rules are also checked on UPDATE (`trg_student_fragment_update`, `trg_section_fragment_update`).
6. Room clashes are also checked on UPDATE, and a lecturer cannot have two classes at once.
7. A course passed with grade C or better cannot be registered again. C- and below may be repeated. **Confirm this grade with your faculty rules**; it is one line in `sp_register_course`.
8. `sp_set_seat_limit` and `sp_set_period` report an error for a section or semester that does not exist.
9. Replicated tables at Sites B and C are read-only (`trg_ro_*`). Change them at Site A.
10. 3NF: a student's name is stored only in `student`, no longer repeated in `account`.

## Queries
11. Three queries that were close to reports were replaced. The member split and management levels are the same.
    - `q1_seat_utilisation` is now `q1_programme_performance` (strategic): average grade point of each programme, compared with the university.
    - `q2_under_registered` is now `q2_long_class_days` (operational): students with 8 or more class hours in one day.
    - `q3_high_demand` is now `q3_next_semester_demand` (tactical): students who could take each follow-on course next semester, compared with the seats.
    - New function `fn_grade_point` changes a grade into points. The points are from Table 7 of the UTHM Academic Regulations (7th edition, June 2018). UTHM gives points by mark, but this system stores only grades, so each grade uses the middle value of its range (A 4.00, A- 3.82, B+ 3.46 ...).

## Not changed
- No exam results page or credit exemption has been added.
