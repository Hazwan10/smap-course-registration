-- Updates an installed copy to the three new queries WITHOUT deleting any data.
-- Not needed after a fresh run of smap_all.sql.
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE smap_global;
DROP VIEW IF EXISTS q1_seat_utilisation, q2_under_registered, q3_high_demand,
                    q1_programme_performance, q2_long_class_days, q3_next_semester_demand;
DROP FUNCTION IF EXISTS fn_grade_point;
DELIMITER $$
-- Points from the UTHM Academic Regulations (2018), Table 7. UTHM gives points by mark;
-- only grades are stored here, so each grade uses the middle value of its range (A- is 3.70 to 3.94, so 3.82).
CREATE FUNCTION fn_grade_point(p_grade VARCHAR(2)) RETURNS DECIMAL(3,2) DETERMINISTIC
BEGIN
  RETURN CASE p_grade
    WHEN 'A+' THEN 4.00 WHEN 'A' THEN 4.00 WHEN 'A-' THEN 3.82
    WHEN 'B+' THEN 3.46 WHEN 'B' THEN 3.12 WHEN 'B-' THEN 2.82
    WHEN 'C+' THEN 2.46 WHEN 'C' THEN 2.12 WHEN 'C-' THEN 1.70
    WHEN 'D+' THEN 1.20 WHEN 'D' THEN 1.20 WHEN 'E' THEN 0.00     -- UTHM has no D+, so it counts as D
  END;
END$$
DELIMITER ;

-- [MEMBER 1 - QUERY 1] STRATEGIC : which programmes have the strongest and weakest results?
CREATE VIEW q1_programme_performance AS
  SELECT p.prog_code AS Programme, p.prog_name AS Programme_Name, f.faculty_code AS Faculty, f.site_code AS Site,
         COUNT(DISTINCT s.matric_no) AS Students, COUNT(*) AS Results,
         ROUND(SUM(fn_grade_point(k.grade) * c.credit_hour) / SUM(c.credit_hour), 2) AS Average_Grade_Point,
         ROUND(100 * SUM(k.grade IN ('A+','A','A-')) / COUNT(*), 1) AS Percent_A_Grades,
         ROUND(SUM(fn_grade_point(k.grade) * c.credit_hour) / SUM(c.credit_hour)
             - (SELECT SUM(fn_grade_point(k2.grade) * c2.credit_hour) / SUM(c2.credit_hour)
                  FROM v_completed_course k2
                  JOIN smap_site_a.course c2 ON c2.course_code = k2.course_code), 2) AS Versus_University
    FROM v_completed_course k
    JOIN v_student s ON s.matric_no = k.matric_no
    JOIN smap_site_a.course    c ON c.course_code = k.course_code
    JOIN smap_site_a.programme p ON p.prog_code = s.prog_code
    JOIN smap_site_a.faculty   f ON f.faculty_code = p.faculty_code
   GROUP BY p.prog_code, p.prog_name, f.faculty_code, f.site_code
   ORDER BY Average_Grade_Point DESC, Programme;

-- [MEMBER 1 - QUERY 2] OPERATIONAL : which students have 8 or more class hours in one day?
CREATE VIEW q2_long_class_days AS
  SELECT s.site_code AS Site, s.matric_no AS Matric_No, s.full_name AS Name, s.prog_code AS Programme,
         k.phone_mobile AS Phone, fn_day_name(t.day_no) AS Day, COUNT(*) AS Classes,
         ROUND(SUM(TIME_TO_SEC(TIMEDIFF(t.end_time, t.start_time))) / 3600, 1) AS Class_Hours,
         TIME_FORMAT(MIN(t.start_time), '%H:%i') AS First_Class, TIME_FORMAT(MAX(t.end_time), '%H:%i') AS Last_Class_Ends
    FROM v_student s
    JOIN smap_site_a.student_contact k ON k.matric_no = s.matric_no
    JOIN v_registration r ON r.matric_no = s.matric_no AND r.term_id = 202620271
    JOIN v_class_slot   t ON t.section_id = r.section_id
   WHERE s.student_status = 'ACTIVE'
   GROUP BY s.site_code, s.matric_no, s.full_name, s.prog_code, k.phone_mobile, t.day_no
  HAVING SUM(TIME_TO_SEC(TIMEDIFF(t.end_time, t.start_time))) / 3600 >= 8
   ORDER BY Class_Hours DESC, Matric_No, t.day_no;

-- [MEMBER 2 - QUERY 1] TACTICAL : how many students can take each follow-on course next semester?
CREATE VIEW q3_next_semester_demand AS
  SELECT c.course_code AS Course, c.course_name AS Course_Name, c.faculty_code AS Faculty, p.prereq_code AS Prerequisite,
         COUNT(DISTINCT IF(x.progress = 'PASSED', x.matric_no, NULL)) AS Passed_Prerequisite,
         COUNT(DISTINCT IF(x.progress = 'TAKING', x.matric_no, NULL)) AS Taking_Prerequisite,
         COUNT(DISTINCT x.matric_no) AS Possible_Students,
         COALESCE(o.seats, 0) AS Seats_This_Semester,
         GREATEST(0, COUNT(DISTINCT x.matric_no) - COALESCE(o.seats, 0)) AS Extra_Seats_Needed
    FROM smap_site_a.prerequisite p
    JOIN smap_site_a.course c ON c.course_code = p.course_code
    JOIN (SELECT matric_no, course_code, 'PASSED' AS progress FROM v_completed_course WHERE grade <> 'E'
          UNION ALL
          SELECT matric_no, course_code, 'TAKING' FROM v_registration WHERE term_id = 202620271) x
      ON x.course_code = p.prereq_code
    JOIN v_student s ON s.matric_no = x.matric_no AND s.student_status = 'ACTIVE'
    LEFT JOIN (SELECT course_code, SUM(seat_limit) AS seats FROM v_section
                WHERE term_id = 202620271 GROUP BY course_code) o ON o.course_code = p.course_code
   WHERE NOT EXISTS (SELECT 1 FROM v_registration r                    -- not taking the follow-on course now
                      WHERE r.matric_no = x.matric_no AND r.course_code = p.course_code AND r.term_id = 202620271)
     AND NOT EXISTS (SELECT 1 FROM v_completed_course d                -- and not finished it before
                      WHERE d.matric_no = x.matric_no AND d.course_code = p.course_code)
   GROUP BY c.course_code, c.course_name, c.faculty_code, p.prereq_code, o.seats
   ORDER BY Extra_Seats_Needed DESC, Possible_Students DESC, Course;

GRANT SELECT ON smap_global.q1_programme_performance TO smap_staff;
GRANT SELECT ON smap_global.q2_long_class_days TO smap_staff;
GRANT SELECT ON smap_global.q3_next_semester_demand TO smap_staff;

SELECT 'Queries updated' AS result;
