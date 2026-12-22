-- =====================================================================
-- BIW33103 DISTRIBUTED DATABASE - SEM I 2026/2027
-- High-Concurrency University Course Registration & Timetable System
-- (reference system: SMAP Subject Registration)
--
-- SINGLE SCRIPT FILE. Works on MariaDB 10.4+ (XAMPP) and MySQL 8.0.16+.
-- Run as root:   mysql -u root < smap_all.sql      or import in phpMyAdmin
--
-- WARNING: this script DROPS and re-creates the databases smap_site_a,
--          smap_site_b, smap_site_c and smap_global, the database user
--          smap_app and the roles smap_student, smap_staff, smap_dba.
--
-- FRAGMENTATION DESIGN
--   Site A : FSKTM, FPTP, FPTV, PPB, PPUK (+ contact data and accounts)
--   Site B : FKAAB, FKEE, FKMP
--   Site C : FTK, FAST (Pagoh)
--   Primary horizontal : student, lecturer, section   (by faculty site)
--   Derived horizontal : registration, completed_course, recommendation,
--                        reg_audit (follow student); class_slot (follows section)
--   Vertical           : student = academic part (home site)
--                        + student_contact (Site A only)
--   Full replication   : faculty, programme, course, prerequisite,
--                        academic_term (master A, copies at B and C)
--
-- All people and registrations in this file are sample data.
-- CONTENTS  1 Reset  2 Site schemas  3 Coordinator tables  4 Replication
--           5 Data   6 Global layer  7 2PC  8 Procedures  9 Serializability
--           10 Reports  11 Queries  12 Site triggers  13 Security  14 Self-test
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;


-- =====================================================================
-- 1. RESET
-- =====================================================================
DROP DATABASE IF EXISTS smap_global;
DROP DATABASE IF EXISTS smap_site_a;
DROP DATABASE IF EXISTS smap_site_b;
DROP DATABASE IF EXISTS smap_site_c;
DROP USER IF EXISTS 'smap_app'@'localhost';
DROP USER IF EXISTS 'smap_app'@'127.0.0.1';
DROP ROLE IF EXISTS smap_student;
DROP ROLE IF EXISTS smap_staff;
DROP ROLE IF EXISTS smap_dba;


-- =====================================================================
-- 2. SITE SCHEMAS (DDL)
-- =====================================================================

-- ---------------------------------------------------------------------
-- SITE A SCHEMA : smap_site_a   (Computing, management, education and university-wide courses)
-- ---------------------------------------------------------------------
CREATE DATABASE smap_site_a CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE smap_site_a;

-- REPLICATED TABLES (full copy at every site, master copy at Site A) ---
CREATE TABLE faculty (
  faculty_code VARCHAR(6)   NOT NULL,
  faculty_name VARCHAR(100) NOT NULL,
  site_code    CHAR(1)      NOT NULL DEFAULT 'A',
  CONSTRAINT pk_faculty PRIMARY KEY (faculty_code),
  CONSTRAINT uq_faculty_name UNIQUE (faculty_name),
  CONSTRAINT ck_faculty_site CHECK (site_code IN ('A','B','C'))
) ENGINE=InnoDB;

CREATE TABLE programme (
  prog_code    VARCHAR(5)   NOT NULL,
  prog_name    VARCHAR(120) NOT NULL,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_programme PRIMARY KEY (prog_code),
  CONSTRAINT fk_programme_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE course (
  course_code  VARCHAR(8)   NOT NULL,
  course_name  VARCHAR(100) NOT NULL,
  credit_hour  TINYINT      NOT NULL DEFAULT 3,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_course PRIMARY KEY (course_code),
  CONSTRAINT fk_course_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code),
  CONSTRAINT ck_course_credit CHECK (credit_hour BETWEEN 1 AND 12)
) ENGINE=InnoDB;

CREATE TABLE prerequisite (
  course_code VARCHAR(8) NOT NULL,
  prereq_code VARCHAR(8) NOT NULL,
  CONSTRAINT pk_prerequisite PRIMARY KEY (course_code, prereq_code),
  CONSTRAINT fk_prereq_course FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_prereq_needed FOREIGN KEY (prereq_code) REFERENCES course (course_code)
) ENGINE=InnoDB;

CREATE TABLE academic_term (
  term_id       INT      NOT NULL,
  session_code  CHAR(8)  NOT NULL,
  semester      TINYINT  NOT NULL,
  reg_start     DATETIME NOT NULL,
  reg_end       DATETIME NOT NULL,
  adddrop_start DATETIME NOT NULL,
  adddrop_end   DATETIME NOT NULL,
  change_start  DATETIME NOT NULL,
  change_end    DATETIME NOT NULL,
  min_credit    TINYINT  NOT NULL DEFAULT 12,
  max_credit    TINYINT  NOT NULL DEFAULT 20,
  CONSTRAINT pk_term PRIMARY KEY (term_id),
  CONSTRAINT uq_term UNIQUE (session_code, semester),
  CONSTRAINT ck_term_semester CHECK (semester IN (1,2,3)),
  CONSTRAINT ck_term_reg    CHECK (reg_start < reg_end),
  CONSTRAINT ck_term_add    CHECK (adddrop_start < adddrop_end),
  CONSTRAINT ck_term_change CHECK (change_start < change_end),
  CONSTRAINT ck_term_credit CHECK (min_credit <= max_credit)
) ENGINE=InnoDB;

-- HORIZONTAL FRAGMENTS (rows that belong to the faculties of Site A) ---
CREATE TABLE student (              -- vertical part 1: academic attributes
  matric_no        VARCHAR(10)  NOT NULL,
  full_name        VARCHAR(100) NOT NULL,
  prog_code        VARCHAR(5)   NOT NULL,
  year_of_study    TINYINT      NOT NULL DEFAULT 1,
  credits_obtained SMALLINT     NOT NULL DEFAULT 0,
  student_status   VARCHAR(10)  NOT NULL DEFAULT 'ACTIVE',
  CONSTRAINT pk_student PRIMARY KEY (matric_no),
  CONSTRAINT fk_student_programme FOREIGN KEY (prog_code) REFERENCES programme (prog_code),
  CONSTRAINT ck_student_year   CHECK (year_of_study BETWEEN 1 AND 6),
  CONSTRAINT ck_student_credit CHECK (credits_obtained >= 0),
  CONSTRAINT ck_student_status CHECK (student_status IN ('ACTIVE','DEFERRED','GRADUATED'))
) ENGINE=InnoDB;

CREATE TABLE lecturer (
  staff_no      VARCHAR(8)   NOT NULL,
  lecturer_name VARCHAR(100) NOT NULL,
  faculty_code  VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_lecturer PRIMARY KEY (staff_no),
  CONSTRAINT fk_lecturer_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE section (
  section_id  INT        NOT NULL,
  term_id     INT        NOT NULL,
  course_code VARCHAR(8) NOT NULL,
  section_no  TINYINT    NOT NULL,
  staff_no    VARCHAR(8) NOT NULL,
  seat_limit  SMALLINT   NOT NULL DEFAULT 30,
  seat_taken  SMALLINT   NOT NULL DEFAULT 0,
  CONSTRAINT pk_section PRIMARY KEY (section_id),
  CONSTRAINT uq_section UNIQUE (term_id, course_code, section_no),
  CONSTRAINT fk_section_term     FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_section_course   FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_section_lecturer FOREIGN KEY (staff_no)    REFERENCES lecturer (staff_no),
  CONSTRAINT ck_section_site  CHECK (section_id BETWEEN 100001 AND 199999),  -- id range = site
  CONSTRAINT ck_section_limit CHECK (seat_limit > 0),
  CONSTRAINT ck_section_seat  CHECK (seat_taken >= 0 AND seat_taken <= seat_limit)
) ENGINE=InnoDB;

CREATE TABLE class_slot (           -- derived fragment: follows section
  section_id INT         NOT NULL,
  day_no     TINYINT     NOT NULL,
  start_time TIME        NOT NULL,
  end_time   TIME        NOT NULL,
  room       VARCHAR(20) NOT NULL,
  CONSTRAINT pk_class_slot PRIMARY KEY (section_id, day_no, start_time),
  CONSTRAINT fk_slot_section FOREIGN KEY (section_id) REFERENCES section (section_id) ON DELETE CASCADE,
  CONSTRAINT ck_slot_day  CHECK (day_no BETWEEN 1 AND 7),
  CONSTRAINT ck_slot_time CHECK (start_time < end_time)
) ENGINE=InnoDB;

CREATE TABLE registration (         -- derived fragment: follows student
  matric_no     VARCHAR(10) NOT NULL,
  term_id       INT         NOT NULL,
  course_code   VARCHAR(8)  NOT NULL,
  section_id    INT         NOT NULL,   -- may point to a section at ANOTHER site
  course_status VARCHAR(4)  NULL,
  reg_status    VARCHAR(4)  NOT NULL DEFAULT 'DT',
  registered_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_registration PRIMARY KEY (matric_no, term_id, course_code),
  CONSTRAINT fk_reg_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_reg_term    FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_reg_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_reg_course_status CHECK (course_status IS NULL OR course_status IN ('HS','UM','UG')),
  CONSTRAINT ck_reg_status CHECK (reg_status IN ('DT','TD'))
) ENGINE=InnoDB;

CREATE TABLE completed_course (
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  grade       VARCHAR(2)  NOT NULL,
  CONSTRAINT pk_completed PRIMARY KEY (matric_no, course_code),
  CONSTRAINT fk_completed_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_completed_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_completed_grade CHECK (grade IN ('A+','A','A-','B+','B','B-','C+','C','C-','D+','D','E'))
) ENGINE=InnoDB;

CREATE TABLE recommendation (
  matric_no  VARCHAR(10) NOT NULL,
  section_id INT         NOT NULL,
  decision   VARCHAR(10) NOT NULL DEFAULT 'PENDING',
  CONSTRAINT pk_recommendation PRIMARY KEY (matric_no, section_id),
  CONSTRAINT fk_recommend_student FOREIGN KEY (matric_no) REFERENCES student (matric_no),
  CONSTRAINT ck_recommend CHECK (decision IN ('PENDING','ACCEPTED','REJECTED','FAILED'))
) ENGINE=InnoDB;

CREATE TABLE reg_audit (
  audit_id    INT         NOT NULL AUTO_INCREMENT,
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  section_id  INT         NOT NULL,
  action      VARCHAR(6)  NOT NULL,
  changed_at  DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_audit PRIMARY KEY (audit_id),
  CONSTRAINT ck_audit_action CHECK (action IN ('ADD','DROP','CHANGE'))
) ENGINE=InnoDB;

CREATE TABLE prepared_op (          -- participant's stable storage for 2PC
  gtid        VARCHAR(50) NOT NULL,
  op_type     VARCHAR(10) NOT NULL,
  section_id  INT         NOT NULL,
  matric_no   VARCHAR(10) NULL,
  term_id     INT         NULL,
  course_code VARCHAR(8)  NULL,
  prepared_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_prepared PRIMARY KEY (gtid, op_type),
  CONSTRAINT ck_prepared CHECK (op_type IN ('SEAT_TAKE','SEAT_FREE','REG_ADD','REG_DROP','REG_MOVE'))
) ENGINE=InnoDB;

-- Indexes for the most frequent access paths (optimisation)
CREATE INDEX ix_section_course ON section (course_code, term_id);
CREATE INDEX ix_slot_room      ON class_slot (room, day_no, start_time);
CREATE INDEX ix_reg_section    ON registration (section_id);
CREATE INDEX ix_audit_time     ON reg_audit (changed_at);
CREATE INDEX ix_prepared_seat  ON prepared_op (section_id, op_type);
CREATE INDEX ix_prepared_reg   ON prepared_op (matric_no, term_id);

-- ---------------------------------------------------------------------
-- SITE B SCHEMA : smap_site_b   (Engineering faculties)
-- ---------------------------------------------------------------------
CREATE DATABASE smap_site_b CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE smap_site_b;

-- REPLICATED TABLES (full copy at every site, master copy at Site A) ---
CREATE TABLE faculty (
  faculty_code VARCHAR(6)   NOT NULL,
  faculty_name VARCHAR(100) NOT NULL,
  site_code    CHAR(1)      NOT NULL DEFAULT 'A',
  CONSTRAINT pk_faculty PRIMARY KEY (faculty_code),
  CONSTRAINT uq_faculty_name UNIQUE (faculty_name),
  CONSTRAINT ck_faculty_site CHECK (site_code IN ('A','B','C'))
) ENGINE=InnoDB;

CREATE TABLE programme (
  prog_code    VARCHAR(5)   NOT NULL,
  prog_name    VARCHAR(120) NOT NULL,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_programme PRIMARY KEY (prog_code),
  CONSTRAINT fk_programme_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE course (
  course_code  VARCHAR(8)   NOT NULL,
  course_name  VARCHAR(100) NOT NULL,
  credit_hour  TINYINT      NOT NULL DEFAULT 3,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_course PRIMARY KEY (course_code),
  CONSTRAINT fk_course_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code),
  CONSTRAINT ck_course_credit CHECK (credit_hour BETWEEN 1 AND 12)
) ENGINE=InnoDB;

CREATE TABLE prerequisite (
  course_code VARCHAR(8) NOT NULL,
  prereq_code VARCHAR(8) NOT NULL,
  CONSTRAINT pk_prerequisite PRIMARY KEY (course_code, prereq_code),
  CONSTRAINT fk_prereq_course FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_prereq_needed FOREIGN KEY (prereq_code) REFERENCES course (course_code)
) ENGINE=InnoDB;

CREATE TABLE academic_term (
  term_id       INT      NOT NULL,
  session_code  CHAR(8)  NOT NULL,
  semester      TINYINT  NOT NULL,
  reg_start     DATETIME NOT NULL,
  reg_end       DATETIME NOT NULL,
  adddrop_start DATETIME NOT NULL,
  adddrop_end   DATETIME NOT NULL,
  change_start  DATETIME NOT NULL,
  change_end    DATETIME NOT NULL,
  min_credit    TINYINT  NOT NULL DEFAULT 12,
  max_credit    TINYINT  NOT NULL DEFAULT 20,
  CONSTRAINT pk_term PRIMARY KEY (term_id),
  CONSTRAINT uq_term UNIQUE (session_code, semester),
  CONSTRAINT ck_term_semester CHECK (semester IN (1,2,3)),
  CONSTRAINT ck_term_reg    CHECK (reg_start < reg_end),
  CONSTRAINT ck_term_add    CHECK (adddrop_start < adddrop_end),
  CONSTRAINT ck_term_change CHECK (change_start < change_end),
  CONSTRAINT ck_term_credit CHECK (min_credit <= max_credit)
) ENGINE=InnoDB;

-- HORIZONTAL FRAGMENTS (rows that belong to the faculties of Site B) ---
CREATE TABLE student (              -- vertical part 1: academic attributes
  matric_no        VARCHAR(10)  NOT NULL,
  full_name        VARCHAR(100) NOT NULL,
  prog_code        VARCHAR(5)   NOT NULL,
  year_of_study    TINYINT      NOT NULL DEFAULT 1,
  credits_obtained SMALLINT     NOT NULL DEFAULT 0,
  student_status   VARCHAR(10)  NOT NULL DEFAULT 'ACTIVE',
  CONSTRAINT pk_student PRIMARY KEY (matric_no),
  CONSTRAINT fk_student_programme FOREIGN KEY (prog_code) REFERENCES programme (prog_code),
  CONSTRAINT ck_student_year   CHECK (year_of_study BETWEEN 1 AND 6),
  CONSTRAINT ck_student_credit CHECK (credits_obtained >= 0),
  CONSTRAINT ck_student_status CHECK (student_status IN ('ACTIVE','DEFERRED','GRADUATED'))
) ENGINE=InnoDB;

CREATE TABLE lecturer (
  staff_no      VARCHAR(8)   NOT NULL,
  lecturer_name VARCHAR(100) NOT NULL,
  faculty_code  VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_lecturer PRIMARY KEY (staff_no),
  CONSTRAINT fk_lecturer_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE section (
  section_id  INT        NOT NULL,
  term_id     INT        NOT NULL,
  course_code VARCHAR(8) NOT NULL,
  section_no  TINYINT    NOT NULL,
  staff_no    VARCHAR(8) NOT NULL,
  seat_limit  SMALLINT   NOT NULL DEFAULT 30,
  seat_taken  SMALLINT   NOT NULL DEFAULT 0,
  CONSTRAINT pk_section PRIMARY KEY (section_id),
  CONSTRAINT uq_section UNIQUE (term_id, course_code, section_no),
  CONSTRAINT fk_section_term     FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_section_course   FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_section_lecturer FOREIGN KEY (staff_no)    REFERENCES lecturer (staff_no),
  CONSTRAINT ck_section_site  CHECK (section_id BETWEEN 200001 AND 299999),  -- id range = site
  CONSTRAINT ck_section_limit CHECK (seat_limit > 0),
  CONSTRAINT ck_section_seat  CHECK (seat_taken >= 0 AND seat_taken <= seat_limit)
) ENGINE=InnoDB;

CREATE TABLE class_slot (           -- derived fragment: follows section
  section_id INT         NOT NULL,
  day_no     TINYINT     NOT NULL,
  start_time TIME        NOT NULL,
  end_time   TIME        NOT NULL,
  room       VARCHAR(20) NOT NULL,
  CONSTRAINT pk_class_slot PRIMARY KEY (section_id, day_no, start_time),
  CONSTRAINT fk_slot_section FOREIGN KEY (section_id) REFERENCES section (section_id) ON DELETE CASCADE,
  CONSTRAINT ck_slot_day  CHECK (day_no BETWEEN 1 AND 7),
  CONSTRAINT ck_slot_time CHECK (start_time < end_time)
) ENGINE=InnoDB;

CREATE TABLE registration (         -- derived fragment: follows student
  matric_no     VARCHAR(10) NOT NULL,
  term_id       INT         NOT NULL,
  course_code   VARCHAR(8)  NOT NULL,
  section_id    INT         NOT NULL,   -- may point to a section at ANOTHER site
  course_status VARCHAR(4)  NULL,
  reg_status    VARCHAR(4)  NOT NULL DEFAULT 'DT',
  registered_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_registration PRIMARY KEY (matric_no, term_id, course_code),
  CONSTRAINT fk_reg_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_reg_term    FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_reg_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_reg_course_status CHECK (course_status IS NULL OR course_status IN ('HS','UM','UG')),
  CONSTRAINT ck_reg_status CHECK (reg_status IN ('DT','TD'))
) ENGINE=InnoDB;

CREATE TABLE completed_course (
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  grade       VARCHAR(2)  NOT NULL,
  CONSTRAINT pk_completed PRIMARY KEY (matric_no, course_code),
  CONSTRAINT fk_completed_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_completed_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_completed_grade CHECK (grade IN ('A+','A','A-','B+','B','B-','C+','C','C-','D+','D','E'))
) ENGINE=InnoDB;

CREATE TABLE recommendation (
  matric_no  VARCHAR(10) NOT NULL,
  section_id INT         NOT NULL,
  decision   VARCHAR(10) NOT NULL DEFAULT 'PENDING',
  CONSTRAINT pk_recommendation PRIMARY KEY (matric_no, section_id),
  CONSTRAINT fk_recommend_student FOREIGN KEY (matric_no) REFERENCES student (matric_no),
  CONSTRAINT ck_recommend CHECK (decision IN ('PENDING','ACCEPTED','REJECTED','FAILED'))
) ENGINE=InnoDB;

CREATE TABLE reg_audit (
  audit_id    INT         NOT NULL AUTO_INCREMENT,
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  section_id  INT         NOT NULL,
  action      VARCHAR(6)  NOT NULL,
  changed_at  DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_audit PRIMARY KEY (audit_id),
  CONSTRAINT ck_audit_action CHECK (action IN ('ADD','DROP','CHANGE'))
) ENGINE=InnoDB;

CREATE TABLE prepared_op (          -- participant's stable storage for 2PC
  gtid        VARCHAR(50) NOT NULL,
  op_type     VARCHAR(10) NOT NULL,
  section_id  INT         NOT NULL,
  matric_no   VARCHAR(10) NULL,
  term_id     INT         NULL,
  course_code VARCHAR(8)  NULL,
  prepared_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_prepared PRIMARY KEY (gtid, op_type),
  CONSTRAINT ck_prepared CHECK (op_type IN ('SEAT_TAKE','SEAT_FREE','REG_ADD','REG_DROP','REG_MOVE'))
) ENGINE=InnoDB;

-- Indexes for the most frequent access paths (optimisation)
CREATE INDEX ix_section_course ON section (course_code, term_id);
CREATE INDEX ix_slot_room      ON class_slot (room, day_no, start_time);
CREATE INDEX ix_reg_section    ON registration (section_id);
CREATE INDEX ix_audit_time     ON reg_audit (changed_at);
CREATE INDEX ix_prepared_seat  ON prepared_op (section_id, op_type);
CREATE INDEX ix_prepared_reg   ON prepared_op (matric_no, term_id);

-- ---------------------------------------------------------------------
-- SITE C SCHEMA : smap_site_c   (Pagoh campus faculties)
-- ---------------------------------------------------------------------
CREATE DATABASE smap_site_c CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE smap_site_c;

-- REPLICATED TABLES (full copy at every site, master copy at Site A) ---
CREATE TABLE faculty (
  faculty_code VARCHAR(6)   NOT NULL,
  faculty_name VARCHAR(100) NOT NULL,
  site_code    CHAR(1)      NOT NULL DEFAULT 'A',
  CONSTRAINT pk_faculty PRIMARY KEY (faculty_code),
  CONSTRAINT uq_faculty_name UNIQUE (faculty_name),
  CONSTRAINT ck_faculty_site CHECK (site_code IN ('A','B','C'))
) ENGINE=InnoDB;

CREATE TABLE programme (
  prog_code    VARCHAR(5)   NOT NULL,
  prog_name    VARCHAR(120) NOT NULL,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_programme PRIMARY KEY (prog_code),
  CONSTRAINT fk_programme_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE course (
  course_code  VARCHAR(8)   NOT NULL,
  course_name  VARCHAR(100) NOT NULL,
  credit_hour  TINYINT      NOT NULL DEFAULT 3,
  faculty_code VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_course PRIMARY KEY (course_code),
  CONSTRAINT fk_course_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code),
  CONSTRAINT ck_course_credit CHECK (credit_hour BETWEEN 1 AND 12)
) ENGINE=InnoDB;

CREATE TABLE prerequisite (
  course_code VARCHAR(8) NOT NULL,
  prereq_code VARCHAR(8) NOT NULL,
  CONSTRAINT pk_prerequisite PRIMARY KEY (course_code, prereq_code),
  CONSTRAINT fk_prereq_course FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_prereq_needed FOREIGN KEY (prereq_code) REFERENCES course (course_code)
) ENGINE=InnoDB;

CREATE TABLE academic_term (
  term_id       INT      NOT NULL,
  session_code  CHAR(8)  NOT NULL,
  semester      TINYINT  NOT NULL,
  reg_start     DATETIME NOT NULL,
  reg_end       DATETIME NOT NULL,
  adddrop_start DATETIME NOT NULL,
  adddrop_end   DATETIME NOT NULL,
  change_start  DATETIME NOT NULL,
  change_end    DATETIME NOT NULL,
  min_credit    TINYINT  NOT NULL DEFAULT 12,
  max_credit    TINYINT  NOT NULL DEFAULT 20,
  CONSTRAINT pk_term PRIMARY KEY (term_id),
  CONSTRAINT uq_term UNIQUE (session_code, semester),
  CONSTRAINT ck_term_semester CHECK (semester IN (1,2,3)),
  CONSTRAINT ck_term_reg    CHECK (reg_start < reg_end),
  CONSTRAINT ck_term_add    CHECK (adddrop_start < adddrop_end),
  CONSTRAINT ck_term_change CHECK (change_start < change_end),
  CONSTRAINT ck_term_credit CHECK (min_credit <= max_credit)
) ENGINE=InnoDB;

-- HORIZONTAL FRAGMENTS (rows that belong to the faculties of Site C) ---
CREATE TABLE student (              -- vertical part 1: academic attributes
  matric_no        VARCHAR(10)  NOT NULL,
  full_name        VARCHAR(100) NOT NULL,
  prog_code        VARCHAR(5)   NOT NULL,
  year_of_study    TINYINT      NOT NULL DEFAULT 1,
  credits_obtained SMALLINT     NOT NULL DEFAULT 0,
  student_status   VARCHAR(10)  NOT NULL DEFAULT 'ACTIVE',
  CONSTRAINT pk_student PRIMARY KEY (matric_no),
  CONSTRAINT fk_student_programme FOREIGN KEY (prog_code) REFERENCES programme (prog_code),
  CONSTRAINT ck_student_year   CHECK (year_of_study BETWEEN 1 AND 6),
  CONSTRAINT ck_student_credit CHECK (credits_obtained >= 0),
  CONSTRAINT ck_student_status CHECK (student_status IN ('ACTIVE','DEFERRED','GRADUATED'))
) ENGINE=InnoDB;

CREATE TABLE lecturer (
  staff_no      VARCHAR(8)   NOT NULL,
  lecturer_name VARCHAR(100) NOT NULL,
  faculty_code  VARCHAR(6)   NOT NULL,
  CONSTRAINT pk_lecturer PRIMARY KEY (staff_no),
  CONSTRAINT fk_lecturer_faculty FOREIGN KEY (faculty_code) REFERENCES faculty (faculty_code)
) ENGINE=InnoDB;

CREATE TABLE section (
  section_id  INT        NOT NULL,
  term_id     INT        NOT NULL,
  course_code VARCHAR(8) NOT NULL,
  section_no  TINYINT    NOT NULL,
  staff_no    VARCHAR(8) NOT NULL,
  seat_limit  SMALLINT   NOT NULL DEFAULT 30,
  seat_taken  SMALLINT   NOT NULL DEFAULT 0,
  CONSTRAINT pk_section PRIMARY KEY (section_id),
  CONSTRAINT uq_section UNIQUE (term_id, course_code, section_no),
  CONSTRAINT fk_section_term     FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_section_course   FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT fk_section_lecturer FOREIGN KEY (staff_no)    REFERENCES lecturer (staff_no),
  CONSTRAINT ck_section_site  CHECK (section_id BETWEEN 300001 AND 399999),  -- id range = site
  CONSTRAINT ck_section_limit CHECK (seat_limit > 0),
  CONSTRAINT ck_section_seat  CHECK (seat_taken >= 0 AND seat_taken <= seat_limit)
) ENGINE=InnoDB;

CREATE TABLE class_slot (           -- derived fragment: follows section
  section_id INT         NOT NULL,
  day_no     TINYINT     NOT NULL,
  start_time TIME        NOT NULL,
  end_time   TIME        NOT NULL,
  room       VARCHAR(20) NOT NULL,
  CONSTRAINT pk_class_slot PRIMARY KEY (section_id, day_no, start_time),
  CONSTRAINT fk_slot_section FOREIGN KEY (section_id) REFERENCES section (section_id) ON DELETE CASCADE,
  CONSTRAINT ck_slot_day  CHECK (day_no BETWEEN 1 AND 7),
  CONSTRAINT ck_slot_time CHECK (start_time < end_time)
) ENGINE=InnoDB;

CREATE TABLE registration (         -- derived fragment: follows student
  matric_no     VARCHAR(10) NOT NULL,
  term_id       INT         NOT NULL,
  course_code   VARCHAR(8)  NOT NULL,
  section_id    INT         NOT NULL,   -- may point to a section at ANOTHER site
  course_status VARCHAR(4)  NULL,
  reg_status    VARCHAR(4)  NOT NULL DEFAULT 'DT',
  registered_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_registration PRIMARY KEY (matric_no, term_id, course_code),
  CONSTRAINT fk_reg_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_reg_term    FOREIGN KEY (term_id)     REFERENCES academic_term (term_id),
  CONSTRAINT fk_reg_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_reg_course_status CHECK (course_status IS NULL OR course_status IN ('HS','UM','UG')),
  CONSTRAINT ck_reg_status CHECK (reg_status IN ('DT','TD'))
) ENGINE=InnoDB;

CREATE TABLE completed_course (
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  grade       VARCHAR(2)  NOT NULL,
  CONSTRAINT pk_completed PRIMARY KEY (matric_no, course_code),
  CONSTRAINT fk_completed_student FOREIGN KEY (matric_no)   REFERENCES student (matric_no),
  CONSTRAINT fk_completed_course  FOREIGN KEY (course_code) REFERENCES course (course_code),
  CONSTRAINT ck_completed_grade CHECK (grade IN ('A+','A','A-','B+','B','B-','C+','C','C-','D+','D','E'))
) ENGINE=InnoDB;

CREATE TABLE recommendation (
  matric_no  VARCHAR(10) NOT NULL,
  section_id INT         NOT NULL,
  decision   VARCHAR(10) NOT NULL DEFAULT 'PENDING',
  CONSTRAINT pk_recommendation PRIMARY KEY (matric_no, section_id),
  CONSTRAINT fk_recommend_student FOREIGN KEY (matric_no) REFERENCES student (matric_no),
  CONSTRAINT ck_recommend CHECK (decision IN ('PENDING','ACCEPTED','REJECTED','FAILED'))
) ENGINE=InnoDB;

CREATE TABLE reg_audit (
  audit_id    INT         NOT NULL AUTO_INCREMENT,
  matric_no   VARCHAR(10) NOT NULL,
  course_code VARCHAR(8)  NOT NULL,
  section_id  INT         NOT NULL,
  action      VARCHAR(6)  NOT NULL,
  changed_at  DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_audit PRIMARY KEY (audit_id),
  CONSTRAINT ck_audit_action CHECK (action IN ('ADD','DROP','CHANGE'))
) ENGINE=InnoDB;

CREATE TABLE prepared_op (          -- participant's stable storage for 2PC
  gtid        VARCHAR(50) NOT NULL,
  op_type     VARCHAR(10) NOT NULL,
  section_id  INT         NOT NULL,
  matric_no   VARCHAR(10) NULL,
  term_id     INT         NULL,
  course_code VARCHAR(8)  NULL,
  prepared_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT pk_prepared PRIMARY KEY (gtid, op_type),
  CONSTRAINT ck_prepared CHECK (op_type IN ('SEAT_TAKE','SEAT_FREE','REG_ADD','REG_DROP','REG_MOVE'))
) ENGINE=InnoDB;

-- Indexes for the most frequent access paths (optimisation)
CREATE INDEX ix_section_course ON section (course_code, term_id);
CREATE INDEX ix_slot_room      ON class_slot (room, day_no, start_time);
CREATE INDEX ix_reg_section    ON registration (section_id);
CREATE INDEX ix_audit_time     ON reg_audit (changed_at);
CREATE INDEX ix_prepared_seat  ON prepared_op (section_id, op_type);
CREATE INDEX ix_prepared_reg   ON prepared_op (matric_no, term_id);


-- SITE A ONLY : vertical fragment 2 of student, and the login accounts
USE smap_site_a;
CREATE TABLE student_contact (
  matric_no          VARCHAR(10)  NOT NULL,
  ic_no              VARCHAR(14)  NOT NULL,
  address1           VARCHAR(100) NOT NULL DEFAULT '',
  address2           VARCHAR(100) NOT NULL DEFAULT '',
  address3           VARCHAR(100) NOT NULL DEFAULT '',
  postcode           VARCHAR(10)  NOT NULL DEFAULT '',
  district           VARCHAR(50)  NOT NULL DEFAULT '',
  state              VARCHAR(30)  NOT NULL DEFAULT 'JOHOR',
  phone_house        VARCHAR(20)  NOT NULL DEFAULT '',
  phone_mobile       VARCHAR(20)  NOT NULL DEFAULT '',
  alt_email          VARCHAR(50)  NOT NULL DEFAULT '',
  address_updated_at DATETIME     NULL,
  CONSTRAINT pk_contact PRIMARY KEY (matric_no),
  CONSTRAINT uq_contact_ic UNIQUE (ic_no)
) ENGINE=InnoDB;
CREATE TABLE account (
  username      VARCHAR(20)  NOT NULL,
  password_hash VARCHAR(255) NOT NULL,
  role          VARCHAR(10)  NOT NULL DEFAULT 'STUDENT',
  matric_no     VARCHAR(10)  NULL,
  display_name  VARCHAR(100) NULL,        -- staff only; a student's name is read from student (3NF)
  CONSTRAINT pk_account PRIMARY KEY (username),
  CONSTRAINT uq_account_matric UNIQUE (matric_no),
  CONSTRAINT fk_account_contact FOREIGN KEY (matric_no) REFERENCES student_contact (matric_no),
  CONSTRAINT ck_account_role CHECK (role IN ('STUDENT','STAFF','ADMIN')),
  CONSTRAINT ck_account_matric CHECK ((role = 'STUDENT') = (matric_no IS NOT NULL)),
  CONSTRAINT ck_account_name   CHECK ((role = 'STUDENT') = (display_name IS NULL))
) ENGINE=InnoDB;


-- =====================================================================
-- 3. COORDINATOR SCHEMA : smap_global
-- =====================================================================
CREATE DATABASE smap_global CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE smap_global;
CREATE TABLE site (
  site_code   CHAR(1)      NOT NULL PRIMARY KEY,
  schema_name VARCHAR(30)  NOT NULL UNIQUE,
  site_name   VARCHAR(100) NOT NULL
) ENGINE=InnoDB;
CREATE TABLE tpc_transaction (
  gtid        VARCHAR(50)  NOT NULL PRIMARY KEY,
  kind        VARCHAR(10)  NOT NULL,
  matric_no   VARCHAR(10)  NOT NULL,
  term_id     INT          NOT NULL,
  course_code VARCHAR(8)   NOT NULL,
  section_new INT          NULL,
  section_old INT          NULL,
  state       VARCHAR(12)  NOT NULL DEFAULT 'PREPARING',
  reason      VARCHAR(255) NULL,
  started_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  ended_at    DATETIME     NULL,
  CONSTRAINT ck_tpc_kind  CHECK (kind IN ('ADD','DROP','MOVE')),
  CONSTRAINT ck_tpc_state CHECK (state IN ('PREPARING','COMMITTING','ABORTING','COMMITTED','ABORTED')),
  INDEX ix_tpc_state (state)
) ENGINE=InnoDB;
CREATE TABLE tpc_participant (
  gtid      VARCHAR(50) NOT NULL,
  site_code CHAR(1)     NOT NULL,
  vote      VARCHAR(4)  NOT NULL DEFAULT 'NONE',
  state     VARCHAR(10) NOT NULL DEFAULT 'WORKING',
  PRIMARY KEY (gtid, site_code),
  FOREIGN KEY (gtid) REFERENCES tpc_transaction (gtid) ON DELETE CASCADE,
  FOREIGN KEY (site_code) REFERENCES site (site_code),
  CONSTRAINT ck_part_vote  CHECK (vote IN ('NONE','YES','NO')),
  CONSTRAINT ck_part_state CHECK (state IN ('WORKING','PREPARED','COMMITTED','ABORTED'))
) ENGINE=InnoDB;
CREATE TABLE tpc_log (
  log_id    INT          NOT NULL AUTO_INCREMENT PRIMARY KEY,
  gtid      VARCHAR(50)  NOT NULL,
  logged_at DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  node      VARCHAR(20)  NOT NULL,
  phase     VARCHAR(12)  NOT NULL,
  message   VARCHAR(255) NOT NULL,
  FOREIGN KEY (gtid) REFERENCES tpc_transaction (gtid) ON DELETE CASCADE
) ENGINE=InnoDB;
CREATE TABLE schedule (
  schedule_id INT          NOT NULL AUTO_INCREMENT PRIMARY KEY,
  title       VARCHAR(100) NOT NULL,
  story       VARCHAR(255) NOT NULL DEFAULT ''
) ENGINE=InnoDB;
CREATE TABLE schedule_op (
  schedule_id INT         NOT NULL,
  step        INT         NOT NULL,
  txn         TINYINT     NOT NULL,
  action      CHAR(1)     NOT NULL,
  item        VARCHAR(10) NOT NULL,
  PRIMARY KEY (schedule_id, step),
  FOREIGN KEY (schedule_id) REFERENCES schedule (schedule_id) ON DELETE CASCADE,
  CONSTRAINT ck_op_action CHECK (action IN ('R','W'))
) ENGINE=InnoDB;
-- edges of the precedence graph
CREATE VIEW v_conflict_edge AS
  SELECT a.schedule_id, a.txn AS from_txn, b.txn AS to_txn,
         GROUP_CONCAT(CONCAT(a.action,a.txn,'(',a.item,') before ',b.action,b.txn,'(',b.item,')') ORDER BY a.step, b.step SEPARATOR '; ') AS why
    FROM schedule_op a
    JOIN schedule_op b ON b.schedule_id = a.schedule_id AND b.step > a.step AND b.item = a.item AND b.txn <> a.txn
                      AND (a.action = 'W' OR b.action = 'W')
   GROUP BY a.schedule_id, a.txn, b.txn;

INSERT INTO site (site_code, schema_name, site_name) VALUES
('A','smap_site_a','Site A - Parit Raja (Computing, Management, University-wide)'),
('B','smap_site_b','Site B - Parit Raja (Engineering)'),
('C','smap_site_c','Site C - Pagoh');

INSERT INTO schedule (schedule_id, title, story) VALUES
(1,'S1 - Interleaved but safe','T2 only uses section X after T1 has finished writing it'),
(2,'S2 - Lost update (overbooking)','Both students read the seat counter X before either one writes it'),
(3,'S3 - Blind writes: view but not conflict serializable','T2 and T3 overwrite X without reading it'),
(4,'S4 - Change section with a circular wait','T1 moves X to Y while T2 moves Y to X'),
(5,'S5 - Three registrations, conflict serializable','Three students touch sections X, Y and Z');

INSERT INTO schedule_op (schedule_id, step, txn, action, item) VALUES
(1,1,1,'R','X'),
(1,2,1,'W','X'),
(1,3,2,'R','X'),
(1,4,1,'R','Y'),
(1,5,2,'W','X'),
(1,6,1,'W','Y'),
(2,1,1,'R','X'),
(2,2,2,'R','X'),
(2,3,1,'W','X'),
(2,4,2,'W','X'),
(3,1,1,'R','X'),
(3,2,2,'W','X'),
(3,3,1,'W','X'),
(3,4,3,'W','X'),
(4,1,1,'R','X'),
(4,2,2,'R','Y'),
(4,3,1,'W','Y'),
(4,4,2,'W','X'),
(5,1,1,'R','X'),
(5,2,1,'W','X'),
(5,3,2,'R','Y'),
(5,4,3,'R','X'),
(5,5,2,'W','Y'),
(5,6,1,'R','Z'),
(5,7,3,'R','Y'),
(5,8,3,'W','X'),
(5,9,1,'W','Z');


-- =====================================================================
-- 4. REPLICATION TRIGGERS AND FRAGMENTATION GUARDS
-- =====================================================================
-- Synchronous master-slave replication: a write at Site A and its copies
-- at B and C succeed or fail together, in one transaction.
USE smap_site_a;
DELIMITER $$
CREATE TRIGGER trg_repl_faculty_insert AFTER INSERT ON faculty FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  INSERT INTO smap_site_b.faculty (faculty_code, faculty_name, site_code) VALUES (NEW.faculty_code, NEW.faculty_name, NEW.site_code);
  INSERT INTO smap_site_c.faculty (faculty_code, faculty_name, site_code) VALUES (NEW.faculty_code, NEW.faculty_name, NEW.site_code);
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_faculty_update AFTER UPDATE ON faculty FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  UPDATE smap_site_b.faculty SET faculty_code = NEW.faculty_code, faculty_name = NEW.faculty_name, site_code = NEW.site_code WHERE faculty_code = OLD.faculty_code;
  UPDATE smap_site_c.faculty SET faculty_code = NEW.faculty_code, faculty_name = NEW.faculty_name, site_code = NEW.site_code WHERE faculty_code = OLD.faculty_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_faculty_delete AFTER DELETE ON faculty FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  DELETE FROM smap_site_b.faculty WHERE faculty_code = OLD.faculty_code;
  DELETE FROM smap_site_c.faculty WHERE faculty_code = OLD.faculty_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_programme_insert AFTER INSERT ON programme FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  INSERT INTO smap_site_b.programme (prog_code, prog_name, faculty_code) VALUES (NEW.prog_code, NEW.prog_name, NEW.faculty_code);
  INSERT INTO smap_site_c.programme (prog_code, prog_name, faculty_code) VALUES (NEW.prog_code, NEW.prog_name, NEW.faculty_code);
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_programme_update AFTER UPDATE ON programme FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  UPDATE smap_site_b.programme SET prog_code = NEW.prog_code, prog_name = NEW.prog_name, faculty_code = NEW.faculty_code WHERE prog_code = OLD.prog_code;
  UPDATE smap_site_c.programme SET prog_code = NEW.prog_code, prog_name = NEW.prog_name, faculty_code = NEW.faculty_code WHERE prog_code = OLD.prog_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_programme_delete AFTER DELETE ON programme FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  DELETE FROM smap_site_b.programme WHERE prog_code = OLD.prog_code;
  DELETE FROM smap_site_c.programme WHERE prog_code = OLD.prog_code;
  SET @smap_repl = NULL;
END$$
-- [MEMBER 3 - TRIGGER 2] course catalogue replication (master A -> replicas B and C)
CREATE TRIGGER trg_repl_course_insert AFTER INSERT ON course FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  INSERT INTO smap_site_b.course (course_code, course_name, credit_hour, faculty_code) VALUES (NEW.course_code, NEW.course_name, NEW.credit_hour, NEW.faculty_code);
  INSERT INTO smap_site_c.course (course_code, course_name, credit_hour, faculty_code) VALUES (NEW.course_code, NEW.course_name, NEW.credit_hour, NEW.faculty_code);
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_course_update AFTER UPDATE ON course FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  UPDATE smap_site_b.course SET course_code = NEW.course_code, course_name = NEW.course_name, credit_hour = NEW.credit_hour, faculty_code = NEW.faculty_code WHERE course_code = OLD.course_code;
  UPDATE smap_site_c.course SET course_code = NEW.course_code, course_name = NEW.course_name, credit_hour = NEW.credit_hour, faculty_code = NEW.faculty_code WHERE course_code = OLD.course_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_course_delete AFTER DELETE ON course FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  DELETE FROM smap_site_b.course WHERE course_code = OLD.course_code;
  DELETE FROM smap_site_c.course WHERE course_code = OLD.course_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_prerequisite_insert AFTER INSERT ON prerequisite FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  INSERT INTO smap_site_b.prerequisite (course_code, prereq_code) VALUES (NEW.course_code, NEW.prereq_code);
  INSERT INTO smap_site_c.prerequisite (course_code, prereq_code) VALUES (NEW.course_code, NEW.prereq_code);
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_prerequisite_update AFTER UPDATE ON prerequisite FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  UPDATE smap_site_b.prerequisite SET course_code = NEW.course_code, prereq_code = NEW.prereq_code WHERE course_code = OLD.course_code AND prereq_code = OLD.prereq_code;
  UPDATE smap_site_c.prerequisite SET course_code = NEW.course_code, prereq_code = NEW.prereq_code WHERE course_code = OLD.course_code AND prereq_code = OLD.prereq_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_prerequisite_delete AFTER DELETE ON prerequisite FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  DELETE FROM smap_site_b.prerequisite WHERE course_code = OLD.course_code AND prereq_code = OLD.prereq_code;
  DELETE FROM smap_site_c.prerequisite WHERE course_code = OLD.course_code AND prereq_code = OLD.prereq_code;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_academic_term_insert AFTER INSERT ON academic_term FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  INSERT INTO smap_site_b.academic_term (term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit) VALUES (NEW.term_id, NEW.session_code, NEW.semester, NEW.reg_start, NEW.reg_end, NEW.adddrop_start, NEW.adddrop_end, NEW.change_start, NEW.change_end, NEW.min_credit, NEW.max_credit);
  INSERT INTO smap_site_c.academic_term (term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit) VALUES (NEW.term_id, NEW.session_code, NEW.semester, NEW.reg_start, NEW.reg_end, NEW.adddrop_start, NEW.adddrop_end, NEW.change_start, NEW.change_end, NEW.min_credit, NEW.max_credit);
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_academic_term_update AFTER UPDATE ON academic_term FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  UPDATE smap_site_b.academic_term SET term_id = NEW.term_id, session_code = NEW.session_code, semester = NEW.semester, reg_start = NEW.reg_start, reg_end = NEW.reg_end, adddrop_start = NEW.adddrop_start, adddrop_end = NEW.adddrop_end, change_start = NEW.change_start, change_end = NEW.change_end, min_credit = NEW.min_credit, max_credit = NEW.max_credit WHERE term_id = OLD.term_id;
  UPDATE smap_site_c.academic_term SET term_id = NEW.term_id, session_code = NEW.session_code, semester = NEW.semester, reg_start = NEW.reg_start, reg_end = NEW.reg_end, adddrop_start = NEW.adddrop_start, adddrop_end = NEW.adddrop_end, change_start = NEW.change_start, change_end = NEW.change_end, min_credit = NEW.min_credit, max_credit = NEW.max_credit WHERE term_id = OLD.term_id;
  SET @smap_repl = NULL;
END$$
CREATE TRIGGER trg_repl_academic_term_delete AFTER DELETE ON academic_term FOR EACH ROW
BEGIN
  SET @smap_repl = 1;
  DELETE FROM smap_site_b.academic_term WHERE term_id = OLD.term_id;
  DELETE FROM smap_site_c.academic_term WHERE term_id = OLD.term_id;
  SET @smap_repl = NULL;
END$$
DELIMITER ;

-- Fragmentation guards at Site A (created BEFORE the data is loaded)
USE smap_site_a;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 1] a student may only be stored at the site of the student's faculty
CREATE TRIGGER trg_student_fragment BEFORE INSERT ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'A' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site A';
  END IF;
END$$
CREATE TRIGGER trg_student_fragment_update BEFORE UPDATE ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'A' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site A';
  END IF;
END$$

-- same rule for sections
CREATE TRIGGER trg_section_fragment BEFORE INSERT ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF v_site <> 'A' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site A';
  END IF;
END$$
CREATE TRIGGER trg_section_fragment_update BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF NEW.course_code <> OLD.course_code AND v_site <> 'A' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site A';
  END IF;
  IF NEW.staff_no <> OLD.staff_no AND EXISTS (SELECT 1 FROM class_slot n
       JOIN section o ON o.staff_no = NEW.staff_no AND o.term_id = NEW.term_id AND o.section_id <> NEW.section_id
       JOIN class_slot cs ON cs.section_id = o.section_id AND cs.day_no = n.day_no
                         AND cs.start_time < n.end_time AND n.start_time < cs.end_time
      WHERE n.section_id = NEW.section_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$

-- [MEMBER 3 - TRIGGER 1] a room or a lecturer cannot have two classes at the same time
CREATE TRIGGER trg_slot_room_clash BEFORE INSERT ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
CREATE TRIGGER trg_slot_room_clash_update BEFORE UPDATE ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
DELIMITER ;

-- Fragmentation guards at Site B (created BEFORE the data is loaded)
USE smap_site_b;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 1] a student may only be stored at the site of the student's faculty
CREATE TRIGGER trg_student_fragment BEFORE INSERT ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'B' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site B';
  END IF;
END$$
CREATE TRIGGER trg_student_fragment_update BEFORE UPDATE ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'B' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site B';
  END IF;
END$$

-- same rule for sections
CREATE TRIGGER trg_section_fragment BEFORE INSERT ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF v_site <> 'B' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site B';
  END IF;
END$$
CREATE TRIGGER trg_section_fragment_update BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF NEW.course_code <> OLD.course_code AND v_site <> 'B' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site B';
  END IF;
  IF NEW.staff_no <> OLD.staff_no AND EXISTS (SELECT 1 FROM class_slot n
       JOIN section o ON o.staff_no = NEW.staff_no AND o.term_id = NEW.term_id AND o.section_id <> NEW.section_id
       JOIN class_slot cs ON cs.section_id = o.section_id AND cs.day_no = n.day_no
                         AND cs.start_time < n.end_time AND n.start_time < cs.end_time
      WHERE n.section_id = NEW.section_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$

-- [MEMBER 3 - TRIGGER 1] a room or a lecturer cannot have two classes at the same time
CREATE TRIGGER trg_slot_room_clash BEFORE INSERT ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
CREATE TRIGGER trg_slot_room_clash_update BEFORE UPDATE ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
DELIMITER ;

-- Fragmentation guards at Site C (created BEFORE the data is loaded)
USE smap_site_c;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 1] a student may only be stored at the site of the student's faculty
CREATE TRIGGER trg_student_fragment BEFORE INSERT ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'C' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site C';
  END IF;
END$$
CREATE TRIGGER trg_student_fragment_update BEFORE UPDATE ON student FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM programme p JOIN faculty f ON f.faculty_code = p.faculty_code
   WHERE p.prog_code = NEW.prog_code;
  IF v_site <> 'C' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this student does not belong to Site C';
  END IF;
END$$

-- same rule for sections
CREATE TRIGGER trg_section_fragment BEFORE INSERT ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF v_site <> 'C' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site C';
  END IF;
END$$
CREATE TRIGGER trg_section_fragment_update BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_site CHAR(1);
  SELECT f.site_code INTO v_site
    FROM course c JOIN faculty f ON f.faculty_code = c.faculty_code
   WHERE c.course_code = NEW.course_code;
  IF NEW.course_code <> OLD.course_code AND v_site <> 'C' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Fragmentation rule: this course is not offered by Site C';
  END IF;
  IF NEW.staff_no <> OLD.staff_no AND EXISTS (SELECT 1 FROM class_slot n
       JOIN section o ON o.staff_no = NEW.staff_no AND o.term_id = NEW.term_id AND o.section_id <> NEW.section_id
       JOIN class_slot cs ON cs.section_id = o.section_id AND cs.day_no = n.day_no
                         AND cs.start_time < n.end_time AND n.start_time < cs.end_time
      WHERE n.section_id = NEW.section_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$

-- [MEMBER 3 - TRIGGER 1] a room or a lecturer cannot have two classes at the same time
CREATE TRIGGER trg_slot_room_clash BEFORE INSERT ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
CREATE TRIGGER trg_slot_room_clash_update BEFORE UPDATE ON class_slot FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE cs.room = NEW.room AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is already used by another class at that time';
  END IF;
  IF EXISTS (SELECT 1
               FROM class_slot cs
               JOIN section o ON o.section_id = cs.section_id
               JOIN section n ON n.section_id = NEW.section_id AND n.term_id = o.term_id
              WHERE o.staff_no = n.staff_no AND cs.day_no = NEW.day_no
                AND cs.start_time < NEW.end_time AND NEW.start_time < cs.end_time
                AND NOT (cs.section_id = OLD.section_id AND cs.day_no = OLD.day_no AND cs.start_time = OLD.start_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer already teaches another class at that time';
  END IF;
END$$
DELIMITER ;


-- Copies at Site B are read-only: only the replication triggers of Site A may write them
USE smap_site_b;
DELIMITER $$
CREATE TRIGGER trg_ro_faculty_insert BEFORE INSERT ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_faculty_update BEFORE UPDATE ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_faculty_delete BEFORE DELETE ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_insert BEFORE INSERT ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_update BEFORE UPDATE ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_delete BEFORE DELETE ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_insert BEFORE INSERT ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_update BEFORE UPDATE ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_delete BEFORE DELETE ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_insert BEFORE INSERT ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_update BEFORE UPDATE ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_delete BEFORE DELETE ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_insert BEFORE INSERT ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_update BEFORE UPDATE ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_delete BEFORE DELETE ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
DELIMITER ;

-- Copies at Site C are read-only: only the replication triggers of Site A may write them
USE smap_site_c;
DELIMITER $$
CREATE TRIGGER trg_ro_faculty_insert BEFORE INSERT ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_faculty_update BEFORE UPDATE ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_faculty_delete BEFORE DELETE ON faculty FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_insert BEFORE INSERT ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_update BEFORE UPDATE ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_programme_delete BEFORE DELETE ON programme FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_insert BEFORE INSERT ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_update BEFORE UPDATE ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_course_delete BEFORE DELETE ON course FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_insert BEFORE INSERT ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_update BEFORE UPDATE ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_prerequisite_delete BEFORE DELETE ON prerequisite FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_insert BEFORE INSERT ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_update BEFORE UPDATE ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
CREATE TRIGGER trg_ro_academic_term_delete BEFORE DELETE ON academic_term FOR EACH ROW
  IF @smap_repl IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Replica is read-only: change this table at Site A'; END IF$$
DELIMITER ;

-- =====================================================================
-- 5. SAMPLE DATA
-- =====================================================================
-- Replicated tables are inserted at Site A ONLY. The triggers fill B and C.
USE smap_site_a;

INSERT INTO faculty (faculty_code, faculty_name, site_code) VALUES
('FSKTM','Faculty of Computer Science and Information Technology','A'),
('FPTP','Faculty of Technology Management and Business','A'),
('FPTV','Faculty of Technical and Vocational Education','A'),
('PPB','Centre for Language Studies','A'),
('PPUK','Centre for General Studies and Co-curricular','A'),
('FKAAB','Faculty of Civil Engineering and Built Environment','B'),
('FKEE','Faculty of Electrical and Electronic Engineering','B'),
('FKMP','Faculty of Mechanical and Manufacturing Engineering','B'),
('FTK','Faculty of Engineering Technology','C'),
('FAST','Faculty of Applied Sciences and Technology','C');

INSERT INTO programme (prog_code, prog_name, faculty_code) VALUES
('BIW','Bachelor of Computer Science (Web Technology) with Honours','FSKTM'),
('BIP','Bachelor of Computer Science (Software Engineering) with Honours','FSKTM'),
('BIS','Bachelor of Computer Science (Information Security) with Honours','FSKTM'),
('BPA','Bachelor of Technology Management with Honours','FPTP'),
('BFF','Bachelor of Civil Engineering with Honours','FKAAB'),
('BEJ','Bachelor of Electronic Engineering with Honours','FKEE'),
('BDD','Bachelor of Mechanical Engineering with Honours','FKMP'),
('BNE','Bachelor of Electrical Engineering Technology with Honours','FTK'),
('BWW','Bachelor of Applied Science (Food Technology) with Honours','FAST');

INSERT INTO course (course_code, course_name, credit_hour, faculty_code) VALUES
('BIC10404','DATA STRUCTURE AND ALGORITHM',4,'FSKTM'),
('BIC10103','DISCRETE STRUCTURE',3,'FSKTM'),
('BIC21203','WEB DEVELOPMENT',3,'FSKTM'),
('BIC21404','DATABASE SYSTEM',4,'FSKTM'),
('BIC31602','UNDERGRADUATE PROJECT I',2,'FSKTM'),
('BIC31802','CYBERPRENEURSHIP',2,'FSKTM'),
('BIW30503','WEB PROJECT MANAGEMENT',3,'FSKTM'),
('BIW33003','CONTENT MANAGEMENT SYSTEM',3,'FSKTM'),
('BIW33103','DISTRIBUTED DATABASE',3,'FSKTM'),
('BIP30803','SOFTWARE TESTING',3,'FSKTM'),
('BIS33203','NETWORK SECURITY',3,'FSKTM'),
('BPA20303','PRINCIPLES OF MANAGEMENT',3,'FPTP'),
('BPA21103','TECHNOLOGY MANAGEMENT',3,'FPTP'),
('BPA22403','BUSINESS STATISTICS',3,'FPTP'),
('BPA30603','OPERATIONS MANAGEMENT',3,'FPTP'),
('BBD10802','PHILOSOPHY OF VOCATIONAL EDUCATION',2,'FPTV'),
('UHB13102','ENGLISH FOR GENERAL ACADEMIC PURPOSES',2,'PPB'),
('UHB33103','ENGLISH FOR PROFESSIONAL COMMUNICATION',3,'PPB'),
('UQU10302','APPRECIATION OF ETHICS AND CIVILISATION',2,'PPUK'),
('UQI11202','PHILOSOPHY AND CURRENT ISSUES',2,'PPUK'),
('BFC10303','ENGINEERING DRAWING AND CAD',3,'FKAAB'),
('BFC10403','FLUID MECHANICS',3,'FKAAB'),
('BFC20601','MATERIAL AND FLUID LABORATORY',1,'FKAAB'),
('BFC31602','CONTRACT AND ESTIMATION',2,'FKAAB'),
('BFB40903','BUILDING MAINTENANCE',3,'FKAAB'),
('BFC43303','INTEGRATED DESIGN PROJECT',3,'FKAAB'),
('BEJ10303','CIRCUIT THEORY',3,'FKEE'),
('BEE22503','ENGINEERING ECONOMIC AND ENTREPRENEURSHIP',3,'FKEE'),
('BEE32402','NUMERICAL METHODS',2,'FKEE'),
('BEJ20303','ELECTROMAGNETIC FIELDS AND WAVES',3,'FKEE'),
('BEJ20403','ELECTRICAL MACHINES',3,'FKEE'),
('BEJ20603','POWER SYSTEMS',3,'FKEE'),
('BEJ20801','ELECTRONIC ENGINEERING LABORATORY II',1,'FKEE'),
('BDA20303','THERMODYNAMICS',3,'FKMP'),
('BDA24103','STRENGTH OF MATERIALS',3,'FKMP'),
('BDA31203','MACHINE DESIGN',3,'FKMP'),
('BNJ10203','ELECTRICAL TECHNOLOGY',3,'FTK'),
('BNJ20903','PROGRAMMABLE LOGIC CONTROLLER',3,'FTK'),
('BNJ31303','INDUSTRIAL AUTOMATION',3,'FTK'),
('BNT20102','OCCUPATIONAL SAFETY AND HEALTH',2,'FTK'),
('BWD10103','FOOD CHEMISTRY',3,'FAST'),
('BWD21203','FOOD MICROBIOLOGY',3,'FAST'),
('BWD30403','FOOD PROCESSING TECHNOLOGY',3,'FAST'),
('BWJ20303','APPLIED STATISTICS',3,'FAST');

INSERT INTO prerequisite (course_code, prereq_code) VALUES
('BIC21404','BIC10404'),
('BIW33103','BIC21404'),
('BIW33003','BIC21404'),
('BIP30803','BIC10404'),
('BIS33203','BIC10103'),
('BPA30603','BPA20303'),
('BFC43303','BFC31602'),
('BEJ20603','BEJ10303'),
('BEJ20403','BEJ10303'),
('BDA31203','BDA24103'),
('BNJ31303','BNJ20903'),
('BWD30403','BWD10103'),
('UHB33103','UHB13102');

-- add/drop and change-section stay open for 30 days after this script is run

INSERT INTO academic_term (term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit) VALUES
(202520262,'20252026',2,'2026-02-11 14:00:00','2026-02-15 23:59:00','2026-03-01 00:00:00','2026-03-06 23:59:00','2026-03-01 00:00:00','2026-03-13 23:59:00',12,20),
(202620271,'20262027',1,'2026-09-09 14:00:00','2026-09-13 23:59:00','2026-09-21 00:00:00',DATE_ADD(CURDATE(), INTERVAL 30 DAY),'2026-09-21 00:00:00',DATE_ADD(CURDATE(), INTERVAL 30 DAY),12,20);


-- fragments of Site A
USE smap_site_a;

INSERT INTO lecturer (staff_no, lecturer_name, faculty_code) VALUES
('01001','TS. DR. TEOH SHI HUI','FSKTM'),
('01002','ASSOC. PROF. DR. ZULHILMI BIN OTHMAN','FSKTM'),
('01003','HAZIQ BIN ISMAIL','FSKTM'),
('01004','THARANI A/P SUBRAMANIAM','FSKTM'),
('01005','TS. DR. HARITH BIN HASSAN','FSKTM'),
('01006','TS. DR. AISYAH BINTI OTHMAN','FSKTM'),
('01007','AMIRUL BIN OTHMAN','FSKTM'),
('01008','DR. FARAH NADIA BINTI YUSOF','FSKTM'),
('01009','DR. FARHAN BIN ZAINAL','FSKTM'),
('01010','DR. NG MEI LING','FPTP'),
('01011','IZZATI BINTI RAHMAN','FPTP'),
('01012','DR. ZULHILMI BIN HASSAN','FPTP'),
('01013','DR. NUR AINA BINTI AZMAN','FPTV'),
('01014','DR. TAN WEI JIE','FPTV'),
('01015','NURUL IZZAH BINTI AZMAN','FPTV'),
('01016','SOFEA BINTI ZAINAL','PPB'),
('01017','DR. MUHAMMAD AIMAN BIN ZAINAL','PPB'),
('01018','ASSOC. PROF. DR. WONG WEI JIE','PPB'),
('01019','TS. DR. DANIAL BIN ZAINAL','PPB'),
('01020','TS. DR. FARAH NADIA BINTI KAMARUDIN','PPUK'),
('01021','IZZATI BINTI ROSLAN','PPUK'),
('01022','ASSOC. PROF. DR. YAP ZHI XUAN','PPUK');

INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit, seat_taken) VALUES
(100001,202620271,'BIC10404',1,'01003',20,15),
(100002,202620271,'BIC10404',2,'01005',25,14),
(100003,202620271,'BIC10103',1,'01005',40,18),
(100004,202620271,'BIC10103',2,'01003',25,13),
(100005,202620271,'BIC21203',1,'01006',15,7),
(100006,202620271,'BIC21203',2,'01005',30,18),
(100007,202620271,'BIC21203',3,'01002',16,16),
(100008,202620271,'BIC21404',1,'01009',7,5),
(100009,202620271,'BIC21404',2,'01008',9,8),
(100010,202620271,'BIC31602',1,'01007',25,11),
(100011,202620271,'BIC31602',2,'01009',15,9),
(100012,202620271,'BIC31602',3,'01007',25,13),
(100013,202620271,'BIC31802',1,'01001',25,15),
(100014,202620271,'BIC31802',2,'01003',20,13),
(100015,202620271,'BIW30503',1,'01003',10,3),
(100016,202620271,'BIW30503',2,'01007',15,7),
(100017,202620271,'BIW33003',1,'01001',10,3),
(100018,202620271,'BIW33003',2,'01008',10,4),
(100019,202620271,'BIW33103',1,'01007',5,4),
(100020,202620271,'BIW33103',2,'01003',5,2),
(100021,202620271,'BIP30803',1,'01002',10,4),
(100022,202620271,'BIP30803',2,'01009',10,5),
(100023,202620271,'BIS33203',1,'01004',10,7),
(100024,202620271,'BIS33203',2,'01009',10,0),
(100025,202620271,'BPA20303',1,'01012',9,9),
(100026,202620271,'BPA20303',2,'01012',12,12),
(100027,202620271,'BPA21103',1,'01012',25,11),
(100028,202620271,'BPA21103',2,'01011',10,3),
(100029,202620271,'BPA22403',1,'01011',10,7),
(100030,202620271,'BPA22403',2,'01010',15,6),
(100031,202620271,'BPA30603',1,'01010',10,1),
(100032,202620271,'BPA30603',2,'01010',10,4),
(100033,202620271,'BBD10802',1,'01013',25,11),
(100034,202620271,'UHB13102',1,'01019',22,22),
(100035,202620271,'UHB13102',2,'01018',13,12),
(100036,202620271,'UHB13102',3,'01016',19,19),
(100037,202620271,'UHB33103',1,'01019',10,4),
(100038,202620271,'UHB33103',2,'01016',10,5),
(100039,202620271,'UHB33103',3,'01018',15,6),
(100040,202620271,'UHB33103',4,'01018',25,10),
(100041,202620271,'UHB33103',5,'01016',15,6),
(100042,202620271,'UHB33103',6,'01019',10,4),
(100043,202620271,'UHB33103',7,'01018',15,9),
(100044,202620271,'UQU10302',1,'01021',25,14),
(100045,202620271,'UQU10302',2,'01022',25,16),
(100046,202620271,'UQU10302',3,'01021',25,11),
(100047,202620271,'UQU10302',4,'01021',15,10),
(100048,202620271,'UQI11202',1,'01022',25,17),
(100049,202620271,'UQI11202',2,'01021',30,13),
(100050,202620271,'UQI11202',3,'01022',20,12),
(100051,202620271,'UQI11202',4,'01021',30,18);

INSERT INTO class_slot (section_id, day_no, start_time, end_time, room) VALUES
(100001,1,'08:00:00','10:00:00','BK2-FSKTM'),
(100001,5,'16:00:00','18:00:00','BT3-G3'),
(100002,5,'16:00:00','18:00:00','BK2-FSKTM'),
(100002,3,'16:00:00','18:00:00','BK2-FSKTM'),
(100003,5,'10:00:00','12:00:00','DK1-TUN'),
(100003,1,'10:00:00','12:00:00','DK1-TUN'),
(100004,3,'16:00:00','18:00:00','BK1-FSKTM'),
(100004,5,'08:00:00','10:00:00','DK1-TUN'),
(100005,1,'12:00:00','14:00:00','BK2-FSKTM'),
(100005,3,'08:00:00','10:00:00','MAKMAL WEB'),
(100006,4,'16:00:00','18:00:00','BK2-FSKTM'),
(100006,3,'12:00:00','14:00:00','BK2-FSKTM'),
(100007,3,'08:00:00','10:00:00','BK1-FSKTM'),
(100007,1,'16:00:00','18:00:00','DK1-TUN'),
(100008,5,'08:00:00','10:00:00','DK5-LIB'),
(100008,4,'14:00:00','16:00:00','DK5-LIB'),
(100009,3,'08:00:00','10:00:00','BT3-G3'),
(100009,5,'16:00:00','18:00:00','DK5-LIB'),
(100010,4,'08:00:00','10:00:00','DK1-TUN'),
(100011,1,'08:00:00','10:00:00','BT3-G3'),
(100012,1,'14:00:00','16:00:00','MAKMAL WEB'),
(100013,4,'08:00:00','10:00:00','MAKMAL WEB'),
(100014,5,'10:00:00','12:00:00','BS6-F2'),
(100015,3,'08:00:00','10:00:00','BS6-F2'),
(100015,2,'08:00:00','10:00:00','DK1-TUN'),
(100016,1,'10:00:00','12:00:00','BS6-F2'),
(100016,3,'14:00:00','16:00:00','BT3-G3'),
(100017,4,'16:00:00','18:00:00','DK5-LIB'),
(100017,5,'16:00:00','18:00:00','DK1-TUN'),
(100018,1,'10:00:00','12:00:00','DK5-LIB'),
(100018,2,'08:00:00','10:00:00','BS4-F2'),
(100019,3,'16:00:00','18:00:00','BT3-G3'),
(100019,1,'12:00:00','14:00:00','BT3-G3'),
(100020,4,'08:00:00','10:00:00','BK2-FSKTM'),
(100020,1,'10:00:00','12:00:00','BT3-G3'),
(100021,1,'14:00:00','16:00:00','DK1-TUN'),
(100021,2,'08:00:00','10:00:00','BT3-G3'),
(100022,3,'14:00:00','16:00:00','DK5-LIB'),
(100022,1,'12:00:00','14:00:00','MAKMAL WEB'),
(100023,2,'16:00:00','18:00:00','DK1-TUN'),
(100023,1,'12:00:00','14:00:00','BK1-FSKTM'),
(100024,5,'10:00:00','12:00:00','BK1-FSKTM'),
(100024,4,'16:00:00','18:00:00','BS4-F2'),
(100025,5,'16:00:00','18:00:00','MAKMAL WEB'),
(100025,3,'16:00:00','18:00:00','DK1-TUN'),
(100026,2,'12:00:00','14:00:00','BS6-F2'),
(100026,5,'08:00:00','10:00:00','BT3-G3'),
(100027,3,'10:00:00','12:00:00','BK2-FSKTM'),
(100027,1,'08:00:00','10:00:00','BK1-FSKTM'),
(100028,4,'08:00:00','10:00:00','DK5-LIB'),
(100028,3,'10:00:00','12:00:00','MAKMAL WEB'),
(100029,2,'12:00:00','14:00:00','DK5-LIB'),
(100029,4,'16:00:00','18:00:00','MAKMAL WEB'),
(100030,1,'10:00:00','12:00:00','BS4-F2'),
(100030,3,'16:00:00','18:00:00','BS4-F2'),
(100031,2,'14:00:00','16:00:00','BT3-G3'),
(100031,4,'16:00:00','18:00:00','BT3-G3'),
(100032,1,'14:00:00','16:00:00','BS4-F2'),
(100032,5,'14:00:00','16:00:00','BK2-FSKTM'),
(100033,4,'08:00:00','10:00:00','BK1-FSKTM');
INSERT INTO class_slot (section_id, day_no, start_time, end_time, room) VALUES
(100034,1,'12:00:00','14:00:00','BS6-F2'),
(100035,4,'08:00:00','10:00:00','BS6-F2'),
(100036,2,'12:00:00','14:00:00','BK2-FSKTM'),
(100037,5,'10:00:00','12:00:00','MAKMAL WEB'),
(100037,2,'14:00:00','16:00:00','DK5-LIB'),
(100038,4,'08:00:00','10:00:00','BS4-F2'),
(100038,2,'16:00:00','18:00:00','BK2-FSKTM'),
(100039,1,'08:00:00','10:00:00','MAKMAL WEB'),
(100039,2,'08:00:00','10:00:00','BS6-F2'),
(100040,3,'10:00:00','12:00:00','DK1-TUN'),
(100040,1,'14:00:00','16:00:00','BS6-F2'),
(100041,5,'10:00:00','12:00:00','BS4-F2'),
(100041,1,'12:00:00','14:00:00','DK5-LIB'),
(100042,3,'12:00:00','14:00:00','MAKMAL WEB'),
(100042,2,'10:00:00','12:00:00','MAKMAL WEB'),
(100043,2,'12:00:00','14:00:00','BT3-G3'),
(100043,5,'14:00:00','16:00:00','DK5-LIB'),
(100044,4,'10:00:00','12:00:00','BS6-F2'),
(100045,4,'14:00:00','16:00:00','BS6-F2'),
(100046,5,'14:00:00','16:00:00','MAKMAL WEB'),
(100047,2,'14:00:00','16:00:00','BS6-F2'),
(100048,2,'10:00:00','12:00:00','BT3-G3'),
(100049,2,'12:00:00','14:00:00','BK1-FSKTM'),
(100050,4,'08:00:00','10:00:00','BT3-G3'),
(100051,3,'12:00:00','14:00:00','BT3-G3');

INSERT INTO student (matric_no, full_name, prog_code, year_of_study, credits_obtained, student_status) VALUES
('AI240101','AIMAN HAKIMI BIN ROSDI','BIW',3,78,'ACTIVE'),
('AI250001','NG JUN HAO','BIW',2,40,'ACTIVE'),
('AI230001','SITI HAJAR BINTI ISMAIL','BIW',4,116,'ACTIVE'),
('AI260001','BALQIS BINTI ZAINAL','BIW',1,4,'ACTIVE'),
('AI240002','NURUL IZZAH BINTI OTHMAN','BIW',3,78,'ACTIVE'),
('AI260002','FARAH NADIA BINTI ZAINAL','BIW',1,0,'ACTIVE'),
('AI240003','DANIAL BIN YUSOF','BIW',3,78,'ACTIVE'),
('AI240004','NURUL IZZAH BINTI HASSAN','BIW',3,74,'ACTIVE'),
('AI260003','IRFAN BIN AZMAN','BIW',1,6,'ACTIVE'),
('AI240005','SOFEA BINTI KAMARUDIN','BIW',3,77,'ACTIVE'),
('AI260004','FARHAN BIN OTHMAN','BIW',1,4,'ACTIVE'),
('AI250002','DINESH A/L MURUGAN','BIW',2,40,'ACTIVE'),
('AI250003','HANNAH BINTI ZAINAL','BIW',2,39,'ACTIVE'),
('AI240006','SYAFIQ BIN ZAINAL','BIW',3,76,'ACTIVE'),
('AI240007','SITI HAJAR BINTI YUSOF','BIW',3,72,'DEFERRED'),
('AI240008','MUHAMMAD AIMAN BIN SALLEH','BIW',3,74,'ACTIVE'),
('AI240009','YAP JIA YI','BIW',3,75,'ACTIVE'),
('AI240010','ZULHILMI BIN SALLEH','BIW',3,72,'ACTIVE'),
('AI230002','NUR AINA BINTI HASSAN','BIW',4,110,'ACTIVE'),
('AI250004','HARITH BIN AZMAN','BIP',2,36,'ACTIVE'),
('AI240011','NG JIA YI','BIP',3,78,'ACTIVE'),
('AI260005','IZZATI BINTI ZAINAL','BIP',1,1,'ACTIVE'),
('AI250005','MUHAMMAD AIMAN BIN ISMAIL','BIP',2,36,'ACTIVE'),
('AI240012','HANNAH BINTI KAMARUDIN','BIP',3,74,'ACTIVE'),
('AI260006','AHMAD BIN AZMAN','BIP',1,6,'ACTIVE'),
('AI240013','NG ZHI XUAN','BIP',3,77,'ACTIVE'),
('AI240014','SITI HAJAR BINTI ZAINAL','BIP',3,78,'ACTIVE'),
('AI240015','WONG KAH HOE','BIP',3,72,'ACTIVE'),
('AI250006','TEOH ZHI XUAN','BIP',2,43,'ACTIVE'),
('AI260007','TAN ZHI XUAN','BIP',1,1,'ACTIVE'),
('AI230003','WONG MEI LING','BIP',4,109,'ACTIVE'),
('AI260008','MUHAMMAD AIMAN BIN HASSAN','BIP',1,7,'ACTIVE'),
('AI250007','HANNAH BINTI AZMAN','BIP',2,41,'ACTIVE'),
('AI230004','NG WEI JIE','BIP',4,115,'ACTIVE'),
('AI240016','DINESH A/L SUBRAMANIAM','BIP',3,73,'ACTIVE'),
('AI260009','HAZIQ BIN KAMARUDIN','BIP',1,3,'ACTIVE'),
('AI230005','KAVITHA A/P KUMAR','BIP',4,108,'ACTIVE'),
('AI240017','THARANI A/P RAMESH','BIS',3,73,'ACTIVE'),
('AI240018','SYAFIQ BIN ROSLAN','BIS',3,80,'ACTIVE'),
('AI240019','ZULHILMI BIN ISMAIL','BIS',3,73,'ACTIVE'),
('AI240020','ZULHILMI BIN RAHMAN','BIS',3,75,'ACTIVE'),
('AI240021','FARAH NADIA BINTI SALLEH','BIS',3,76,'ACTIVE'),
('AI250008','BALQIS BINTI SALLEH','BIS',2,38,'ACTIVE'),
('AI260010','IZZATI BINTI ISMAIL','BIS',1,8,'ACTIVE'),
('AI240022','YAP WEI JIE','BIS',3,74,'ACTIVE'),
('AI230006','TAN KAH HOE','BIS',4,114,'ACTIVE'),
('AI240023','IZZATI BINTI AZMAN','BIS',3,74,'ACTIVE'),
('AI260011','NURUL IZZAH BINTI ISMAIL','BIS',1,7,'ACTIVE'),
('AI240024','FARAH NADIA BINTI ISMAIL','BIS',3,75,'ACTIVE'),
('AI240025','HANNAH BINTI SALLEH','BIS',3,79,'ACTIVE'),
('AI250009','SYAFIQ BIN KAMARUDIN','BIS',2,43,'ACTIVE'),
('AP250001','NUR AINA BINTI OTHMAN','BPA',2,37,'ACTIVE'),
('AP250002','KAVITHA A/P SUBRAMANIAM','BPA',2,38,'ACTIVE'),
('AP250003','NURUL IZZAH BINTI SALLEH','BPA',2,42,'ACTIVE'),
('AP250004','DANIAL BIN KAMARUDIN','BPA',2,43,'ACTIVE'),
('AP230001','SYAFIQ BIN HASSAN','BPA',4,116,'ACTIVE'),
('AP250005','NG KAH HOE','BPA',2,39,'ACTIVE'),
('AP250006','PRIYA A/P KUMAR','BPA',2,36,'ACTIVE'),
('AP250007','NUR AINA BINTI YUSOF','BPA',2,42,'ACTIVE'),
('AP260001','IRFAN BIN KAMARUDIN','BPA',1,4,'ACTIVE');
INSERT INTO student (matric_no, full_name, prog_code, year_of_study, credits_obtained, student_status) VALUES
('AP240001','GOH ZHI XUAN','BPA',3,79,'ACTIVE'),
('AP250008','SITI HAJAR BINTI HASSAN','BPA',2,37,'ACTIVE'),
('AP260002','AHMAD BIN KAMARUDIN','BPA',1,7,'ACTIVE'),
('AP250009','HARITH BIN ISMAIL','BPA',2,43,'ACTIVE'),
('AP240002','FARHAN BIN AZMAN','BPA',3,72,'ACTIVE');

INSERT INTO completed_course (matric_no, course_code, grade) VALUES
('AI240101','BIC21404','B'),
('AI240101','UHB13102','B-'),
('AI240101','BIC10404','B+'),
('AI240101','BIC10103','C+'),
('AI230001','BIC21404','B'),
('AI260002','BIC21404','B-'),
('AI260002','BIC10404','B-'),
('AI240003','BIC10404','A'),
('AI240003','UHB13102','B-'),
('AI240004','BIC10404','A'),
('AI240005','BIC21404','B'),
('AI260004','BIC21404','B+'),
('AI260004','UHB13102','B-'),
('AI250002','BIC10404','A'),
('AI250003','BIC21404','A'),
('AI240006','BIC21404','A'),
('AI240008','BIC21404','A'),
('AI240008','UHB13102','B'),
('AI240009','BIC21404','A-'),
('AI240010','BIC21404','B-'),
('AI230002','BIC21404','B+'),
('AI230002','UHB13102','B-'),
('AI250004','BIC10404','A'),
('AI240011','UHB13102','B'),
('AI260005','BIC10404','B'),
('AI240012','BIC10404','C+'),
('AI240013','BIC10404','A'),
('AI240015','BIC10404','B+'),
('AI240015','UHB13102','B+'),
('AI260007','BIC10404','A-'),
('AI260007','UHB13102','B'),
('AI230003','BIC10404','A'),
('AI260008','BIC10404','C+'),
('AI260008','UHB13102','A'),
('AI250007','UHB13102','C+'),
('AI240016','BIC10404','A'),
('AI260009','UHB13102','C+'),
('AI230005','BIC10404','B+'),
('AI240017','BIC10103','A'),
('AI240018','BIC10103','B'),
('AI240019','UHB13102','B+'),
('AI240020','UHB13102','C+'),
('AI240021','BIC10103','B+'),
('AI240021','UHB13102','C+'),
('AI250008','BIC10103','C+'),
('AI260010','BIC10404','B-'),
('AI230006','UHB13102','A-'),
('AI240023','BIC10103','B+'),
('AI240023','BIC10404','A-'),
('AI240023','UHB13102','B'),
('AI260011','BIC10103','B'),
('AI260011','BIC10404','A-'),
('AI260011','UHB13102','C+'),
('AI240025','BIC10103','C+'),
('AP250001','BPA20303','A-'),
('AP250002','BPA20303','C+'),
('AP250003','BPA20303','B-'),
('AP250004','BPA20303','A-'),
('AP230001','UHB13102','A'),
('AP240001','UHB13102','B-');
INSERT INTO completed_course (matric_no, course_code, grade) VALUES
('AP250008','UHB13102','A-'),
('AP250009','BPA20303','B-');

INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AI240101',202620271,'BIC21203',100007,'2026-09-09 14:03:13'),
('AI240101',202620271,'BIC31602',100012,'2026-09-09 14:03:13'),
('AI240101',202620271,'BIC31802',100013,'2026-09-09 14:03:11'),
('AI240101',202620271,'BIW30503',100016,'2026-09-09 14:03:12'),
('AI240101',202620271,'BIW33003',100017,'2026-09-09 14:03:11'),
('AI240101',202620271,'BIW33103',100019,'2026-09-09 14:03:11'),
('AI240101',202620271,'UHB33103',100043,'2026-09-09 14:03:17'),
('AI250001',202620271,'BIC31802',100013,'2026-09-12 19:07:30'),
('AI250001',202620271,'BIC10404',100001,'2026-09-10 19:06:01'),
('AI250001',202620271,'BIC21203',100006,'2026-09-10 18:35:57'),
('AI250001',202620271,'BIC10103',100004,'2026-09-12 18:07:48'),
('AI250001',202620271,'UQI11202',100048,'2026-09-10 16:46:01'),
('AI230001',202620271,'BIC31802',100014,'2026-09-09 15:07:58'),
('AI230001',202620271,'BIW33003',100018,'2026-09-09 21:18:26'),
('AI230001',202620271,'BIC10404',100002,'2026-09-12 21:18:46'),
('AI230001',202620271,'UQI11202',100051,'2026-09-11 15:10:03'),
('AI230001',202620271,'UHB13102',100036,'2026-09-12 15:42:39'),
('AI230001',202620271,'BIC31602',100010,'2026-09-10 14:00:37'),
('AI230001',202620271,'BIC21203',100005,'2026-09-10 18:01:03'),
('AI260001',202620271,'BIC21203',100006,'2026-09-10 15:45:23'),
('AI260001',202620271,'BIC10404',100002,'2026-09-09 14:10:37'),
('AI260001',202620271,'BIC31802',100013,'2026-09-10 21:02:27'),
('AI260001',202620271,'BIW30503',100015,'2026-09-11 14:01:50'),
('AI260001',202620271,'UQI11202',100048,'2026-09-11 15:03:44'),
('AI260001',202620271,'UQU10302',100045,'2026-09-09 20:33:44'),
('AI260001',202620271,'BIC31602',100011,'2026-09-11 14:48:58'),
('AI240002',202620271,'BIW30503',100016,'2026-09-10 16:55:28'),
('AI240002',202620271,'BIC21203',100006,'2026-09-12 17:22:46'),
('AI240002',202620271,'BIC10103',100004,'2026-09-09 14:47:22'),
('AI240002',202620271,'BIC10404',100001,'2026-09-13 20:54:53'),
('AI240002',202620271,'UQI11202',100049,'2026-09-10 19:08:33'),
('AI240002',202620271,'UQU10302',100046,'2026-09-09 17:26:22'),
('AI260002',202620271,'BIW33003',100018,'2026-09-10 21:02:23'),
('AI260002',202620271,'BIC10103',100004,'2026-09-12 14:41:56'),
('AI260002',202620271,'BIC31802',100014,'2026-09-09 18:24:33'),
('AI260002',202620271,'UQI11202',100050,'2026-09-13 15:28:41'),
('AI260002',202620271,'UHB13102',100036,'2026-09-09 16:12:05'),
('AI260002',202620271,'BIC31602',100012,'2026-09-09 15:04:06'),
('AI240003',202620271,'BIC31802',100014,'2026-09-09 14:57:30'),
('AI240003',202620271,'BIC21404',100009,'2026-09-11 20:12:30'),
('AI240003',202620271,'BIC21203',100006,'2026-09-13 14:17:50'),
('AI240003',202620271,'UQI11202',100050,'2026-09-09 16:23:30'),
('AI240003',202620271,'UHB33103',100043,'2026-09-11 21:19:48'),
('AI240003',202620271,'BIW30503',100016,'2026-09-11 14:19:06'),
('AI240004',202620271,'BIC31802',100014,'2026-09-09 15:49:52'),
('AI240004',202620271,'BIC21404',100009,'2026-09-10 14:35:51'),
('AI240004',202620271,'BIW30503',100016,'2026-09-10 18:06:11'),
('AI240004',202620271,'BIC10103',100004,'2026-09-09 18:36:05'),
('AI240004',202620271,'UHB13102',100034,'2026-09-09 15:28:58'),
('AI240004',202620271,'UQI11202',100049,'2026-09-12 21:31:41'),
('AI240004',202620271,'BIC31602',100011,'2026-09-10 15:09:04'),
('AI260003',202620271,'BIC10404',100002,'2026-09-10 18:55:43'),
('AI260003',202620271,'BIW30503',100016,'2026-09-09 21:53:34'),
('AI260003',202620271,'BIC31802',100014,'2026-09-09 15:03:12'),
('AI260003',202620271,'BIC31602',100010,'2026-09-12 21:20:00'),
('AI260003',202620271,'UHB13102',100036,'2026-09-09 18:05:25'),
('AI260003',202620271,'UQI11202',100048,'2026-09-10 14:53:14'),
('AI260003',202620271,'BIC21203',100007,'2026-09-12 18:52:12'),
('AI240005',202620271,'BIW33003',100017,'2026-09-10 17:21:00'),
('AI240005',202620271,'BIW33103',100019,'2026-09-09 18:29:29');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AI240005',202620271,'BIC21203',100007,'2026-09-11 20:54:00'),
('AI240005',202620271,'BIC10103',100003,'2026-09-10 22:55:03'),
('AI240005',202620271,'BIC31802',100013,'2026-09-09 19:18:15'),
('AI260004',202620271,'BIC21203',100007,'2026-09-12 22:29:21'),
('AI260004',202620271,'BIW30503',100016,'2026-09-11 17:47:50'),
('AI260004',202620271,'BIC10103',100004,'2026-09-11 22:13:02'),
('AI260004',202620271,'BIW33003',100017,'2026-09-13 14:03:16'),
('AI260004',202620271,'UHB33103',100043,'2026-09-10 21:23:08'),
('AI250002',202620271,'BIC31802',100013,'2026-09-11 18:07:05'),
('AI250002',202620271,'BIC21203',100005,'2026-09-10 18:51:15'),
('AI250002',202620271,'BIC31602',100011,'2026-09-09 20:44:55'),
('AI250002',202620271,'BIC21404',100008,'2026-09-11 15:05:46'),
('AI250002',202620271,'UQU10302',100044,'2026-09-13 19:54:58'),
('AI250002',202620271,'UHB13102',100036,'2026-09-11 15:53:34'),
('AI250002',202620271,'BIC10103',100003,'2026-09-12 17:11:46'),
('AI250003',202620271,'BIW33003',100018,'2026-09-09 17:23:12'),
('AI250003',202620271,'BIC31602',100010,'2026-09-13 21:20:38'),
('AI250003',202620271,'BIC31802',100014,'2026-09-09 17:57:52'),
('AI250003',202620271,'BIC10103',100004,'2026-09-10 17:52:31'),
('AI250003',202620271,'UQU10302',100045,'2026-09-09 22:00:07'),
('AI250003',202620271,'UQI11202',100051,'2026-09-09 22:47:10'),
('AI250003',202620271,'BIC21203',100007,'2026-09-09 16:09:55'),
('AI240006',202620271,'BIC10103',100004,'2026-09-09 16:34:45'),
('AI240006',202620271,'BIW33103',100020,'2026-09-11 22:43:54'),
('AI240006',202620271,'BIC21203',100005,'2026-09-09 21:15:24'),
('AI240006',202620271,'UHB13102',100036,'2026-09-09 22:40:28'),
('AI240006',202620271,'UQU10302',100046,'2026-09-13 16:57:40'),
('AI240006',202620271,'BIC10404',100001,'2026-09-12 17:21:02'),
('AI240008',202620271,'BIW33103',100020,'2026-09-13 17:49:09'),
('AI240008',202620271,'BIW30503',100015,'2026-09-13 21:53:53'),
('AI240008',202620271,'BIC10404',100002,'2026-09-09 16:40:16'),
('AI240008',202620271,'BIC21203',100006,'2026-09-12 19:29:36'),
('AI240008',202620271,'UHB33103',100040,'2026-09-10 17:46:54'),
('AI240008',202620271,'UQU10302',100046,'2026-09-10 14:48:30'),
('AI240008',202620271,'BIC31602',100011,'2026-09-10 14:30:26'),
('AI240009',202620271,'BIC21203',100005,'2026-09-12 14:38:09'),
('AI240009',202620271,'BIC10404',100001,'2026-09-13 17:37:03'),
('AI240009',202620271,'BIW33003',100018,'2026-09-11 21:57:26'),
('AI240009',202620271,'BIC10103',100004,'2026-09-13 17:51:55'),
('AI240009',202620271,'UQI11202',100051,'2026-09-12 20:31:59'),
('AI240010',202620271,'BIW30503',100016,'2026-09-13 20:59:52'),
('AI240010',202620271,'BIC10404',100001,'2026-09-11 14:48:14'),
('AI240010',202620271,'BIW33103',100019,'2026-09-10 16:03:01'),
('AI240010',202620271,'UHB13102',100036,'2026-09-10 16:27:03'),
('AI240010',202620271,'UQI11202',100048,'2026-09-10 17:30:03'),
('AI240010',202620271,'BIC21203',100006,'2026-09-13 20:07:05'),
('AI230002',202620271,'BIW33103',100019,'2026-09-09 15:10:23'),
('AI230002',202620271,'BIC31602',100010,'2026-09-12 21:11:33'),
('AI230002',202620271,'BIC10404',100001,'2026-09-09 17:47:08'),
('AI230002',202620271,'BIW30503',100015,'2026-09-11 20:12:20'),
('AI230002',202620271,'UHB33103',100037,'2026-09-10 14:03:42'),
('AI230002',202620271,'UQU10302',100046,'2026-09-12 15:54:15'),
('AI230002',202620271,'BIC21203',100006,'2026-09-10 16:09:21'),
('AI250004',202620271,'BIP30803',100021,'2026-09-12 18:44:34'),
('AI250004',202620271,'BIC21203',100006,'2026-09-11 15:44:34'),
('AI240011',202620271,'BIC10404',100001,'2026-09-09 16:22:25'),
('AI240011',202620271,'BIC31802',100014,'2026-09-09 19:06:04'),
('AI240011',202620271,'BIC21203',100005,'2026-09-10 15:54:40'),
('AI240011',202620271,'UQU10302',100047,'2026-09-12 22:40:52'),
('AI240011',202620271,'UHB33103',100042,'2026-09-09 14:45:34');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AI240011',202620271,'BIC10103',100004,'2026-09-11 18:46:21'),
('AI240011',202620271,'BIC31602',100012,'2026-09-09 18:29:23'),
('AI260005',202620271,'BIC21404',100009,'2026-09-12 17:51:07'),
('AI260005',202620271,'BIC31802',100014,'2026-09-10 21:24:29'),
('AI260005',202620271,'BIC10103',100004,'2026-09-10 17:43:36'),
('AI250005',202620271,'BIC10404',100002,'2026-09-09 19:24:04'),
('AI250005',202620271,'BIC21203',100007,'2026-09-10 18:23:02'),
('AI250005',202620271,'BIC31602',100012,'2026-09-10 22:02:49'),
('AI250005',202620271,'UHB13102',100035,'2026-09-09 22:38:46'),
('AI250005',202620271,'BIC10103',100003,'2026-09-11 14:58:00'),
('AI240012',202620271,'BIC31802',100013,'2026-09-11 14:49:33'),
('AI240012',202620271,'BIP30803',100021,'2026-09-09 22:00:48'),
('AI240012',202620271,'BIC10103',100003,'2026-09-10 15:55:02'),
('AI240012',202620271,'BIC31602',100011,'2026-09-09 14:35:48'),
('AI240012',202620271,'BIC21404',100009,'2026-09-09 19:46:34'),
('AI240012',202620271,'UQI11202',100049,'2026-09-13 17:57:36'),
('AI240012',202620271,'UHB13102',100034,'2026-09-09 21:16:35'),
('AI260006',202620271,'BIC31602',100010,'2026-09-10 21:43:31'),
('AI260006',202620271,'BIC10404',100002,'2026-09-10 21:52:10'),
('AI260006',202620271,'BIC21203',100006,'2026-09-09 21:08:32'),
('AI260006',202620271,'UHB13102',100036,'2026-09-11 15:24:39'),
('AI260006',202620271,'BIC10103',100003,'2026-09-10 15:59:22'),
('AI240013',202620271,'BIP30803',100021,'2026-09-09 20:37:04'),
('AI240013',202620271,'BIC31802',100013,'2026-09-12 20:36:39'),
('AI240013',202620271,'BIC10103',100003,'2026-09-10 17:18:06'),
('AI240013',202620271,'BIC31602',100011,'2026-09-11 20:24:42'),
('AI240013',202620271,'BIC21404',100008,'2026-09-09 17:12:43'),
('AI240013',202620271,'UQI11202',100051,'2026-09-12 17:14:24'),
('AI240014',202620271,'BIC31602',100012,'2026-09-09 16:07:48'),
('AI240014',202620271,'BIC21203',100007,'2026-09-09 22:02:38'),
('AI240014',202620271,'BIC10404',100002,'2026-09-12 21:52:01'),
('AI240014',202620271,'BIC10103',100003,'2026-09-09 14:25:51'),
('AI240014',202620271,'UQI11202',100051,'2026-09-11 14:15:03'),
('AI240014',202620271,'UHB13102',100034,'2026-09-09 20:33:50'),
('AI240015',202620271,'BIC31602',100010,'2026-09-10 17:53:07'),
('AI240015',202620271,'BIC31802',100014,'2026-09-11 19:13:42'),
('AI240015',202620271,'BIC21404',100009,'2026-09-09 16:09:12'),
('AI240015',202620271,'BIP30803',100022,'2026-09-11 14:54:36'),
('AI240015',202620271,'UQI11202',100049,'2026-09-09 15:38:43'),
('AI240015',202620271,'UHB33103',100040,'2026-09-13 22:08:04'),
('AI250006',202620271,'BIC31602',100012,'2026-09-12 16:45:43'),
('AI250006',202620271,'BIC10404',100002,'2026-09-10 15:39:56'),
('AI250006',202620271,'BIC31802',100014,'2026-09-09 21:25:26'),
('AI250006',202620271,'UQI11202',100048,'2026-09-09 16:17:44'),
('AI250006',202620271,'UHB13102',100035,'2026-09-09 15:45:25'),
('AI250006',202620271,'BIC21203',100006,'2026-09-12 18:17:11'),
('AI260007',202620271,'BIC21404',100008,'2026-09-09 15:25:55'),
('AI260007',202620271,'BIC31602',100011,'2026-09-12 15:55:03'),
('AI260007',202620271,'BIC10103',100003,'2026-09-10 15:33:35'),
('AI260007',202620271,'BIP30803',100022,'2026-09-12 15:22:30'),
('AI260007',202620271,'BIC21203',100006,'2026-09-09 16:18:30'),
('AI260007',202620271,'UQI11202',100049,'2026-09-09 18:37:11'),
('AI260007',202620271,'UHB33103',100040,'2026-09-10 16:26:42'),
('AI230003',202620271,'BIP30803',100022,'2026-09-10 22:51:50'),
('AI230003',202620271,'BIC21203',100007,'2026-09-09 15:10:03'),
('AI230003',202620271,'BIC21404',100008,'2026-09-09 19:50:07'),
('AI230003',202620271,'BIC31802',100013,'2026-09-13 19:25:04'),
('AI230003',202620271,'BIC10103',100003,'2026-09-13 16:43:12'),
('AI230003',202620271,'UHB13102',100036,'2026-09-09 16:41:14'),
('AI230003',202620271,'UQU10302',100044,'2026-09-10 17:47:23');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AI260008',202620271,'BIP30803',100021,'2026-09-10 15:26:22'),
('AI260008',202620271,'BIC31802',100013,'2026-09-10 19:53:32'),
('AI260008',202620271,'BIC10103',100003,'2026-09-10 18:04:34'),
('AI260008',202620271,'UHB33103',100043,'2026-09-09 22:03:43'),
('AI260008',202620271,'UQU10302',100047,'2026-09-09 21:49:56'),
('AI250007',202620271,'BIC10103',100003,'2026-09-09 16:50:42'),
('AI250007',202620271,'BIC31602',100012,'2026-09-12 22:08:13'),
('AI250007',202620271,'BIC10404',100001,'2026-09-10 21:10:08'),
('AI250007',202620271,'UQI11202',100051,'2026-09-12 21:23:20'),
('AI250007',202620271,'UHB33103',100038,'2026-09-09 15:23:03'),
('AI250007',202620271,'BIC21203',100007,'2026-09-12 17:25:31'),
('AI230004',202620271,'BIC10404',100002,'2026-09-12 19:06:20'),
('AI230004',202620271,'BIC10103',100003,'2026-09-09 17:44:09'),
('AI230004',202620271,'BIC31802',100013,'2026-09-13 16:53:07'),
('AI230004',202620271,'BIC31602',100011,'2026-09-13 22:12:20'),
('AI230004',202620271,'BIC21203',100007,'2026-09-11 20:18:50'),
('AI230004',202620271,'UQU10302',100046,'2026-09-13 14:49:18'),
('AI230004',202620271,'UHB13102',100034,'2026-09-10 18:27:28'),
('AI240016',202620271,'BIP30803',100022,'2026-09-13 14:45:18'),
('AI240016',202620271,'BIC21404',100008,'2026-09-09 22:00:56'),
('AI240016',202620271,'BIC21203',100007,'2026-09-12 19:37:33'),
('AI240016',202620271,'BIC10103',100003,'2026-09-09 20:42:00'),
('AI240016',202620271,'UQI11202',100049,'2026-09-09 15:55:05'),
('AI260009',202620271,'BIC31802',100013,'2026-09-13 18:42:17'),
('AI260009',202620271,'BIC10404',100002,'2026-09-09 18:44:39'),
('AI260009',202620271,'BIC31602',100012,'2026-09-09 21:12:32'),
('AI260009',202620271,'UQU10302',100044,'2026-09-09 14:42:52'),
('AI260009',202620271,'UHB33103',100041,'2026-09-13 18:32:42'),
('AI260009',202620271,'BIC21203',100007,'2026-09-09 22:54:25'),
('AI230005',202620271,'BIC10103',100003,'2026-09-10 21:56:21'),
('AI230005',202620271,'BIC31602',100012,'2026-09-09 14:27:35'),
('AI230005',202620271,'BIC21203',100007,'2026-09-11 18:19:12'),
('AI230005',202620271,'BIC31802',100013,'2026-09-09 22:02:31'),
('AI230005',202620271,'BIP30803',100022,'2026-09-09 19:36:32'),
('AI230005',202620271,'UQU10302',100045,'2026-09-13 15:41:17'),
('AI230005',202620271,'UQI11202',100049,'2026-09-09 14:58:25'),
('AI240017',202620271,'BIC21203',100007,'2026-09-10 17:31:51'),
('AI240017',202620271,'BIC10404',100001,'2026-09-12 20:57:32'),
('AI240017',202620271,'BIS33203',100023,'2026-09-11 15:00:00'),
('AI240017',202620271,'BIC31802',100014,'2026-09-11 21:22:11'),
('AI240017',202620271,'UQU10302',100047,'2026-09-11 15:42:13'),
('AI240017',202620271,'UQI11202',100050,'2026-09-09 18:47:07'),
('AI240018',202620271,'BIS33203',100023,'2026-09-10 20:15:12'),
('AI240018',202620271,'BIC21203',100007,'2026-09-13 19:40:09'),
('AI240018',202620271,'BIC31602',100010,'2026-09-10 19:45:31'),
('AI240018',202620271,'BIC10404',100001,'2026-09-13 15:00:25'),
('AI240018',202620271,'UQU10302',100045,'2026-09-11 21:13:10'),
('AI240019',202620271,'BIC31602',100010,'2026-09-12 18:24:32'),
('AI240019',202620271,'BIC10103',100004,'2026-09-09 15:15:02'),
('AI240019',202620271,'BIC10404',100001,'2026-09-11 14:19:59'),
('AI240019',202620271,'UHB33103',100037,'2026-09-09 19:42:51'),
('AI240019',202620271,'BIC21203',100005,'2026-09-10 16:44:36'),
('AI240020',202620271,'BIC10103',100003,'2026-09-12 20:28:15'),
('AI240020',202620271,'BIC10404',100001,'2026-09-11 16:24:32'),
('AI240020',202620271,'BIC31602',100012,'2026-09-09 15:52:08'),
('AI240020',202620271,'UHB33103',100038,'2026-09-09 14:20:35'),
('AI240020',202620271,'UQI11202',100049,'2026-09-10 17:08:30'),
('AI240020',202620271,'BIC21203',100006,'2026-09-09 18:17:17'),
('AI240021',202620271,'BIC21203',100006,'2026-09-12 15:25:52'),
('AI240021',202620271,'BIC31802',100013,'2026-09-10 21:55:06');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AI240021',202620271,'BIS33203',100023,'2026-09-10 17:08:35'),
('AI240021',202620271,'BIC10404',100002,'2026-09-13 14:36:56'),
('AI240021',202620271,'UHB33103',100040,'2026-09-09 22:12:05'),
('AI250008',202620271,'BIS33203',100023,'2026-09-10 18:20:27'),
('AI250008',202620271,'BIC21203',100006,'2026-09-10 20:24:46'),
('AI250008',202620271,'BIC31602',100010,'2026-09-10 21:07:00'),
('AI250008',202620271,'BIC10404',100002,'2026-09-09 19:48:03'),
('AI250008',202620271,'UHB13102',100036,'2026-09-09 16:29:18'),
('AI260010',202620271,'BIC21404',100009,'2026-09-13 22:47:32'),
('AI260010',202620271,'BIC31602',100010,'2026-09-11 14:29:41'),
('AI260010',202620271,'BIC10103',100004,'2026-09-12 20:19:25'),
('AI240022',202620271,'BIC10404',100002,'2026-09-09 18:47:03'),
('AI240022',202620271,'BIC21203',100006,'2026-09-09 16:04:19'),
('AI240022',202620271,'BIC10103',100003,'2026-09-12 15:33:47'),
('AI230006',202620271,'BIC31802',100013,'2026-09-09 21:13:08'),
('AI230006',202620271,'BIC31602',100012,'2026-09-10 18:27:08'),
('AI230006',202620271,'BIC10103',100003,'2026-09-09 21:38:54'),
('AI230006',202620271,'BIC10404',100001,'2026-09-10 22:15:20'),
('AI230006',202620271,'UHB33103',100043,'2026-09-09 22:07:06'),
('AI230006',202620271,'UQI11202',100051,'2026-09-10 18:07:27'),
('AI240023',202620271,'BIS33203',100023,'2026-09-11 17:58:45'),
('AI240023',202620271,'BIC21404',100009,'2026-09-10 16:41:19'),
('AI240023',202620271,'BIC31602',100012,'2026-09-09 19:46:20'),
('AI240023',202620271,'BIC21203',100006,'2026-09-10 18:29:25'),
('AI240023',202620271,'UHB33103',100037,'2026-09-09 15:32:20'),
('AI260011',202620271,'BIS33203',100023,'2026-09-11 21:54:06'),
('AI260011',202620271,'BIC21404',100009,'2026-09-12 15:03:17'),
('AI260011',202620271,'BIC31602',100010,'2026-09-13 17:36:47'),
('AI260011',202620271,'BIC21203',100006,'2026-09-12 16:57:43'),
('AI260011',202620271,'UQI11202',100048,'2026-09-10 18:28:24'),
('AI260011',202620271,'UHB33103',100040,'2026-09-11 15:20:06'),
('AI240024',202620271,'BIC10103',100004,'2026-09-11 18:25:38'),
('AI240024',202620271,'BIC10404',100001,'2026-09-10 22:24:18'),
('AI240024',202620271,'BIC31802',100014,'2026-09-10 19:47:16'),
('AI240024',202620271,'UHB13102',100036,'2026-09-10 14:44:33'),
('AI240024',202620271,'UQI11202',100048,'2026-09-09 15:57:21'),
('AI240024',202620271,'BIC21203',100006,'2026-09-10 16:16:59'),
('AI240025',202620271,'BIC31802',100014,'2026-09-11 21:00:23'),
('AI240025',202620271,'BIC10404',100001,'2026-09-09 19:37:31'),
('AI240025',202620271,'BIS33203',100023,'2026-09-10 16:41:27'),
('AI240025',202620271,'BIC31602',100012,'2026-09-11 18:41:45'),
('AI240025',202620271,'BIC21203',100007,'2026-09-09 19:35:38'),
('AI250009',202620271,'BIC31802',100013,'2026-09-09 21:22:45'),
('AI250009',202620271,'BIC10404',100002,'2026-09-10 14:04:28'),
('AI250009',202620271,'BIC31602',100011,'2026-09-09 14:16:53'),
('AI250009',202620271,'BIC10103',100003,'2026-09-11 21:18:54'),
('AI250009',202620271,'UQU10302',100046,'2026-09-13 22:48:02'),
('AI250009',202620271,'UHB13102',100036,'2026-09-10 16:19:43'),
('AI250009',202620271,'BIC21203',100005,'2026-09-10 15:15:07'),
('AP250001',202620271,'BPA30603',100032,'2026-09-09 22:17:49'),
('AP250001',202620271,'BPA22403',100029,'2026-09-12 16:35:23'),
('AP250001',202620271,'BBD10802',100033,'2026-09-10 18:49:52'),
('AP250001',202620271,'BPA21103',100027,'2026-09-11 20:11:55'),
('AP250001',202620271,'UQU10302',100045,'2026-09-12 15:41:14'),
('AP250001',202620271,'UQI11202',100051,'2026-09-10 19:32:31'),
('AP250002',202620271,'BPA30603',100032,'2026-09-09 15:00:47'),
('AP250002',202620271,'BPA22403',100029,'2026-09-10 14:21:09'),
('AP250002',202620271,'BPA21103',100028,'2026-09-10 21:41:35'),
('AP250002',202620271,'UQI11202',100051,'2026-09-10 20:45:38'),
('AP250002',202620271,'UQU10302',100045,'2026-09-09 16:52:21');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AP250003',202620271,'BPA22403',100030,'2026-09-12 21:08:21'),
('AP250003',202620271,'BBD10802',100033,'2026-09-09 15:27:58'),
('AP250003',202620271,'BPA21103',100027,'2026-09-10 14:49:08'),
('AP250003',202620271,'BPA30603',100032,'2026-09-13 22:08:15'),
('AP250003',202620271,'UQU10302',100045,'2026-09-10 15:04:23'),
('AP250003',202620271,'UQI11202',100048,'2026-09-11 21:05:39'),
('AP250004',202620271,'BBD10802',100033,'2026-09-12 21:01:56'),
('AP250004',202620271,'BPA30603',100031,'2026-09-10 18:53:22'),
('AP250004',202620271,'BPA21103',100027,'2026-09-09 19:20:03'),
('AP250004',202620271,'UQI11202',100051,'2026-09-12 17:57:12'),
('AP250004',202620271,'UHB13102',100034,'2026-09-09 22:08:22'),
('AP230001',202620271,'BBD10802',100033,'2026-09-11 14:41:19'),
('AP230001',202620271,'BPA21103',100027,'2026-09-12 22:50:13'),
('AP230001',202620271,'BPA20303',100025,'2026-09-09 20:53:10'),
('AP230001',202620271,'BPA22403',100029,'2026-09-10 19:05:08'),
('AP230001',202620271,'UQU10302',100046,'2026-09-12 20:10:48'),
('AP230001',202620271,'UHB33103',100042,'2026-09-13 20:20:08'),
('AP250005',202620271,'BPA20303',100025,'2026-09-10 17:38:12'),
('AP250005',202620271,'BPA21103',100027,'2026-09-10 22:41:38'),
('AP250005',202620271,'BBD10802',100033,'2026-09-11 19:28:10'),
('AP250005',202620271,'BPA22403',100029,'2026-09-10 19:45:54'),
('AP250005',202620271,'UQU10302',100046,'2026-09-09 22:34:26'),
('AP250005',202620271,'UQI11202',100048,'2026-09-11 17:31:27'),
('AP250006',202620271,'BPA20303',100026,'2026-09-13 16:05:07'),
('AP250006',202620271,'BPA21103',100027,'2026-09-09 21:07:46'),
('AP250006',202620271,'BPA22403',100030,'2026-09-09 16:02:48'),
('AP250006',202620271,'BBD10802',100033,'2026-09-13 17:49:30'),
('AP250006',202620271,'UHB13102',100034,'2026-09-11 22:06:50'),
('AP250006',202620271,'UQU10302',100047,'2026-09-09 16:09:56'),
('AP250007',202620271,'BPA21103',100027,'2026-09-09 14:28:46'),
('AP250007',202620271,'BBD10802',100033,'2026-09-12 20:58:41'),
('AP250007',202620271,'BPA20303',100026,'2026-09-13 14:17:15'),
('AP250007',202620271,'BPA22403',100030,'2026-09-11 14:28:49'),
('AP250007',202620271,'UHB13102',100034,'2026-09-12 20:15:12'),
('AP250007',202620271,'UQI11202',100048,'2026-09-10 15:50:27'),
('AP260001',202620271,'BBD10802',100033,'2026-09-09 16:19:36'),
('AP260001',202620271,'BPA21103',100027,'2026-09-13 18:57:19'),
('AP260001',202620271,'BPA22403',100030,'2026-09-09 17:59:18'),
('AP260001',202620271,'BPA20303',100026,'2026-09-13 15:20:49'),
('AP260001',202620271,'UHB13102',100034,'2026-09-11 19:08:00'),
('AP260001',202620271,'UQU10302',100045,'2026-09-09 22:33:59'),
('AP240001',202620271,'BBD10802',100033,'2026-09-11 21:43:00'),
('AP240001',202620271,'BPA21103',100027,'2026-09-09 21:58:25'),
('AP240001',202620271,'BPA20303',100026,'2026-09-09 19:56:04'),
('AP240001',202620271,'BPA22403',100030,'2026-09-11 22:12:12'),
('AP240001',202620271,'UQU10302',100045,'2026-09-12 20:15:46'),
('AP240001',202620271,'UHB33103',100042,'2026-09-10 19:16:07'),
('AP250008',202620271,'BPA20303',100025,'2026-09-10 18:24:48'),
('AP250008',202620271,'BPA22403',100029,'2026-09-11 15:47:05'),
('AP250008',202620271,'BBD10802',100033,'2026-09-09 17:45:35'),
('AP250008',202620271,'BPA21103',100027,'2026-09-10 21:19:16'),
('AP250008',202620271,'UHB33103',100037,'2026-09-09 19:47:22'),
('AP250008',202620271,'UQU10302',100045,'2026-09-09 15:05:41'),
('AP260002',202620271,'BPA21103',100028,'2026-09-11 18:32:25'),
('AP260002',202620271,'BPA20303',100026,'2026-09-10 22:05:47'),
('AP260002',202620271,'BPA22403',100030,'2026-09-10 21:51:58'),
('AP260002',202620271,'UQU10302',100045,'2026-09-09 17:59:03'),
('AP260002',202620271,'UQI11202',100051,'2026-09-09 20:12:21'),
('AP250009',202620271,'BPA21103',100028,'2026-09-12 20:37:18'),
('AP250009',202620271,'BPA22403',100029,'2026-09-09 15:23:53');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AP250009',202620271,'BPA30603',100032,'2026-09-10 22:21:48'),
('AP240002',202620271,'BPA20303',100025,'2026-09-10 16:14:30'),
('AP240002',202620271,'BPA21103',100027,'2026-09-12 14:01:34'),
('AP240002',202620271,'BPA22403',100029,'2026-09-09 15:48:04'),
('AP240002',202620271,'BBD10802',100033,'2026-09-09 21:09:46'),
('AP240002',202620271,'UHB13102',100034,'2026-09-11 16:38:42'),
('AP240002',202620271,'UQI11202',100048,'2026-09-10 20:30:05');

INSERT INTO reg_audit (matric_no, course_code, section_id, action, changed_at)
SELECT matric_no, course_code, section_id, 'ADD', registered_at FROM registration ORDER BY registered_at;


-- fragments of Site B
USE smap_site_b;

INSERT INTO lecturer (staff_no, lecturer_name, faculty_code) VALUES
('01023','DR. SYAFIQ BIN YUSOF','FKAAB'),
('01024','ALYA BINTI ISMAIL','FKAAB'),
('01025','CHONG KAH HOE','FKAAB'),
('01026','AMIRUL BIN AZMAN','FKAAB'),
('01027','HANNAH BINTI OTHMAN','FKEE'),
('01028','ASSOC. PROF. DR. FARAH NADIA BINTI RAHMAN','FKEE'),
('01029','DR. YAP XIN YI','FKEE'),
('01030','FARHAN BIN ISMAIL','FKEE'),
('01031','DR. SOFEA BINTI ROSLAN','FKEE'),
('01032','ASSOC. PROF. DR. FARHAN BIN SALLEH','FKEE'),
('01033','ALYA BINTI SALLEH','FKMP'),
('01034','ASSOC. PROF. DR. MUHAMMAD AIMAN BIN RAHMAN','FKMP'),
('01035','HARITH BIN YUSOF','FKMP');

INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit, seat_taken) VALUES
(200001,202620271,'BFC10303',1,'01025',30,13),
(200002,202620271,'BFC10303',2,'01026',15,10),
(200003,202620271,'BFC10403',1,'01026',20,10),
(200004,202620271,'BFC10403',2,'01026',20,15),
(200005,202620271,'BFC20601',1,'01026',20,11),
(200006,202620271,'BFC20601',2,'01025',10,3),
(200007,202620271,'BFC31602',1,'01024',10,3),
(200008,202620271,'BFC31602',2,'01026',20,8),
(200009,202620271,'BFB40903',1,'01023',10,8),
(200010,202620271,'BFB40903',2,'01024',10,2),
(200011,202620271,'BFC43303',1,'01024',10,3),
(200012,202620271,'BEJ10303',1,'01031',10,3),
(200013,202620271,'BEJ10303',2,'01028',10,2),
(200014,202620271,'BEE22503',1,'01030',19,17),
(200015,202620271,'BEE22503',2,'01030',10,10),
(200016,202620271,'BEE32402',1,'01027',20,10),
(200017,202620271,'BEE32402',2,'01031',10,5),
(200018,202620271,'BEJ20303',1,'01031',10,6),
(200019,202620271,'BEJ20303',2,'01027',10,6),
(200020,202620271,'BEJ20403',1,'01027',15,6),
(200021,202620271,'BEJ20403',2,'01029',10,4),
(200022,202620271,'BEJ20603',1,'01028',10,4),
(200023,202620271,'BEJ20603',2,'01032',10,5),
(200024,202620271,'BEJ20801',1,'01031',25,11),
(200025,202620271,'BEJ20801',2,'01032',10,3),
(200026,202620271,'BDA20303',1,'01033',10,4),
(200027,202620271,'BDA20303',2,'01034',15,8),
(200028,202620271,'BDA24103',1,'01034',10,5),
(200029,202620271,'BDA24103',2,'01034',10,1),
(200030,202620271,'BDA31203',1,'01033',10,1),
(200031,202620271,'BDA31203',2,'01033',15,6);

INSERT INTO class_slot (section_id, day_no, start_time, end_time, room) VALUES
(200001,3,'12:00:00','14:00:00','BT8-C11'),
(200001,2,'08:00:00','10:00:00','BK5-FKAAB'),
(200002,4,'08:00:00','10:00:00','MAKMAL KUASA'),
(200002,3,'12:00:00','14:00:00','BS2-E1'),
(200003,5,'10:00:00','12:00:00','BS2-E1'),
(200003,4,'16:00:00','18:00:00','BS2-E1'),
(200004,3,'16:00:00','18:00:00','DK-E5'),
(200004,1,'16:00:00','18:00:00','MAKMAL KUASA'),
(200005,2,'10:00:00','12:00:00','BT8-C11'),
(200006,4,'14:00:00','16:00:00','BT8-C11'),
(200007,3,'14:00:00','16:00:00','BK5-FKAAB'),
(200008,3,'08:00:00','10:00:00','BT8-C11'),
(200009,1,'12:00:00','14:00:00','BK7-FKEE'),
(200009,3,'16:00:00','18:00:00','BS2-E1'),
(200010,2,'10:00:00','12:00:00','MAKMAL KUASA'),
(200010,1,'12:00:00','14:00:00','DK-E5'),
(200011,5,'14:00:00','16:00:00','BT8-C11'),
(200011,2,'14:00:00','16:00:00','BK5-FKAAB'),
(200012,5,'08:00:00','10:00:00','MAKMAL KUASA'),
(200012,3,'14:00:00','16:00:00','BS2-E1'),
(200013,3,'12:00:00','14:00:00','DK-E5'),
(200013,2,'08:00:00','10:00:00','MAKMAL KUASA'),
(200014,3,'10:00:00','12:00:00','DK-E5'),
(200014,5,'16:00:00','18:00:00','BS2-E1'),
(200015,3,'14:00:00','16:00:00','DK-E5'),
(200015,5,'08:00:00','10:00:00','DK-E5'),
(200016,1,'16:00:00','18:00:00','BK5-FKAAB'),
(200017,1,'08:00:00','10:00:00','BT8-C11'),
(200018,3,'12:00:00','14:00:00','MAKMAL KUASA'),
(200018,1,'16:00:00','18:00:00','BK7-FKEE'),
(200019,1,'08:00:00','10:00:00','BK7-FKEE'),
(200019,5,'14:00:00','16:00:00','BK5-FKAAB'),
(200020,2,'14:00:00','16:00:00','BT8-C11'),
(200020,3,'16:00:00','18:00:00','MAKMAL KUASA'),
(200021,5,'08:00:00','10:00:00','BK5-FKAAB'),
(200021,2,'16:00:00','18:00:00','BK5-FKAAB'),
(200022,2,'12:00:00','14:00:00','BT8-C11'),
(200022,1,'10:00:00','12:00:00','BS2-E1'),
(200023,4,'14:00:00','16:00:00','MAKMAL KUASA'),
(200023,1,'08:00:00','10:00:00','MAKMAL KUASA'),
(200024,4,'12:00:00','14:00:00','BT8-C11'),
(200025,4,'08:00:00','10:00:00','BK7-FKEE'),
(200026,1,'16:00:00','18:00:00','BT8-C11'),
(200026,2,'12:00:00','14:00:00','BS2-E1'),
(200027,4,'16:00:00','18:00:00','BK5-FKAAB'),
(200027,5,'14:00:00','16:00:00','BS2-E1'),
(200028,1,'10:00:00','12:00:00','MAKMAL KUASA'),
(200028,3,'08:00:00','10:00:00','DK-E5'),
(200029,4,'08:00:00','10:00:00','DK-E5'),
(200029,3,'16:00:00','18:00:00','BK7-FKEE'),
(200030,4,'08:00:00','10:00:00','BK5-FKAAB'),
(200030,1,'12:00:00','14:00:00','BS2-E1'),
(200031,3,'08:00:00','10:00:00','BK5-FKAAB'),
(200031,2,'16:00:00','18:00:00','MAKMAL KUASA');

INSERT INTO student (matric_no, full_name, prog_code, year_of_study, credits_obtained, student_status) VALUES
('AE250101','CHLOE LIM SHU MIN','BEJ',2,38,'ACTIVE'),
('AF230001','TEOH XIN YI','BFF',4,109,'ACTIVE'),
('AF250001','TAN XIN YI','BFF',2,37,'ACTIVE'),
('AF230002','SITI HAJAR BINTI OTHMAN','BFF',4,112,'ACTIVE'),
('AF230003','BALQIS BINTI ISMAIL','BFF',4,112,'ACTIVE'),
('AF260001','LEE JIA YI','BFF',1,6,'ACTIVE'),
('AF250002','TAN SHI HUI','BFF',2,43,'ACTIVE'),
('AF230004','LEE SHI HUI','BFF',4,108,'ACTIVE'),
('AF260002','LEE KAH HOE','BFF',1,0,'ACTIVE'),
('AF240001','YAP MEI LING','BFF',3,79,'ACTIVE'),
('AF260003','ALYA BINTI KAMARUDIN','BFF',1,6,'ACTIVE'),
('AF260004','HAZIQ BIN ZAINAL','BFF',1,5,'ACTIVE'),
('AF230005','ZULHILMI BIN AZMAN','BFF',4,115,'ACTIVE'),
('AF240002','HARITH BIN RAHMAN','BFF',3,72,'ACTIVE'),
('AF240003','HARITH BIN SALLEH','BFF',3,77,'ACTIVE'),
('AE250002','DANIAL BIN ROSLAN','BEJ',2,44,'ACTIVE'),
('AE260001','ARJUN A/L RAMESH','BEJ',1,5,'ACTIVE'),
('AE240001','CHONG JIA YI','BEJ',3,76,'ACTIVE'),
('AE260002','FARAH NADIA BINTI ROSLAN','BEJ',1,6,'ACTIVE'),
('AE250003','TEOH JUN HAO','BEJ',2,36,'ACTIVE'),
('AE230001','AISYAH BINTI ROSLAN','BEJ',4,111,'ACTIVE'),
('AE250004','ZULHILMI BIN YUSOF','BEJ',2,42,'ACTIVE'),
('AE240002','SYAFIQ BIN AZMAN','BEJ',3,79,'ACTIVE'),
('AE250005','WONG JUN HAO','BEJ',2,44,'ACTIVE'),
('AE250006','NG SHI HUI','BEJ',2,43,'ACTIVE'),
('AE260003','GOH SHI HUI','BEJ',1,7,'ACTIVE'),
('AE240003','YAP SHI HUI','BEJ',3,77,'ACTIVE'),
('AE240004','ALYA BINTI AZMAN','BEJ',3,72,'ACTIVE'),
('AE240005','AHMAD BIN ISMAIL','BEJ',3,76,'ACTIVE'),
('AE250007','AHMAD BIN YUSOF','BEJ',2,44,'ACTIVE'),
('AE230002','FARHAN BIN RAHMAN','BEJ',4,110,'ACTIVE'),
('AE240006','HANNAH BINTI RAHMAN','BEJ',3,77,'ACTIVE'),
('AE240007','MUHAMMAD AIMAN BIN KAMARUDIN','BEJ',3,73,'ACTIVE'),
('AD250001','IZZATI BINTI KAMARUDIN','BDD',2,36,'ACTIVE'),
('AD250002','AISYAH BINTI RAHMAN','BDD',2,38,'ACTIVE'),
('AD250003','AISYAH BINTI YUSOF','BDD',2,41,'ACTIVE'),
('AD240001','THARANI A/P KUMAR','BDD',3,78,'ACTIVE'),
('AD260001','SOFEA BINTI RAHMAN','BDD',1,3,'ACTIVE'),
('AD260002','VIKNESH A/L SUBRAMANIAM','BDD',1,8,'ACTIVE'),
('AD240002','KAVITHA A/P MURUGAN','BDD',3,72,'ACTIVE'),
('AD230001','LEE ZHI XUAN','BDD',4,111,'ACTIVE'),
('AD240003','LEE WEI JIE','BDD',3,79,'ACTIVE'),
('AD240004','SOFEA BINTI HASSAN','BDD',3,73,'ACTIVE'),
('AD240005','GOH JIA YI','BDD',3,73,'ACTIVE'),
('AD240006','CHONG JUN HAO','BDD',3,75,'ACTIVE'),
('AD240007','BALQIS BINTI YUSOF','BDD',3,78,'ACTIVE'),
('AD250004','PRIYA A/P RAMESH','BDD',2,41,'ACTIVE');

INSERT INTO completed_course (matric_no, course_code, grade) VALUES
('AE250101','BEJ10303','C+'),
('AF230001','BFC31602','B'),
('AF230002','BFC31602','B'),
('AF230002','UHB13102','B-'),
('AF230003','UHB13102','A-'),
('AF260001','UHB13102','B-'),
('AF250002','BFC31602','A'),
('AF250002','UHB13102','B-'),
('AF260002','UHB13102','B-'),
('AF260003','UHB13102','A'),
('AF230005','UHB13102','A'),
('AE250002','BEJ10303','B+'),
('AE260001','BEJ10303','B'),
('AE260002','BEJ10303','A'),
('AE260002','UHB13102','B'),
('AE250003','BEJ10303','A'),
('AE230001','BEJ10303','B'),
('AE250004','BEJ10303','B-'),
('AE240002','BEJ10303','B+'),
('AE250005','UHB13102','B'),
('AE260003','BEJ10303','C+'),
('AE240003','BEJ10303','B'),
('AE240005','BEJ10303','B+'),
('AE250007','BEJ10303','B+'),
('AE250007','UHB13102','A'),
('AE230002','BEJ10303','A'),
('AE240006','BEJ10303','B-'),
('AD250001','BDA24103','B-'),
('AD250002','BDA24103','B-'),
('AD260001','BDA24103','C+'),
('AD260001','UHB13102','A'),
('AD260002','UHB13102','B'),
('AD240002','BDA24103','B-'),
('AD240004','BDA24103','B+'),
('AD240005','BDA24103','A'),
('AD240005','UHB13102','A'),
('AD240006','BDA24103','A');

INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AF230001',202620271,'BFB40903',200009,'2026-09-09 15:14:44'),
('AF230001',202620271,'BFC10403',200003,'2026-09-09 20:54:20'),
('AF230001',202620271,'BFC43303',200011,'2026-09-09 20:44:24'),
('AF230001',202620271,'BFC10303',200002,'2026-09-10 20:34:38'),
('AF230001',202620271,'BFC20601',200005,'2026-09-09 18:53:57'),
('AF230001',202620271,'UHB13102',100036,'2026-09-10 19:15:56'),
('AF230001',202620271,'UQU10302',100044,'2026-09-10 16:50:55'),
('AF250001',202620271,'BFC10303',200001,'2026-09-12 14:32:22'),
('AF250001',202620271,'BFB40903',200009,'2026-09-09 18:02:11'),
('AF250001',202620271,'BFC10403',200003,'2026-09-09 14:19:05'),
('AF250001',202620271,'BFC20601',200006,'2026-09-11 16:34:26'),
('AF250001',202620271,'BFC31602',200008,'2026-09-10 21:14:04'),
('AF250001',202620271,'UHB13102',100036,'2026-09-09 15:42:07'),
('AF250001',202620271,'UQI11202',100050,'2026-09-13 15:57:23'),
('AF230002',202620271,'BFC20601',200006,'2026-09-12 20:39:23'),
('AF230002',202620271,'BFC43303',200011,'2026-09-12 15:44:41'),
('AF230002',202620271,'BFC10403',200004,'2026-09-10 17:11:22'),
('AF230002',202620271,'BFC10303',200001,'2026-09-10 14:29:27'),
('AF230002',202620271,'BFB40903',200010,'2026-09-13 20:25:15'),
('AF230002',202620271,'UHB33103',100040,'2026-09-13 20:13:11'),
('AF230002',202620271,'UQI11202',100049,'2026-09-10 17:31:28'),
('AF230003',202620271,'BFC20601',200005,'2026-09-13 17:13:46'),
('AF230003',202620271,'BFC31602',200008,'2026-09-09 19:11:47'),
('AF230003',202620271,'BFC10303',200001,'2026-09-09 14:43:21'),
('AF230003',202620271,'BFB40903',200009,'2026-09-11 17:52:09'),
('AF230003',202620271,'UHB33103',100038,'2026-09-10 16:59:52'),
('AF230003',202620271,'BFC10403',200003,'2026-09-12 22:12:55'),
('AF260001',202620271,'BFC31602',200007,'2026-09-11 15:44:54'),
('AF260001',202620271,'BFC20601',200005,'2026-09-10 19:15:37'),
('AF260001',202620271,'BFC10403',200004,'2026-09-09 22:15:39'),
('AF260001',202620271,'UHB33103',100041,'2026-09-11 22:09:59'),
('AF260001',202620271,'UQI11202',100051,'2026-09-09 18:17:50'),
('AF250002',202620271,'BFC43303',200011,'2026-09-11 17:50:26'),
('AF250002',202620271,'BFC10303',200002,'2026-09-09 22:30:26'),
('AF250002',202620271,'BFC20601',200005,'2026-09-09 22:36:57'),
('AF250002',202620271,'BFB40903',200009,'2026-09-09 21:48:42'),
('AF250002',202620271,'UQU10302',100044,'2026-09-13 18:03:59'),
('AF250002',202620271,'UHB33103',100040,'2026-09-12 19:37:12'),
('AF230004',202620271,'BFC20601',200005,'2026-09-09 16:08:29'),
('AF230004',202620271,'BFC31602',200007,'2026-09-09 19:54:08'),
('AF230004',202620271,'BFB40903',200009,'2026-09-10 17:26:59'),
('AF230004',202620271,'BFC10403',200003,'2026-09-12 18:57:33'),
('AF230004',202620271,'UHB13102',100035,'2026-09-12 19:05:09'),
('AF230004',202620271,'UQI11202',100051,'2026-09-09 17:38:26'),
('AF260002',202620271,'BFC20601',200005,'2026-09-10 22:49:11'),
('AF260002',202620271,'BFC31602',200008,'2026-09-12 22:56:12'),
('AF260002',202620271,'BFC10403',200004,'2026-09-10 22:24:18'),
('AF260002',202620271,'BFC10303',200001,'2026-09-10 14:30:31'),
('AF260002',202620271,'UHB33103',100040,'2026-09-10 21:14:14'),
('AF240001',202620271,'BFC31602',200008,'2026-09-09 18:04:41'),
('AF240001',202620271,'BFC20601',200005,'2026-09-13 18:13:30'),
('AF240001',202620271,'BFB40903',200009,'2026-09-09 17:14:05'),
('AF240001',202620271,'BFC10303',200001,'2026-09-13 20:29:37'),
('AF240001',202620271,'UQU10302',100047,'2026-09-09 14:02:51'),
('AF240001',202620271,'UQI11202',100050,'2026-09-09 20:08:46'),
('AF240001',202620271,'BFC10403',200003,'2026-09-13 19:31:14'),
('AF260003',202620271,'BFB40903',200009,'2026-09-10 20:21:04'),
('AF260003',202620271,'BFC31602',200008,'2026-09-13 17:52:49'),
('AF260003',202620271,'BFC20601',200005,'2026-09-09 19:26:19'),
('AF260003',202620271,'BFC10303',200002,'2026-09-09 16:45:29');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AF260003',202620271,'BFC10403',200003,'2026-09-09 15:10:09'),
('AF260003',202620271,'UHB33103',100039,'2026-09-09 14:16:39'),
('AF260004',202620271,'BFC31602',200007,'2026-09-12 20:27:13'),
('AF260004',202620271,'BFC20601',200005,'2026-09-11 19:22:11'),
('AF260004',202620271,'BFC10403',200004,'2026-09-10 15:10:08'),
('AF260004',202620271,'BFC10303',200001,'2026-09-09 19:58:52'),
('AF260004',202620271,'UQI11202',100050,'2026-09-10 21:17:46'),
('AF260004',202620271,'UQU10302',100047,'2026-09-11 17:19:43'),
('AF230005',202620271,'BFC10403',200004,'2026-09-12 16:58:09'),
('AF230005',202620271,'BFC20601',200005,'2026-09-11 21:37:36'),
('AF230005',202620271,'BFC10303',200001,'2026-09-13 22:40:36'),
('AF230005',202620271,'BFC31602',200008,'2026-09-09 17:17:07'),
('AF230005',202620271,'UQI11202',100050,'2026-09-11 21:25:36'),
('AF230005',202620271,'UHB33103',100043,'2026-09-09 15:59:42'),
('AF240002',202620271,'BFB40903',200010,'2026-09-09 17:59:11'),
('AF240002',202620271,'BFC20601',200006,'2026-09-09 22:31:47'),
('AF240002',202620271,'BFC10303',200002,'2026-09-12 17:11:17'),
('AF240002',202620271,'BFC10403',200004,'2026-09-12 21:41:44'),
('AF240002',202620271,'BFC31602',200008,'2026-09-09 17:02:57'),
('AF240002',202620271,'UHB13102',100036,'2026-09-10 22:13:11'),
('AF240003',202620271,'BFC20601',200005,'2026-09-09 19:02:09'),
('AF240003',202620271,'BFB40903',200009,'2026-09-09 16:47:42'),
('AF240003',202620271,'BFC31602',200008,'2026-09-09 16:27:04'),
('AF240003',202620271,'BFC10303',200001,'2026-09-09 18:35:42'),
('AF240003',202620271,'BFC10403',200003,'2026-09-13 22:31:35'),
('AF240003',202620271,'UHB13102',100035,'2026-09-10 21:33:52'),
('AF240003',202620271,'UQU10302',100045,'2026-09-09 16:06:06'),
('AE250002',202620271,'BEJ20403',200020,'2026-09-09 14:35:16'),
('AE250002',202620271,'BEJ20603',200023,'2026-09-12 22:44:13'),
('AE250002',202620271,'BEJ20801',200024,'2026-09-10 15:11:02'),
('AE250002',202620271,'BEE32402',200016,'2026-09-11 21:27:56'),
('AE260001',202620271,'BEJ20603',200023,'2026-09-13 20:41:02'),
('AE260001',202620271,'BEJ20403',200020,'2026-09-12 21:11:40'),
('AE260001',202620271,'BEE32402',200016,'2026-09-12 20:54:57'),
('AE260001',202620271,'BEJ20801',200024,'2026-09-11 18:02:51'),
('AE260001',202620271,'UHB13102',100034,'2026-09-10 18:08:48'),
('AE260001',202620271,'UQU10302',100046,'2026-09-11 15:14:43'),
('AE240001',202620271,'BEE32402',200016,'2026-09-11 20:55:39'),
('AE240001',202620271,'BEJ20801',200024,'2026-09-11 14:45:53'),
('AE240001',202620271,'BEJ20303',200019,'2026-09-13 20:24:51'),
('AE240001',202620271,'BEJ10303',200013,'2026-09-13 15:57:11'),
('AE240001',202620271,'UQI11202',100048,'2026-09-10 20:03:03'),
('AE240001',202620271,'UQU10302',100045,'2026-09-10 16:40:39'),
('AE240001',202620271,'BEE22503',200014,'2026-09-11 14:01:59'),
('AE260002',202620271,'BEJ20403',200020,'2026-09-09 19:17:23'),
('AE260002',202620271,'BEE32402',200017,'2026-09-09 16:36:12'),
('AE260002',202620271,'BEE22503',200014,'2026-09-11 18:59:59'),
('AE260002',202620271,'UQI11202',100051,'2026-09-12 16:18:08'),
('AE260002',202620271,'UHB33103',100038,'2026-09-10 20:29:21'),
('AE260002',202620271,'BEJ20801',200024,'2026-09-09 17:33:13'),
('AE250003',202620271,'BEE22503',200015,'2026-09-13 18:44:44'),
('AE250003',202620271,'BEJ20403',200020,'2026-09-09 14:10:25'),
('AE250003',202620271,'BEJ20603',200023,'2026-09-12 19:33:22'),
('AE250003',202620271,'BEE32402',200016,'2026-09-09 19:34:24'),
('AE230001',202620271,'BEJ20403',200021,'2026-09-13 19:52:44'),
('AE230001',202620271,'BEJ20303',200018,'2026-09-10 16:09:29'),
('AE230001',202620271,'BEE32402',200017,'2026-09-09 16:14:43'),
('AE230001',202620271,'BEE22503',200014,'2026-09-13 21:19:16'),
('AE230001',202620271,'UHB13102',100036,'2026-09-10 19:08:04'),
('AE230001',202620271,'UQU10302',100046,'2026-09-10 19:34:34');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AE230001',202620271,'BEJ20801',200024,'2026-09-12 16:33:21'),
('AE250004',202620271,'BEJ20403',200021,'2026-09-12 21:22:17'),
('AE250004',202620271,'BEJ20303',200019,'2026-09-09 21:23:52'),
('AE250004',202620271,'BEJ20603',200022,'2026-09-10 21:36:55'),
('AE250004',202620271,'BEE22503',200014,'2026-09-11 22:14:59'),
('AE250004',202620271,'BEE32402',200016,'2026-09-10 22:11:41'),
('AE250004',202620271,'UQU10302',100044,'2026-09-10 17:00:51'),
('AE250004',202620271,'UQI11202',100051,'2026-09-12 17:26:24'),
('AE240002',202620271,'BEE22503',200015,'2026-09-10 18:54:20'),
('AE240002',202620271,'BEJ20801',200024,'2026-09-12 20:53:41'),
('AE240002',202620271,'BEJ20603',200023,'2026-09-10 19:02:32'),
('AE240002',202620271,'BEJ20403',200020,'2026-09-12 19:52:57'),
('AE240002',202620271,'BEJ20303',200018,'2026-09-10 21:13:31'),
('AE240002',202620271,'UHB13102',100034,'2026-09-09 21:14:56'),
('AE250005',202620271,'BEJ10303',200013,'2026-09-09 20:39:08'),
('AE250005',202620271,'BEE32402',200017,'2026-09-10 18:55:54'),
('AE250005',202620271,'BEE22503',200015,'2026-09-10 16:00:12'),
('AE250005',202620271,'BEJ20801',200025,'2026-09-12 21:41:55'),
('AE250005',202620271,'UHB33103',100043,'2026-09-12 20:25:00'),
('AE250006',202620271,'BEJ20303',200018,'2026-09-11 21:15:01'),
('AE250006',202620271,'BEJ10303',200012,'2026-09-13 22:26:47'),
('AE250006',202620271,'BEE32402',200017,'2026-09-12 21:08:46'),
('AE250006',202620271,'BEE22503',200014,'2026-09-09 16:35:37'),
('AE250006',202620271,'BEJ20801',200025,'2026-09-09 15:40:19'),
('AE250006',202620271,'UHB13102',100034,'2026-09-13 22:06:28'),
('AE250006',202620271,'UQU10302',100044,'2026-09-10 16:56:25'),
('AE260003',202620271,'BEJ20303',200019,'2026-09-11 14:56:22'),
('AE260003',202620271,'BEE32402',200016,'2026-09-13 16:43:02'),
('AE260003',202620271,'BEJ20603',200022,'2026-09-10 19:51:50'),
('AE260003',202620271,'BEJ20801',200025,'2026-09-11 22:16:35'),
('AE260003',202620271,'UHB13102',100034,'2026-09-11 22:39:05'),
('AE260003',202620271,'UQI11202',100048,'2026-09-09 18:35:17'),
('AE260003',202620271,'BEE22503',200014,'2026-09-09 16:12:05'),
('AE240003',202620271,'BEE32402',200016,'2026-09-10 19:48:18'),
('AE240003',202620271,'BEJ20801',200024,'2026-09-12 21:41:10'),
('AE240003',202620271,'BEJ20603',200022,'2026-09-10 14:03:54'),
('AE240003',202620271,'BEJ20303',200019,'2026-09-09 22:26:26'),
('AE240003',202620271,'UQI11202',100050,'2026-09-12 21:23:13'),
('AE240004',202620271,'BEJ10303',200012,'2026-09-13 21:54:32'),
('AE240004',202620271,'BEE22503',200014,'2026-09-09 22:05:17'),
('AE240004',202620271,'BEJ20801',200024,'2026-09-10 16:29:04'),
('AE240004',202620271,'BEE32402',200016,'2026-09-13 18:56:51'),
('AE240004',202620271,'UQU10302',100047,'2026-09-10 19:44:48'),
('AE240004',202620271,'UQI11202',100048,'2026-09-13 15:41:52'),
('AE240004',202620271,'BEJ20303',200019,'2026-09-12 20:51:26'),
('AE240005',202620271,'BEJ20403',200020,'2026-09-10 17:46:22'),
('AE240005',202620271,'BEJ20801',200024,'2026-09-09 21:22:12'),
('AE240005',202620271,'BEE22503',200015,'2026-09-09 18:23:36'),
('AE240005',202620271,'BEE32402',200016,'2026-09-09 19:23:10'),
('AE240005',202620271,'UHB13102',100036,'2026-09-09 17:09:25'),
('AE240005',202620271,'BEJ20303',200019,'2026-09-13 14:00:14'),
('AE250007',202620271,'BEJ20303',200018,'2026-09-13 21:17:19'),
('AE250007',202620271,'BEJ20403',200021,'2026-09-12 15:47:14'),
('AE250007',202620271,'BEJ20603',200023,'2026-09-12 21:30:44'),
('AE250007',202620271,'BEE22503',200014,'2026-09-09 14:36:50'),
('AE250007',202620271,'UHB33103',100041,'2026-09-09 17:54:53'),
('AE250007',202620271,'UQU10302',100046,'2026-09-09 19:50:00'),
('AE250007',202620271,'BEJ20801',200024,'2026-09-13 21:37:42'),
('AE230002',202620271,'BEJ20403',200021,'2026-09-10 21:35:01'),
('AE230002',202620271,'BEJ20303',200018,'2026-09-13 22:07:00');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AE230002',202620271,'BEE22503',200014,'2026-09-09 14:55:56'),
('AE240006',202620271,'BEJ20801',200024,'2026-09-09 22:38:56'),
('AE240006',202620271,'BEE22503',200015,'2026-09-10 22:44:42'),
('AE240006',202620271,'BEJ20303',200018,'2026-09-10 14:24:10'),
('AE240006',202620271,'BEE32402',200017,'2026-09-10 22:41:20'),
('AE240006',202620271,'UHB13102',100035,'2026-09-12 19:15:07'),
('AE240006',202620271,'UQU10302',100047,'2026-09-11 17:53:39'),
('AE240006',202620271,'BEJ20603',200022,'2026-09-09 18:31:10'),
('AE240007',202620271,'BEJ10303',200012,'2026-09-09 22:18:09'),
('AE240007',202620271,'BEE22503',200014,'2026-09-12 18:59:11'),
('AE240007',202620271,'BEE32402',200016,'2026-09-10 16:28:20'),
('AE240007',202620271,'UHB13102',100036,'2026-09-10 21:39:46'),
('AD250001',202620271,'BFC10403',200004,'2026-09-09 15:03:02'),
('AD250001',202620271,'BEE22503',200015,'2026-09-10 19:35:42'),
('AD250001',202620271,'BFC10303',200002,'2026-09-10 15:46:49'),
('AD250001',202620271,'BDA20303',200027,'2026-09-10 15:02:51'),
('AD250001',202620271,'BDA31203',200031,'2026-09-09 16:02:51'),
('AD250002',202620271,'BFC10403',200004,'2026-09-12 20:41:37'),
('AD250002',202620271,'BDA20303',200027,'2026-09-12 16:56:13'),
('AD250002',202620271,'BFC10303',200002,'2026-09-10 18:40:36'),
('AD250002',202620271,'BDA31203',200031,'2026-09-12 17:07:24'),
('AD250002',202620271,'BEE22503',200014,'2026-09-09 20:56:11'),
('AD250002',202620271,'UQU10302',100045,'2026-09-09 19:02:38'),
('AD250003',202620271,'BEE22503',200014,'2026-09-13 21:49:34'),
('AD250003',202620271,'BDA24103',200029,'2026-09-09 16:15:23'),
('AD250003',202620271,'BFC10303',200001,'2026-09-11 19:14:14'),
('AD250003',202620271,'BDA20303',200026,'2026-09-13 14:02:58'),
('AD250003',202620271,'UQI11202',100048,'2026-09-09 21:38:12'),
('AD250003',202620271,'UHB13102',100034,'2026-09-12 18:08:45'),
('AD240001',202620271,'BEE22503',200014,'2026-09-10 20:06:56'),
('AD240001',202620271,'BDA24103',200028,'2026-09-13 20:48:06'),
('AD240001',202620271,'BFC10403',200003,'2026-09-09 19:36:33'),
('AD240001',202620271,'BDA20303',200026,'2026-09-12 17:57:50'),
('AD240001',202620271,'UHB13102',100035,'2026-09-09 18:31:14'),
('AD260001',202620271,'BFC10303',200002,'2026-09-13 22:37:35'),
('AD260001',202620271,'BDA20303',200027,'2026-09-09 17:20:35'),
('AD260001',202620271,'BEE22503',200015,'2026-09-10 14:26:55'),
('AD260001',202620271,'BDA31203',200031,'2026-09-10 22:05:02'),
('AD260001',202620271,'UHB33103',100040,'2026-09-13 19:08:19'),
('AD260001',202620271,'UQI11202',100049,'2026-09-12 16:57:35'),
('AD260001',202620271,'BFC10403',200004,'2026-09-12 15:51:57'),
('AD260002',202620271,'BFC10403',200003,'2026-09-11 21:59:06'),
('AD260002',202620271,'BFC10303',200002,'2026-09-10 18:42:27'),
('AD260002',202620271,'BDA24103',200028,'2026-09-09 17:30:16'),
('AD260002',202620271,'BEE22503',200014,'2026-09-09 21:00:01'),
('AD260002',202620271,'UHB33103',100043,'2026-09-09 22:13:30'),
('AD240002',202620271,'BFC10303',200001,'2026-09-09 19:17:04'),
('AD240002',202620271,'BDA20303',200027,'2026-09-09 18:13:43'),
('AD240002',202620271,'BFC10403',200004,'2026-09-09 15:40:59'),
('AD240002',202620271,'BDA31203',200030,'2026-09-09 14:12:06'),
('AD240002',202620271,'UHB13102',100036,'2026-09-09 17:42:44'),
('AD240002',202620271,'BEE22503',200014,'2026-09-13 20:24:49'),
('AD230001',202620271,'BFC10403',200004,'2026-09-10 16:32:07'),
('AD230001',202620271,'BDA24103',200028,'2026-09-10 22:20:42'),
('AD230001',202620271,'BEE22503',200015,'2026-09-12 20:59:55'),
('AD230001',202620271,'BDA20303',200027,'2026-09-10 22:18:17'),
('AD230001',202620271,'UHB13102',100035,'2026-09-11 15:44:26'),
('AD240003',202620271,'BFC10403',200004,'2026-09-09 15:16:00'),
('AD240003',202620271,'BDA24103',200028,'2026-09-11 22:35:41'),
('AD240003',202620271,'BFC10303',200002,'2026-09-12 15:07:20');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AD240004',202620271,'BFC10403',200004,'2026-09-10 18:50:16'),
('AD240004',202620271,'BDA20303',200027,'2026-09-10 22:55:44'),
('AD240004',202620271,'BEE22503',200015,'2026-09-09 21:02:50'),
('AD240004',202620271,'BDA31203',200031,'2026-09-13 15:52:08'),
('AD240004',202620271,'UHB13102',100034,'2026-09-09 22:56:31'),
('AD240005',202620271,'BFC10403',200003,'2026-09-09 17:24:09'),
('AD240005',202620271,'BDA31203',200031,'2026-09-10 18:49:36'),
('AD240005',202620271,'BDA20303',200026,'2026-09-09 17:08:24'),
('AD240005',202620271,'BFC10303',200001,'2026-09-10 16:05:34'),
('AD240005',202620271,'BEE22503',200015,'2026-09-11 22:59:51'),
('AD240005',202620271,'UHB33103',100040,'2026-09-10 20:02:49'),
('AD240005',202620271,'UQI11202',100048,'2026-09-13 20:15:27'),
('AD240006',202620271,'BDA31203',200031,'2026-09-12 14:31:06'),
('AD240006',202620271,'BEE22503',200014,'2026-09-09 19:26:51'),
('AD240006',202620271,'BDA20303',200026,'2026-09-09 18:53:52'),
('AD240006',202620271,'BFC10303',200001,'2026-09-09 20:31:34'),
('AD240006',202620271,'UHB13102',100034,'2026-09-09 21:29:09'),
('AD240007',202620271,'BFC10303',200002,'2026-09-09 19:03:50'),
('AD240007',202620271,'BFC10403',200004,'2026-09-10 17:48:34'),
('AD240007',202620271,'BDA20303',200027,'2026-09-09 17:31:09'),
('AD250004',202620271,'BDA20303',200027,'2026-09-09 14:07:57'),
('AD250004',202620271,'BDA24103',200028,'2026-09-12 20:18:55'),
('AD250004',202620271,'BFC10303',200001,'2026-09-13 21:37:52'),
('AD250004',202620271,'BEE22503',200014,'2026-09-11 21:54:40'),
('AD250004',202620271,'UQU10302',100044,'2026-09-09 19:23:05'),
('AD250004',202620271,'UHB13102',100034,'2026-09-10 17:40:07'),
('AD250004',202620271,'BFC10403',200004,'2026-09-12 22:19:32');

INSERT INTO recommendation (matric_no, section_id, decision) VALUES
('AE250101',200014,'PENDING'),
('AE250101',200016,'PENDING'),
('AE250101',200019,'PENDING'),
('AE250101',200020,'PENDING'),
('AE250101',200022,'PENDING'),
('AE250101',200024,'PENDING');

INSERT INTO reg_audit (matric_no, course_code, section_id, action, changed_at)
SELECT matric_no, course_code, section_id, 'ADD', registered_at FROM registration ORDER BY registered_at;


-- fragments of Site C
USE smap_site_c;

INSERT INTO lecturer (staff_no, lecturer_name, faculty_code) VALUES
('01036','ASSOC. PROF. DR. YAP KAH HOE','FTK'),
('01037','TS. DR. HARITH BIN OTHMAN','FTK'),
('01038','DR. HAZIQ BIN AZMAN','FTK'),
('01039','AHMAD BIN ZAINAL','FAST'),
('01040','FARHAN BIN YUSOF','FAST'),
('01041','CHONG WEI JIE','FAST');

INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit, seat_taken) VALUES
(300001,202620271,'BNJ10203',1,'01036',10,7),
(300002,202620271,'BNJ10203',2,'01038',10,4),
(300003,202620271,'BNJ20903',1,'01036',10,1),
(300004,202620271,'BNJ20903',2,'01036',10,4),
(300005,202620271,'BNJ31303',1,'01036',10,4),
(300006,202620271,'BNJ31303',2,'01038',10,5),
(300007,202620271,'BNT20102',1,'01037',15,15),
(300008,202620271,'BNT20102',2,'01038',9,9),
(300009,202620271,'BWD10103',1,'01040',15,5),
(300010,202620271,'BWD10103',2,'01040',10,3),
(300011,202620271,'BWD21203',1,'01039',10,5),
(300012,202620271,'BWD21203',2,'01041',15,7),
(300013,202620271,'BWD30403',1,'01040',10,4),
(300014,202620271,'BWD30403',2,'01041',10,2),
(300015,202620271,'BWJ20303',1,'01040',15,15),
(300016,202620271,'BWJ20303',2,'01039',10,10);

INSERT INTO class_slot (section_id, day_no, start_time, end_time, room) VALUES
(300001,5,'10:00:00','12:00:00','PG-A101'),
(300001,2,'14:00:00','16:00:00','PG-DK1'),
(300002,3,'08:00:00','10:00:00','PG-B110'),
(300002,1,'14:00:00','16:00:00','PG-B110'),
(300003,5,'16:00:00','18:00:00','PG-A101'),
(300003,1,'12:00:00','14:00:00','PG-B110'),
(300004,2,'10:00:00','12:00:00','PG-A101'),
(300004,3,'08:00:00','10:00:00','PG-A101'),
(300005,2,'12:00:00','14:00:00','PG-B110'),
(300005,4,'10:00:00','12:00:00','PG-A101'),
(300006,4,'14:00:00','16:00:00','PG-B110'),
(300006,3,'14:00:00','16:00:00','PG-B110'),
(300007,1,'14:00:00','16:00:00','PG-A101'),
(300008,5,'08:00:00','10:00:00','PG-DK1'),
(300009,2,'08:00:00','10:00:00','PG-A101'),
(300009,1,'08:00:00','10:00:00','PG-LAB2'),
(300010,3,'08:00:00','10:00:00','PG-DK1'),
(300010,2,'14:00:00','16:00:00','PG-LAB2'),
(300011,1,'08:00:00','10:00:00','PG-DK1'),
(300011,5,'10:00:00','12:00:00','PG-DK1'),
(300012,5,'08:00:00','10:00:00','PG-LAB2'),
(300012,3,'12:00:00','14:00:00','PG-B110'),
(300013,5,'16:00:00','18:00:00','PG-B110'),
(300013,2,'16:00:00','18:00:00','PG-LAB2'),
(300014,2,'14:00:00','16:00:00','PG-B110'),
(300014,5,'16:00:00','18:00:00','PG-DK1'),
(300015,4,'14:00:00','16:00:00','PG-A101'),
(300015,5,'14:00:00','16:00:00','PG-LAB2'),
(300016,2,'10:00:00','12:00:00','PG-DK1'),
(300016,5,'16:00:00','18:00:00','PG-A204');

INSERT INTO student (matric_no, full_name, prog_code, year_of_study, credits_obtained, student_status) VALUES
('AN250101','DINESH A/L RAVINDRAN','BNE',2,36,'ACTIVE'),
('AN230001','PRIYA A/P MURUGAN','BNE',4,112,'ACTIVE'),
('AN230002','IRFAN BIN ROSLAN','BNE',4,115,'ACTIVE'),
('AN250002','SITI HAJAR BINTI ROSLAN','BNE',2,40,'ACTIVE'),
('AN250003','AHMAD BIN SALLEH','BNE',2,37,'ACTIVE'),
('AN240001','CHONG MEI LING','BNE',3,79,'ACTIVE'),
('AN260001','ZULHILMI BIN ZAINAL','BNE',1,2,'ACTIVE'),
('AN260002','TAN JUN HAO','BNE',1,5,'ACTIVE'),
('AN250004','ARJUN A/L KUMAR','BNE',2,44,'ACTIVE'),
('AN250005','LEE XIN YI','BNE',2,36,'ACTIVE'),
('AN250006','THARANI A/P MURUGAN','BNE',2,37,'ACTIVE'),
('AN240002','AMIRUL BIN ROSLAN','BNE',3,76,'ACTIVE'),
('AN230003','HAZIQ BIN RAHMAN','BNE',4,108,'ACTIVE'),
('AN240003','WONG SHI HUI','BNE',3,79,'ACTIVE'),
('AN240004','AMIRUL BIN RAHMAN','BNE',3,74,'ACTIVE'),
('AW250001','ALYA BINTI YUSOF','BWW',2,38,'ACTIVE'),
('AW250002','IRFAN BIN SALLEH','BWW',2,41,'ACTIVE'),
('AW240001','ALYA BINTI RAHMAN','BWW',3,76,'ACTIVE'),
('AW230001','AMIRUL BIN ISMAIL','BWW',4,108,'ACTIVE'),
('AW250003','DANIAL BIN ISMAIL','BWW',2,39,'ACTIVE'),
('AW240002','NURUL IZZAH BINTI ZAINAL','BWW',3,75,'ACTIVE'),
('AW240003','SITI HAJAR BINTI SALLEH','BWW',3,77,'ACTIVE'),
('AW240004','TAN JIA YI','BWW',3,75,'ACTIVE'),
('AW230002','NUR AINA BINTI SALLEH','BWW',4,110,'ACTIVE'),
('AW250004','GOH WEI JIE','BWW',2,44,'ACTIVE'),
('AW240005','BALQIS BINTI OTHMAN','BWW',3,72,'ACTIVE'),
('AW250005','TEOH WEI JIE','BWW',2,37,'ACTIVE'),
('AW240006','TAN MEI LING','BWW',3,72,'ACTIVE'),
('AW250006','CHONG ZHI XUAN','BWW',2,36,'ACTIVE');

INSERT INTO completed_course (matric_no, course_code, grade) VALUES
('AN250101','UHB13102','C+'),
('AN230001','BNJ20903','B'),
('AN230002','BNJ20903','B-'),
('AN230002','UHB13102','B'),
('AN250002','BNJ20903','B'),
('AN240001','BNJ20903','A'),
('AN240001','UHB13102','A-'),
('AN250004','UHB13102','B'),
('AN250005','BNJ20903','B-'),
('AN250006','BNJ20903','B+'),
('AN250006','UHB13102','C+'),
('AN240002','UHB13102','B'),
('AN230003','BNJ20903','B+'),
('AN240003','BNJ20903','A'),
('AN240003','UHB13102','A'),
('AN240004','BNJ20903','B-'),
('AW250002','BWD10103','C+'),
('AW250002','UHB13102','B-'),
('AW240001','UHB13102','B+'),
('AW250003','BWD10103','A-'),
('AW240002','BWD10103','A-'),
('AW240002','UHB13102','B-'),
('AW240004','UHB13102','B+'),
('AW230002','BWD10103','C+'),
('AW240005','BWD10103','B-'),
('AW240006','BWD10103','A'),
('AW240006','UHB13102','C+');

INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AN230001',202620271,'BWJ20303',300015,'2026-09-09 21:39:37'),
('AN230001',202620271,'BPA20303',100025,'2026-09-09 21:12:41'),
('AN230001',202620271,'BNT20102',300007,'2026-09-10 20:42:39'),
('AN230001',202620271,'BNJ31303',300005,'2026-09-13 16:43:03'),
('AN230001',202620271,'BNJ10203',300001,'2026-09-12 16:28:52'),
('AN230001',202620271,'UHB13102',100035,'2026-09-12 22:28:20'),
('AN230002',202620271,'BWJ20303',300016,'2026-09-09 17:18:23'),
('AN230002',202620271,'BNJ10203',300002,'2026-09-11 15:46:30'),
('AN230002',202620271,'BPA20303',100026,'2026-09-12 16:39:59'),
('AN230002',202620271,'BNJ31303',300006,'2026-09-13 20:51:15'),
('AN230002',202620271,'UQI11202',100050,'2026-09-10 21:00:11'),
('AN230002',202620271,'UHB33103',100039,'2026-09-11 14:49:59'),
('AN250002',202620271,'BWJ20303',300016,'2026-09-13 19:05:47'),
('AN250002',202620271,'BNJ31303',300006,'2026-09-09 22:41:08'),
('AN250002',202620271,'BPA20303',100026,'2026-09-09 20:36:59'),
('AN250003',202620271,'BNJ20903',300004,'2026-09-09 14:55:35'),
('AN250003',202620271,'BWJ20303',300015,'2026-09-09 16:01:56'),
('AN250003',202620271,'BNT20102',300007,'2026-09-09 14:12:44'),
('AN250003',202620271,'BPA20303',100026,'2026-09-13 14:37:58'),
('AN240001',202620271,'BNJ31303',300006,'2026-09-10 17:40:36'),
('AN240001',202620271,'BPA20303',100026,'2026-09-09 16:48:12'),
('AN240001',202620271,'BNJ10203',300002,'2026-09-11 17:03:38'),
('AN240001',202620271,'UHB33103',100039,'2026-09-10 18:59:31'),
('AN240001',202620271,'UQI11202',100050,'2026-09-09 19:21:26'),
('AN260001',202620271,'BNJ20903',300004,'2026-09-10 21:29:32'),
('AN260001',202620271,'BNJ10203',300001,'2026-09-09 16:05:30'),
('AN260001',202620271,'BNT20102',300007,'2026-09-13 14:20:17'),
('AN260001',202620271,'BPA20303',100026,'2026-09-09 15:07:27'),
('AN260001',202620271,'UQI11202',100051,'2026-09-09 21:50:32'),
('AN260001',202620271,'UHB13102',100035,'2026-09-12 20:15:25'),
('AN260001',202620271,'BWJ20303',300015,'2026-09-10 16:02:01'),
('AN260002',202620271,'BNJ10203',300002,'2026-09-10 22:08:54'),
('AN260002',202620271,'BNJ20903',300003,'2026-09-12 22:06:31'),
('AN260002',202620271,'BNT20102',300008,'2026-09-10 15:42:35'),
('AN260002',202620271,'UQI11202',100049,'2026-09-09 15:41:30'),
('AN260002',202620271,'UQU10302',100045,'2026-09-10 14:39:18'),
('AN250004',202620271,'BPA20303',100025,'2026-09-09 15:43:50'),
('AN250004',202620271,'BNT20102',300008,'2026-09-09 16:15:13'),
('AN250004',202620271,'BWJ20303',300015,'2026-09-09 22:54:43'),
('AN250004',202620271,'BNJ20903',300004,'2026-09-13 18:55:34'),
('AN250004',202620271,'BNJ10203',300001,'2026-09-09 19:35:31'),
('AN250004',202620271,'UQI11202',100051,'2026-09-12 20:41:38'),
('AN250004',202620271,'UHB33103',100039,'2026-09-12 21:30:54'),
('AN250005',202620271,'BPA20303',100025,'2026-09-13 17:12:40'),
('AN250005',202620271,'BNJ31303',300005,'2026-09-10 17:42:04'),
('AN250005',202620271,'BNJ10203',300001,'2026-09-13 16:01:14'),
('AN250005',202620271,'BWJ20303',300015,'2026-09-13 16:23:22'),
('AN250006',202620271,'BWJ20303',300015,'2026-09-09 19:39:53'),
('AN250006',202620271,'BPA20303',100025,'2026-09-10 20:48:56'),
('AN250006',202620271,'BNJ10203',300002,'2026-09-09 21:55:53'),
('AN250006',202620271,'BNJ31303',300005,'2026-09-09 22:03:29'),
('AN250006',202620271,'BNT20102',300008,'2026-09-09 15:31:30'),
('AN250006',202620271,'UHB33103',100039,'2026-09-11 15:17:34'),
('AN240002',202620271,'BNJ20903',300004,'2026-09-12 21:22:47'),
('AN240002',202620271,'BPA20303',100025,'2026-09-13 17:39:03'),
('AN240002',202620271,'BNJ10203',300001,'2026-09-10 15:01:43'),
('AN240002',202620271,'BNT20102',300007,'2026-09-09 17:33:55'),
('AN240002',202620271,'UHB33103',100038,'2026-09-10 21:18:47'),
('AN240002',202620271,'UQI11202',100049,'2026-09-09 17:56:24'),
('AN230003',202620271,'BWJ20303',300016,'2026-09-10 14:59:33');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AN230003',202620271,'BNT20102',300007,'2026-09-10 18:30:54'),
('AN230003',202620271,'BNJ10203',300001,'2026-09-10 15:29:26'),
('AN230003',202620271,'BPA20303',100026,'2026-09-10 20:06:04'),
('AN230003',202620271,'UHB13102',100034,'2026-09-10 20:05:25'),
('AN230003',202620271,'BNJ31303',300006,'2026-09-09 14:17:28'),
('AN240003',202620271,'BNJ31303',300005,'2026-09-12 22:38:26'),
('AN240003',202620271,'BWJ20303',300016,'2026-09-09 21:36:50'),
('AN240003',202620271,'BNT20102',300007,'2026-09-10 22:41:51'),
('AN240003',202620271,'UHB33103',100041,'2026-09-09 20:55:19'),
('AN240003',202620271,'UQU10302',100047,'2026-09-09 17:15:09'),
('AN240004',202620271,'BPA20303',100026,'2026-09-09 22:49:55'),
('AN240004',202620271,'BWJ20303',300016,'2026-09-10 17:23:51'),
('AN240004',202620271,'BNJ31303',300006,'2026-09-09 19:01:13'),
('AN240004',202620271,'BNT20102',300007,'2026-09-13 18:52:37'),
('AN240004',202620271,'BNJ10203',300001,'2026-09-12 20:38:38'),
('AN240004',202620271,'UHB13102',100035,'2026-09-10 17:55:16'),
('AN240004',202620271,'UQU10302',100044,'2026-09-13 21:16:24'),
('AW250001',202620271,'BWD10103',300009,'2026-09-10 22:46:28'),
('AW250001',202620271,'BNT20102',300008,'2026-09-10 16:15:01'),
('AW250001',202620271,'BWJ20303',300016,'2026-09-13 20:44:17'),
('AW250001',202620271,'UHB13102',100034,'2026-09-10 16:15:48'),
('AW250002',202620271,'BWD21203',300011,'2026-09-10 17:25:56'),
('AW250002',202620271,'BNT20102',300007,'2026-09-12 20:11:19'),
('AW250002',202620271,'BWD30403',300013,'2026-09-10 20:22:08'),
('AW250002',202620271,'BWJ20303',300015,'2026-09-09 18:26:18'),
('AW250002',202620271,'UQU10302',100044,'2026-09-10 14:19:37'),
('AW250002',202620271,'UHB33103',100042,'2026-09-10 22:02:27'),
('AW240001',202620271,'BWD10103',300010,'2026-09-09 21:37:08'),
('AW240001',202620271,'BWD21203',300012,'2026-09-09 16:31:56'),
('AW240001',202620271,'BWJ20303',300015,'2026-09-12 18:51:51'),
('AW240001',202620271,'BNT20102',300007,'2026-09-10 20:37:45'),
('AW240001',202620271,'UQU10302',100044,'2026-09-10 20:08:55'),
('AW240001',202620271,'UHB33103',100039,'2026-09-09 17:42:00'),
('AW230001',202620271,'BNT20102',300007,'2026-09-09 17:06:44'),
('AW230001',202620271,'BWD10103',300009,'2026-09-11 19:14:21'),
('AW230001',202620271,'BWJ20303',300016,'2026-09-09 20:28:45'),
('AW230001',202620271,'BWD21203',300012,'2026-09-09 21:29:09'),
('AW230001',202620271,'UQU10302',100047,'2026-09-11 15:35:37'),
('AW230001',202620271,'UHB13102',100034,'2026-09-09 18:42:43'),
('AW250003',202620271,'BNT20102',300008,'2026-09-09 18:08:40'),
('AW250003',202620271,'BWD30403',300013,'2026-09-12 22:03:01'),
('AW250003',202620271,'BWJ20303',300015,'2026-09-09 15:07:18'),
('AW250003',202620271,'BWD21203',300011,'2026-09-09 20:22:22'),
('AW250003',202620271,'UHB13102',100036,'2026-09-11 15:42:09'),
('AW240002',202620271,'BNT20102',300008,'2026-09-09 17:39:55'),
('AW240002',202620271,'BWD30403',300014,'2026-09-11 14:00:26'),
('AW240002',202620271,'BWJ20303',300015,'2026-09-11 19:43:49'),
('AW240002',202620271,'UHB33103',100041,'2026-09-09 14:32:53'),
('AW240003',202620271,'BWJ20303',300016,'2026-09-11 22:28:12'),
('AW240003',202620271,'BWD10103',300009,'2026-09-13 15:21:30'),
('AW240003',202620271,'BNT20102',300007,'2026-09-12 20:16:43'),
('AW240003',202620271,'BWD21203',300012,'2026-09-11 22:39:47'),
('AW240003',202620271,'UHB13102',100034,'2026-09-09 20:16:22'),
('AW240003',202620271,'UQI11202',100049,'2026-09-12 16:18:18'),
('AW240004',202620271,'BWJ20303',300016,'2026-09-09 21:10:05'),
('AW240004',202620271,'BWD21203',300011,'2026-09-09 16:27:50'),
('AW240004',202620271,'BNT20102',300008,'2026-09-09 16:22:58'),
('AW240004',202620271,'BWD10103',300010,'2026-09-13 18:00:29'),
('AW240004',202620271,'UHB33103',100043,'2026-09-10 22:51:38'),
('AW230002',202620271,'BWD30403',300014,'2026-09-11 19:14:03');
INSERT INTO registration (matric_no, term_id, course_code, section_id, registered_at) VALUES
('AW230002',202620271,'BWJ20303',300015,'2026-09-13 14:24:55'),
('AW230002',202620271,'BWD21203',300012,'2026-09-09 21:20:59'),
('AW230002',202620271,'BNT20102',300007,'2026-09-10 19:15:10'),
('AW230002',202620271,'UQU10302',100044,'2026-09-10 15:44:11'),
('AW230002',202620271,'UHB13102',100034,'2026-09-09 19:00:48'),
('AW250004',202620271,'BNT20102',300008,'2026-09-10 22:58:53'),
('AW250004',202620271,'BWD21203',300011,'2026-09-10 20:28:30'),
('AW250004',202620271,'BWJ20303',300016,'2026-09-10 20:16:05'),
('AW250004',202620271,'BWD10103',300010,'2026-09-12 19:57:50'),
('AW250004',202620271,'UQI11202',100051,'2026-09-10 20:16:15'),
('AW250004',202620271,'UQU10302',100045,'2026-09-09 15:06:26'),
('AW240005',202620271,'BWJ20303',300015,'2026-09-11 22:46:10'),
('AW240005',202620271,'BWD30403',300013,'2026-09-10 19:41:39'),
('AW240005',202620271,'BWD21203',300011,'2026-09-10 15:02:16'),
('AW240005',202620271,'BNT20102',300008,'2026-09-09 20:49:51'),
('AW240005',202620271,'UHB13102',100035,'2026-09-10 20:34:56'),
('AW240005',202620271,'UQI11202',100048,'2026-09-09 22:25:45'),
('AW250005',202620271,'BWD10103',300009,'2026-09-13 15:26:15'),
('AW250005',202620271,'BNT20102',300007,'2026-09-09 17:29:24'),
('AW250005',202620271,'BWD21203',300012,'2026-09-12 16:24:13'),
('AW250005',202620271,'BWJ20303',300015,'2026-09-09 20:51:48'),
('AW250005',202620271,'UQU10302',100044,'2026-09-09 14:10:50'),
('AW250005',202620271,'UQI11202',100050,'2026-09-12 16:51:28'),
('AW240006',202620271,'BWD21203',300012,'2026-09-09 20:54:02'),
('AW240006',202620271,'BWD30403',300013,'2026-09-11 16:48:51'),
('AW240006',202620271,'BWJ20303',300015,'2026-09-09 21:06:34'),
('AW240006',202620271,'BNT20102',300007,'2026-09-10 20:43:34'),
('AW240006',202620271,'UHB33103',100041,'2026-09-11 17:45:12'),
('AW240006',202620271,'UQI11202',100050,'2026-09-09 20:57:29'),
('AW250006',202620271,'BWD10103',300009,'2026-09-09 17:00:00'),
('AW250006',202620271,'BWD21203',300012,'2026-09-09 16:46:08'),
('AW250006',202620271,'BNT20102',300007,'2026-09-09 21:30:27'),
('AW250006',202620271,'BWJ20303',300015,'2026-09-10 20:48:02'),
('AW250006',202620271,'UHB13102',100035,'2026-09-12 16:27:23'),
('AW250006',202620271,'UQU10302',100044,'2026-09-10 20:10:57');

INSERT INTO reg_audit (matric_no, course_code, section_id, action, changed_at)
SELECT matric_no, course_code, section_id, 'ADD', registered_at FROM registration ORDER BY registered_at;


-- vertical fragment and accounts (Site A). Password of every account: Demo@123
USE smap_site_a;

INSERT INTO student_contact (matric_no, ic_no, address1, address2, address3, postcode, district, state, phone_house, phone_mobile, alt_email, address_updated_at) VALUES
('AI240101','040521-00-0001','NO 143, JALAN KENANGA 9','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000001','ai240101@example.com',NULL),
('AE250101','051224-00-0002','NO 113, JALAN SERI GADING 10','TAMAN MAJU','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000002','ae250101@example.com',NULL),
('AN250101','050805-00-0003','NO 140, JALAN SERI GADING 7','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000003','an250101@example.com',NULL),
('AI250001','050104-00-0004','NO 108, JALAN KENANGA 10','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000004','ai250001@example.com',NULL),
('AI230001','030203-00-0005','NO 20, JALAN KENANGA 8','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000005','ai230001@example.com',NULL),
('AI260001','060507-00-0006','NO 117, JALAN MELATI 3','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000006','ai260001@example.com',NULL),
('AI240002','041225-00-0007','NO 5, JALAN MAWAR 1','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000007','ai240002@example.com',NULL),
('AI260002','060525-00-0008','NO 70, JALAN MAWAR 4','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000008','ai260002@example.com',NULL),
('AI240003','040623-00-0009','NO 145, JALAN MAWAR 9','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000009','ai240003@example.com',NULL),
('AI240004','041208-00-0010','NO 173, JALAN SERI GADING 11','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000010','ai240004@example.com',NULL),
('AI260003','060411-00-0011','NO 77, JALAN SERI GADING 6','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000011','ai260003@example.com',NULL),
('AI240005','041021-00-0012','NO 21, JALAN CEMPAKA 3','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000012','ai240005@example.com',NULL),
('AI260004','061221-00-0013','NO 117, JALAN MELATI 2','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000013','ai260004@example.com',NULL),
('AI250002','050909-00-0014','NO 168, JALAN MAWAR 10','TAMAN MAJU','','75450','MELAKA TENGAH','MELAKA','','+60100000014','ai250002@example.com',NULL),
('AI250003','051002-00-0015','NO 111, JALAN MELATI 3','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000015','ai250003@example.com',NULL),
('AI240006','040219-00-0016','NO 37, JALAN KENANGA 2','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000016','ai240006@example.com',NULL),
('AI240007','041104-00-0017','NO 175, JALAN KENANGA 9','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000017','ai240007@example.com',NULL),
('AI240008','040310-00-0018','NO 161, JALAN MAWAR 12','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000018','ai240008@example.com',NULL),
('AI240009','040803-00-0019','NO 74, JALAN CEMPAKA 12','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000019','ai240009@example.com',NULL),
('AI240010','041011-00-0020','NO 84, JALAN SERI GADING 11','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000020','ai240010@example.com',NULL),
('AI230002','030920-00-0021','NO 135, JALAN MAWAR 8','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000021','ai230002@example.com',NULL),
('AI250004','050324-00-0022','NO 143, JALAN KENANGA 4','TAMAN UNIVERSITI','','84600','MUAR','JOHOR','','+60100000022','ai250004@example.com',NULL),
('AI240011','040107-00-0023','NO 120, JALAN SERI GADING 4','TAMAN MAJU','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000023','ai240011@example.com',NULL),
('AI260005','060410-00-0024','NO 103, JALAN MELATI 8','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000024','ai260005@example.com',NULL),
('AI250005','050105-00-0025','NO 97, JALAN SERI GADING 7','TAMAN MAJU','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000025','ai250005@example.com',NULL),
('AI240012','040702-00-0026','NO 103, JALAN CEMPAKA 10','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000026','ai240012@example.com',NULL),
('AI260006','060215-00-0027','NO 171, JALAN MAWAR 11','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000027','ai260006@example.com',NULL),
('AI240013','041015-00-0028','NO 50, JALAN MELATI 7','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000028','ai240013@example.com',NULL),
('AI240014','040907-00-0029','NO 23, JALAN CEMPAKA 1','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000029','ai240014@example.com',NULL),
('AI240015','041207-00-0030','NO 69, JALAN SERI GADING 2','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000030','ai240015@example.com',NULL),
('AI250006','050807-00-0031','NO 152, JALAN MAWAR 8','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000031','ai250006@example.com',NULL),
('AI260007','060515-00-0032','NO 179, JALAN MELATI 4','TAMAN MAJU','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000032','ai260007@example.com',NULL),
('AI230003','030403-00-0033','NO 168, JALAN KENANGA 1','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000033','ai230003@example.com',NULL),
('AI260008','060316-00-0034','NO 119, JALAN MELATI 12','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000034','ai260008@example.com',NULL),
('AI250007','051203-00-0035','NO 180, JALAN MELATI 3','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000035','ai250007@example.com',NULL),
('AI230004','030419-00-0036','NO 138, JALAN MELATI 5','TAMAN UNIVERSITI','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000036','ai230004@example.com',NULL),
('AI240016','040421-00-0037','NO 50, JALAN KENANGA 12','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000037','ai240016@example.com',NULL),
('AI260009','060103-00-0038','NO 144, JALAN KENANGA 10','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000038','ai260009@example.com',NULL),
('AI230005','030320-00-0039','NO 155, JALAN MELATI 8','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000039','ai230005@example.com',NULL),
('AI240017','040922-00-0040','NO 22, JALAN KENANGA 4','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000040','ai240017@example.com',NULL),
('AI240018','040428-00-0041','NO 80, JALAN MAWAR 2','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000041','ai240018@example.com',NULL),
('AI240019','040315-00-0042','NO 127, JALAN MAWAR 12','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000042','ai240019@example.com',NULL),
('AI240020','040210-00-0043','NO 80, JALAN MELATI 1','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000043','ai240020@example.com',NULL),
('AI240021','041011-00-0044','NO 176, JALAN CEMPAKA 10','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000044','ai240021@example.com',NULL),
('AI250008','050111-00-0045','NO 76, JALAN SERI GADING 7','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000045','ai250008@example.com',NULL),
('AI260010','060828-00-0046','NO 51, JALAN MAWAR 2','TAMAN MAJU','','75450','MELAKA TENGAH','MELAKA','','+60100000046','ai260010@example.com',NULL),
('AI240022','040524-00-0047','NO 110, JALAN SERI GADING 8','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000047','ai240022@example.com',NULL),
('AI230006','030103-00-0048','NO 126, JALAN CEMPAKA 12','PARIT JELUTONG','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000048','ai230006@example.com',NULL),
('AI240023','040714-00-0049','NO 16, JALAN KENANGA 7','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000049','ai240023@example.com',NULL),
('AI260011','060426-00-0050','NO 50, JALAN MELATI 5','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000050','ai260011@example.com',NULL),
('AI240024','041020-00-0051','NO 120, JALAN MELATI 11','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000051','ai240024@example.com',NULL),
('AI240025','040827-00-0052','NO 46, JALAN MELATI 12','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000052','ai240025@example.com',NULL),
('AI250009','050521-00-0053','NO 93, JALAN CEMPAKA 10','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000053','ai250009@example.com',NULL),
('AP250001','050411-00-0054','NO 180, JALAN CEMPAKA 1','TAMAN UNIVERSITI','','84600','MUAR','JOHOR','','+60100000054','ap250001@example.com',NULL),
('AP250002','050417-00-0055','NO 70, JALAN MAWAR 10','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000055','ap250002@example.com',NULL),
('AP250003','051210-00-0056','NO 130, JALAN MELATI 8','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000056','ap250003@example.com',NULL),
('AP250004','050202-00-0057','NO 53, JALAN MELATI 1','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000057','ap250004@example.com',NULL),
('AP230001','030523-00-0058','NO 29, JALAN MELATI 6','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000058','ap230001@example.com',NULL),
('AP250005','050926-00-0059','NO 101, JALAN SERI GADING 2','TAMAN UNIVERSITI','','75450','MELAKA TENGAH','MELAKA','','+60100000059','ap250005@example.com',NULL),
('AP250006','050922-00-0060','NO 110, JALAN SERI GADING 12','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000060','ap250006@example.com',NULL);
INSERT INTO student_contact (matric_no, ic_no, address1, address2, address3, postcode, district, state, phone_house, phone_mobile, alt_email, address_updated_at) VALUES
('AP250007','051205-00-0061','NO 60, JALAN SERI GADING 3','TAMAN MAJU','','75450','MELAKA TENGAH','MELAKA','','+60100000061','ap250007@example.com',NULL),
('AP260001','061108-00-0062','NO 115, JALAN CEMPAKA 1','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000062','ap260001@example.com',NULL),
('AP240001','040427-00-0063','NO 41, JALAN MAWAR 8','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000063','ap240001@example.com',NULL),
('AP250008','051228-00-0064','NO 13, JALAN SERI GADING 2','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000064','ap250008@example.com',NULL),
('AP260002','060507-00-0065','NO 48, JALAN KENANGA 5','PARIT JELUTONG','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000065','ap260002@example.com',NULL),
('AP250009','050410-00-0066','NO 152, JALAN MELATI 4','TAMAN UNIVERSITI','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000066','ap250009@example.com',NULL),
('AP240002','040716-00-0067','NO 121, JALAN MAWAR 5','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000067','ap240002@example.com',NULL),
('AF230001','031227-00-0068','NO 20, JALAN SERI GADING 1','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000068','af230001@example.com',NULL),
('AF250001','050603-00-0069','NO 126, JALAN MAWAR 11','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000069','af250001@example.com',NULL),
('AF230002','030827-00-0070','NO 168, JALAN SERI GADING 2','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000070','af230002@example.com',NULL),
('AF230003','030325-00-0071','NO 114, JALAN KENANGA 10','TAMAN UNIVERSITI','','84600','MUAR','JOHOR','','+60100000071','af230003@example.com',NULL),
('AF260001','060623-00-0072','NO 147, JALAN SERI GADING 11','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000072','af260001@example.com',NULL),
('AF250002','050828-00-0073','NO 93, JALAN MELATI 10','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000073','af250002@example.com',NULL),
('AF230004','030807-00-0074','NO 159, JALAN KENANGA 1','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000074','af230004@example.com',NULL),
('AF260002','060628-00-0075','NO 150, JALAN MELATI 1','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000075','af260002@example.com',NULL),
('AF240001','040823-00-0076','NO 70, JALAN MELATI 6','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000076','af240001@example.com',NULL),
('AF260003','060714-00-0077','NO 8, JALAN CEMPAKA 5','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000077','af260003@example.com',NULL),
('AF260004','061219-00-0078','NO 139, JALAN SERI GADING 5','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000078','af260004@example.com',NULL),
('AF230005','031028-00-0079','NO 44, JALAN MAWAR 2','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000079','af230005@example.com',NULL),
('AF240002','040512-00-0080','NO 143, JALAN MAWAR 4','PARIT JELUTONG','','84600','MUAR','JOHOR','','+60100000080','af240002@example.com',NULL),
('AF240003','040909-00-0081','NO 51, JALAN CEMPAKA 9','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000081','af240003@example.com',NULL),
('AE250002','050217-00-0082','NO 137, JALAN KENANGA 2','TAMAN UNIVERSITI','','75450','MELAKA TENGAH','MELAKA','','+60100000082','ae250002@example.com',NULL),
('AE260001','060205-00-0083','NO 126, JALAN MAWAR 5','TAMAN UNIVERSITI','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000083','ae260001@example.com',NULL),
('AE240001','040808-00-0084','NO 90, JALAN CEMPAKA 5','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000084','ae240001@example.com',NULL),
('AE260002','060407-00-0085','NO 144, JALAN MELATI 8','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000085','ae260002@example.com',NULL),
('AE250003','050525-00-0086','NO 164, JALAN CEMPAKA 9','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000086','ae250003@example.com',NULL),
('AE230001','030205-00-0087','NO 132, JALAN SERI GADING 6','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000087','ae230001@example.com',NULL),
('AE250004','050216-00-0088','NO 135, JALAN SERI GADING 5','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000088','ae250004@example.com',NULL),
('AE240002','040919-00-0089','NO 102, JALAN CEMPAKA 9','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000089','ae240002@example.com',NULL),
('AE250005','050714-00-0090','NO 76, JALAN MAWAR 10','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000090','ae250005@example.com',NULL),
('AE250006','050217-00-0091','NO 127, JALAN KENANGA 6','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000091','ae250006@example.com',NULL),
('AE260003','061028-00-0092','NO 58, JALAN SERI GADING 2','TAMAN UNIVERSITI','','75450','MELAKA TENGAH','MELAKA','','+60100000092','ae260003@example.com',NULL),
('AE240003','040616-00-0093','NO 114, JALAN SERI GADING 5','PARIT JELUTONG','','84600','MUAR','JOHOR','','+60100000093','ae240003@example.com',NULL),
('AE240004','041101-00-0094','NO 147, JALAN KENANGA 3','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000094','ae240004@example.com',NULL),
('AE240005','040725-00-0095','NO 142, JALAN SERI GADING 7','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000095','ae240005@example.com',NULL),
('AE250007','051117-00-0096','NO 54, JALAN CEMPAKA 12','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000096','ae250007@example.com',NULL),
('AE230002','031109-00-0097','NO 18, JALAN MAWAR 2','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000097','ae230002@example.com',NULL),
('AE240006','041110-00-0098','NO 24, JALAN SERI GADING 4','TAMAN UNIVERSITI','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000098','ae240006@example.com',NULL),
('AE240007','040819-00-0099','NO 24, JALAN CEMPAKA 8','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000099','ae240007@example.com',NULL),
('AD250001','050524-00-0100','NO 51, JALAN CEMPAKA 8','TAMAN MAJU','','75450','MELAKA TENGAH','MELAKA','','+60100000100','ad250001@example.com',NULL),
('AD250002','050714-00-0101','NO 110, JALAN CEMPAKA 2','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000101','ad250002@example.com',NULL),
('AD250003','051209-00-0102','NO 117, JALAN SERI GADING 11','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000102','ad250003@example.com',NULL),
('AD240001','040713-00-0103','NO 87, JALAN SERI GADING 2','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000103','ad240001@example.com',NULL),
('AD260001','060715-00-0104','NO 175, JALAN SERI GADING 2','PARIT JELUTONG','','84600','MUAR','JOHOR','','+60100000104','ad260001@example.com',NULL),
('AD260002','060704-00-0105','NO 156, JALAN SERI GADING 7','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000105','ad260002@example.com',NULL),
('AD240002','041014-00-0106','NO 131, JALAN MELATI 9','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000106','ad240002@example.com',NULL),
('AD230001','031117-00-0107','NO 168, JALAN KENANGA 3','TAMAN MELEWAR','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000107','ad230001@example.com',NULL),
('AD240003','040527-00-0108','NO 116, JALAN SERI GADING 2','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000108','ad240003@example.com',NULL),
('AD240004','040903-00-0109','NO 134, JALAN MELATI 3','TAMAN MELEWAR','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000109','ad240004@example.com',NULL),
('AD240005','040502-00-0110','NO 6, JALAN MELATI 11','TAMAN UNIVERSITI','','84600','MUAR','JOHOR','','+60100000110','ad240005@example.com',NULL),
('AD240006','040319-00-0111','NO 49, JALAN SERI GADING 4','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000111','ad240006@example.com',NULL),
('AD240007','040303-00-0112','NO 108, JALAN MAWAR 3','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000112','ad240007@example.com',NULL),
('AD250004','050312-00-0113','NO 137, JALAN CEMPAKA 3','TAMAN MAJU','','84600','MUAR','JOHOR','','+60100000113','ad250004@example.com',NULL),
('AN230001','030920-00-0114','NO 28, JALAN SERI GADING 1','TAMAN MAJU','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000114','an230001@example.com',NULL),
('AN230002','030319-00-0115','NO 5, JALAN MELATI 6','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000115','an230002@example.com',NULL),
('AN250002','050515-00-0116','NO 69, JALAN KENANGA 7','TAMAN MELEWAR','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000116','an250002@example.com',NULL),
('AN250003','050120-00-0117','NO 89, JALAN MAWAR 8','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000117','an250003@example.com',NULL),
('AN240001','041108-00-0118','NO 137, JALAN MAWAR 10','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000118','an240001@example.com',NULL),
('AN260001','060707-00-0119','NO 117, JALAN MAWAR 11','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000119','an260001@example.com',NULL),
('AN260002','060904-00-0120','NO 151, JALAN CEMPAKA 9','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000120','an260002@example.com',NULL);
INSERT INTO student_contact (matric_no, ic_no, address1, address2, address3, postcode, district, state, phone_house, phone_mobile, alt_email, address_updated_at) VALUES
('AN250004','050610-00-0121','NO 26, JALAN KENANGA 12','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000121','an250004@example.com',NULL),
('AN250005','050724-00-0122','NO 174, JALAN CEMPAKA 8','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000122','an250005@example.com',NULL),
('AN250006','050312-00-0123','NO 83, JALAN KENANGA 8','TAMAN MELEWAR','','84600','MUAR','JOHOR','','+60100000123','an250006@example.com',NULL),
('AN240002','041113-00-0124','NO 59, JALAN SERI GADING 4','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000124','an240002@example.com',NULL),
('AN230003','031228-00-0125','NO 164, JALAN KENANGA 4','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000125','an230003@example.com',NULL),
('AN240003','040312-00-0126','NO 123, JALAN KENANGA 8','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000126','an240003@example.com',NULL),
('AN240004','040121-00-0127','NO 6, JALAN CEMPAKA 1','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000127','an240004@example.com',NULL),
('AW250001','050123-00-0128','NO 101, JALAN MAWAR 3','TAMAN MELEWAR','','50480','KUALA LUMPUR','W.P. KUALA LUMPUR','','+60100000128','aw250001@example.com',NULL),
('AW250002','050106-00-0129','NO 101, JALAN MAWAR 7','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000129','aw250002@example.com',NULL),
('AW240001','040326-00-0130','NO 128, JALAN SERI GADING 11','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000130','aw240001@example.com',NULL),
('AW230001','031004-00-0131','NO 37, JALAN SERI GADING 8','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000131','aw230001@example.com',NULL),
('AW250003','051213-00-0132','NO 105, JALAN KENANGA 6','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000132','aw250003@example.com',NULL),
('AW240002','040304-00-0133','NO 120, JALAN SERI GADING 12','PARIT JELUTONG','','86400','BATU PAHAT','JOHOR','','+60100000133','aw240002@example.com',NULL),
('AW240003','040609-00-0134','NO 31, JALAN MAWAR 7','TAMAN UNIVERSITI','','75450','MELAKA TENGAH','MELAKA','','+60100000134','aw240003@example.com',NULL),
('AW240004','041124-00-0135','NO 68, JALAN MAWAR 3','TAMAN MAJU','','86400','BATU PAHAT','JOHOR','','+60100000135','aw240004@example.com',NULL),
('AW230002','030727-00-0136','NO 96, JALAN SERI GADING 7','TAMAN MELEWAR','','75450','MELAKA TENGAH','MELAKA','','+60100000136','aw230002@example.com',NULL),
('AW250004','051102-00-0137','NO 128, JALAN SERI GADING 10','TAMAN UNIVERSITI','','75450','MELAKA TENGAH','MELAKA','','+60100000137','aw250004@example.com',NULL),
('AW240005','040607-00-0138','NO 6, JALAN KENANGA 7','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000138','aw240005@example.com',NULL),
('AW250005','051112-00-0139','NO 168, JALAN CEMPAKA 6','TAMAN MELEWAR','','86400','BATU PAHAT','JOHOR','','+60100000139','aw250005@example.com',NULL),
('AW240006','041021-00-0140','NO 12, JALAN KENANGA 5','PARIT JELUTONG','','75450','MELAKA TENGAH','MELAKA','','+60100000140','aw240006@example.com',NULL),
('AW250006','050614-00-0141','NO 4, JALAN MELATI 4','TAMAN UNIVERSITI','','86400','BATU PAHAT','JOHOR','','+60100000141','aw250006@example.com',NULL);

INSERT INTO account (username, password_hash, role, matric_no, display_name) VALUES
('AI240101','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240101',NULL),
('AE250101','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250101',NULL),
('AN250101','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250101',NULL),
('AI250001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250001',NULL),
('AI230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230001',NULL),
('AI260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260001',NULL),
('AI240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240002',NULL),
('AI260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260002',NULL),
('AI240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240003',NULL),
('AI240004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240004',NULL),
('AI260003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260003',NULL),
('AI240005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240005',NULL),
('AI260004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260004',NULL),
('AI250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250002',NULL),
('AI250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250003',NULL),
('AI240006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240006',NULL),
('AI240007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240007',NULL),
('AI240008','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240008',NULL),
('AI240009','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240009',NULL),
('AI240010','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240010',NULL),
('AI230002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230002',NULL),
('AI250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250004',NULL),
('AI240011','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240011',NULL),
('AI260005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260005',NULL),
('AI250005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250005',NULL),
('AI240012','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240012',NULL),
('AI260006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260006',NULL),
('AI240013','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240013',NULL),
('AI240014','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240014',NULL),
('AI240015','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240015',NULL),
('AI250006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250006',NULL),
('AI260007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260007',NULL),
('AI230003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230003',NULL),
('AI260008','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260008',NULL),
('AI250007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250007',NULL),
('AI230004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230004',NULL),
('AI240016','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240016',NULL),
('AI260009','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260009',NULL),
('AI230005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230005',NULL),
('AI240017','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240017',NULL),
('AI240018','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240018',NULL),
('AI240019','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240019',NULL),
('AI240020','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240020',NULL),
('AI240021','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240021',NULL),
('AI250008','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250008',NULL),
('AI260010','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260010',NULL),
('AI240022','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240022',NULL),
('AI230006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI230006',NULL),
('AI240023','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240023',NULL),
('AI260011','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI260011',NULL),
('AI240024','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240024',NULL),
('AI240025','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI240025',NULL),
('AI250009','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AI250009',NULL),
('AP250001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250001',NULL),
('AP250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250002',NULL),
('AP250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250003',NULL),
('AP250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250004',NULL),
('AP230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP230001',NULL),
('AP250005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250005',NULL),
('AP250006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250006',NULL);
INSERT INTO account (username, password_hash, role, matric_no, display_name) VALUES
('AP250007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250007',NULL),
('AP260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP260001',NULL),
('AP240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP240001',NULL),
('AP250008','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250008',NULL),
('AP260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP260002',NULL),
('AP250009','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP250009',NULL),
('AP240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AP240002',NULL),
('AF230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF230001',NULL),
('AF250001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF250001',NULL),
('AF230002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF230002',NULL),
('AF230003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF230003',NULL),
('AF260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF260001',NULL),
('AF250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF250002',NULL),
('AF230004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF230004',NULL),
('AF260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF260002',NULL),
('AF240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF240001',NULL),
('AF260003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF260003',NULL),
('AF260004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF260004',NULL),
('AF230005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF230005',NULL),
('AF240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF240002',NULL),
('AF240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AF240003',NULL),
('AE250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250002',NULL),
('AE260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE260001',NULL),
('AE240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240001',NULL),
('AE260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE260002',NULL),
('AE250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250003',NULL),
('AE230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE230001',NULL),
('AE250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250004',NULL),
('AE240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240002',NULL),
('AE250005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250005',NULL),
('AE250006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250006',NULL),
('AE260003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE260003',NULL),
('AE240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240003',NULL),
('AE240004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240004',NULL),
('AE240005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240005',NULL),
('AE250007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE250007',NULL),
('AE230002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE230002',NULL),
('AE240006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240006',NULL),
('AE240007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AE240007',NULL),
('AD250001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD250001',NULL),
('AD250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD250002',NULL),
('AD250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD250003',NULL),
('AD240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240001',NULL),
('AD260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD260001',NULL),
('AD260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD260002',NULL),
('AD240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240002',NULL),
('AD230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD230001',NULL),
('AD240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240003',NULL),
('AD240004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240004',NULL),
('AD240005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240005',NULL),
('AD240006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240006',NULL),
('AD240007','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD240007',NULL),
('AD250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AD250004',NULL),
('AN230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN230001',NULL),
('AN230002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN230002',NULL),
('AN250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250002',NULL),
('AN250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250003',NULL),
('AN240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN240001',NULL),
('AN260001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN260001',NULL),
('AN260002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN260002',NULL);
INSERT INTO account (username, password_hash, role, matric_no, display_name) VALUES
('AN250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250004',NULL),
('AN250005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250005',NULL),
('AN250006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN250006',NULL),
('AN240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN240002',NULL),
('AN230003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN230003',NULL),
('AN240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN240003',NULL),
('AN240004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AN240004',NULL),
('AW250001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250001',NULL),
('AW250002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250002',NULL),
('AW240001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240001',NULL),
('AW230001','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW230001',NULL),
('AW250003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250003',NULL),
('AW240002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240002',NULL),
('AW240003','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240003',NULL),
('AW240004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240004',NULL),
('AW230002','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW230002',NULL),
('AW250004','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250004',NULL),
('AW240005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240005',NULL),
('AW250005','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250005',NULL),
('AW240006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW240006',NULL),
('AW250006','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STUDENT','AW250006',NULL),
('staff01','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','STAFF',NULL,'ACADEMIC OFFICE STAFF'),
('admin','$2y$10$Liq79pGlYaQrW5oHAhC86OAtN7sJfx23AOfCirG68uAxvPXTko9Pa','ADMIN',NULL,'DATABASE ADMINISTRATOR');


-- =====================================================================
-- 6. GLOBAL SCHEMA : smap_global  (the transparency layer)
--    The website only talks to this schema. It never needs to know
--    where a row is stored (location + fragmentation + replication
--    transparency).
-- =====================================================================
USE smap_global;

CREATE VIEW v_student AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.student s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.student s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.student s;
CREATE VIEW v_lecturer AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.lecturer s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.lecturer s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.lecturer s;
CREATE VIEW v_section AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.section s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.section s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.section s;
CREATE VIEW v_class_slot AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.class_slot s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.class_slot s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.class_slot s;
CREATE VIEW v_registration AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.registration s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.registration s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.registration s;
CREATE VIEW v_completed_course AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.completed_course s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.completed_course s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.completed_course s;
CREATE VIEW v_recommendation AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.recommendation s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.recommendation s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.recommendation s;
CREATE VIEW v_reg_audit AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.reg_audit s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.reg_audit s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.reg_audit s;
CREATE VIEW v_prepared_op AS
  SELECT 'A' COLLATE utf8mb4_unicode_ci AS site_code, s.* FROM smap_site_a.prepared_op s UNION ALL
  SELECT 'B' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_b.prepared_op s UNION ALL
  SELECT 'C' COLLATE utf8mb4_unicode_ci, s.* FROM smap_site_c.prepared_op s;

-- Replicated tables: any copy gives the same answer, so read one copy
CREATE VIEW v_faculty      AS SELECT * FROM smap_site_a.faculty;
CREATE VIEW v_programme    AS SELECT * FROM smap_site_a.programme;
CREATE VIEW v_course       AS SELECT * FROM smap_site_a.course;
CREATE VIEW v_prerequisite AS SELECT * FROM smap_site_a.prerequisite;
CREATE VIEW v_term         AS SELECT * FROM smap_site_a.academic_term;

-- Full student record: horizontal UNION + vertical JOIN
CREATE VIEW v_student_full AS
  SELECT s.*, p.prog_name, f.faculty_code, f.faculty_name, k.ic_no, k.address1, k.address2, k.address3,
         k.postcode, k.district, k.state, k.phone_house, k.phone_mobile, k.alt_email, k.address_updated_at,
         CONCAT(LOWER(s.matric_no), '@student.uthm.edu.my') AS uthm_email
    FROM v_student s
    JOIN smap_site_a.programme p ON p.prog_code = s.prog_code
    JOIN smap_site_a.faculty   f ON f.faculty_code = p.faculty_code
    LEFT JOIN smap_site_a.student_contact k ON k.matric_no = s.matric_no;

-- Courses offered, as listed on the registration page
CREATE VIEW v_offered AS
  SELECT s.site_code, s.section_id, s.term_id, s.course_code, c.course_name, c.credit_hour, s.section_no,
         c.faculty_code, f.faculty_name, s.staff_no, l.lecturer_name, s.seat_limit, s.seat_taken,
         (SELECT GROUP_CONCAT(q.prereq_code ORDER BY q.prereq_code SEPARATOR ', ')
            FROM smap_site_a.prerequisite q WHERE q.course_code = s.course_code) AS prereq
    FROM v_section s
    JOIN smap_site_a.course  c ON c.course_code = s.course_code
    JOIN smap_site_a.faculty f ON f.faculty_code = c.faculty_code
    JOIN v_lecturer l ON l.staff_no = s.staff_no;

-- Registered courses with their names and credits
CREATE VIEW v_reg_detail AS
  SELECT r.site_code AS student_site, s.site_code AS section_site, r.matric_no, r.term_id, r.course_code,
         c.course_name, c.credit_hour, r.section_id, s.section_no, s.staff_no, r.course_status, r.reg_status, r.registered_at
    FROM v_registration r
    JOIN v_section s ON s.section_id = r.section_id
    JOIN smap_site_a.course c ON c.course_code = r.course_code;

DELIMITER $$
-- FUNCTIONS ---------------------------------------------------------------
CREATE FUNCTION fn_section_site(p_section INT) RETURNS CHAR(1) DETERMINISTIC
BEGIN
  RETURN CASE FLOOR(p_section / 100000) WHEN 1 THEN 'A' WHEN 2 THEN 'B' WHEN 3 THEN 'C' END;
END$$
CREATE FUNCTION fn_student_site(p_matric VARCHAR(10)) RETURNS CHAR(1) READS SQL DATA
BEGIN
  DECLARE v CHAR(1) DEFAULT NULL;
  SELECT site_code INTO v FROM v_student WHERE matric_no = p_matric;
  RETURN v;
END$$
CREATE FUNCTION fn_credits(p_matric VARCHAR(10), p_term INT) RETURNS INT READS SQL DATA
BEGIN
  DECLARE v INT DEFAULT 0;
  SELECT COALESCE(SUM(c.credit_hour),0) INTO v
    FROM v_registration r JOIN smap_site_a.course c ON c.course_code = r.course_code
   WHERE r.matric_no = p_matric AND r.term_id = p_term;
  RETURN v;
END$$
CREATE FUNCTION fn_day_name(p_day INT) RETURNS CHAR(3) DETERMINISTIC
BEGIN
  RETURN ELT(p_day, 'MON','TUE','WED','THU','FRI','SAT','SUN');
END$$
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
CREATE FUNCTION fn_slots(p_section INT) RETURNS VARCHAR(255) READS SQL DATA
BEGIN
  DECLARE v VARCHAR(255);
  SELECT GROUP_CONCAT(CONCAT(fn_day_name(day_no),' ',TIME_FORMAT(start_time,'%H:%i'),'-',TIME_FORMAT(end_time,'%H:%i'))
                      ORDER BY day_no, start_time SEPARATOR ', ') INTO v
    FROM v_class_slot WHERE section_id = p_section;
  RETURN COALESCE(v,'-');
END$$

-- =====================================================================
-- 7. TWO-PHASE COMMIT  (coordinator = smap_global, participants = sites)
-- =====================================================================
CREATE PROCEDURE sp_tpc_log(IN p_gtid VARCHAR(50), IN p_node VARCHAR(20), IN p_phase VARCHAR(12), IN p_text VARCHAR(255))
BEGIN
  INSERT INTO tpc_log (gtid, node, phase, message) VALUES (p_gtid, p_node, p_phase, p_text);
END$$

CREATE PROCEDURE sp_tpc_finish_site(IN p_gtid VARCHAR(50), IN p_site CHAR(1), IN p_commit TINYINT)
BEGIN
  IF p_commit = 1 THEN
    CASE p_site WHEN 'A' THEN CALL smap_site_a.sp_commit_local(p_gtid);
                WHEN 'B' THEN CALL smap_site_b.sp_commit_local(p_gtid);
                WHEN 'C' THEN CALL smap_site_c.sp_commit_local(p_gtid); END CASE;
    UPDATE tpc_participant SET state = 'COMMITTED' WHERE gtid = p_gtid AND site_code = p_site;
    CALL sp_tpc_log(p_gtid, CONCAT('SITE ',p_site), 'COMMIT', 'Local commit done, ACK sent');
  ELSE
    CASE p_site WHEN 'A' THEN CALL smap_site_a.sp_abort_local(p_gtid);
                WHEN 'B' THEN CALL smap_site_b.sp_abort_local(p_gtid);
                WHEN 'C' THEN CALL smap_site_c.sp_abort_local(p_gtid); END CASE;
    UPDATE tpc_participant SET state = 'ABORTED' WHERE gtid = p_gtid AND site_code = p_site;
    CALL sp_tpc_log(p_gtid, CONCAT('SITE ',p_site), 'ABORT', 'Promised work discarded, ACK sent');
  END IF;
END$$

-- p_fail : NONE | VOTE_NO | CRASH_BEFORE_DECISION | CRASH_AFTER_DECISION | PARTICIPANT_CRASH
CREATE PROCEDURE sp_2pc_execute(IN p_kind VARCHAR(10), IN p_matric VARCHAR(10), IN p_term INT, IN p_course VARCHAR(8),
                                IN p_take INT, IN p_free INT, IN p_fail VARCHAR(30),
                                OUT p_gtid VARCHAR(50), OUT p_decision VARCHAR(10), OUT p_reason VARCHAR(255))
main: BEGIN
  DECLARE v_seat_site, v_reg_site CHAR(1);
  DECLARE v_vote1, v_vote2 VARCHAR(3) DEFAULT 'NO';
  DECLARE v_why1, v_why2, v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN   -- a site failed unexpectedly: keep the log, recovery will finish the job
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'FAILURE', v_err);
    DO RELEASE_LOCK(CONCAT('smap_tpc_', p_gtid));
    SET p_decision = 'IN_DOUBT', p_reason = v_err;
  END;

  SET p_gtid = CONCAT('G', DATE_FORMAT(NOW(6), '%y%m%d%H%i%s%f'), '-', CONNECTION_ID());
  SET v_seat_site = fn_section_site(COALESCE(p_take, p_free)), v_reg_site = fn_student_site(p_matric);
  -- held while the coordinator is alive; a crash releases it, which is how recovery detects the crash
  DO GET_LOCK(CONCAT('smap_tpc_', p_gtid), 0);

  INSERT INTO tpc_transaction (gtid, kind, matric_no, term_id, course_code, section_new, section_old)
  VALUES (p_gtid, p_kind, p_matric, p_term, p_course, p_take, p_free);
  INSERT INTO tpc_participant (gtid, site_code) VALUES (p_gtid, v_seat_site);
  IF v_reg_site <> v_seat_site THEN
    INSERT INTO tpc_participant (gtid, site_code) VALUES (p_gtid, v_reg_site);
  END IF;
  CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'BEGIN', CONCAT(p_kind,' ',p_matric,' ',p_course,
       ' | seat at Site ',v_seat_site,', registration at Site ',v_reg_site));

  -- PHASE 1 : voting -----------------------------------------------------
  CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'PREPARE', CONCAT('PREPARE sent to Site ',v_seat_site,' (seat)'));
  CASE v_seat_site
    WHEN 'A' THEN CALL smap_site_a.sp_prepare_seat(p_gtid, p_take, p_free, v_vote1, v_why1);
    WHEN 'B' THEN CALL smap_site_b.sp_prepare_seat(p_gtid, p_take, p_free, v_vote1, v_why1);
    WHEN 'C' THEN CALL smap_site_c.sp_prepare_seat(p_gtid, p_take, p_free, v_vote1, v_why1);
  END CASE;
  CALL sp_tpc_log(p_gtid, CONCAT('SITE ',v_seat_site), 'VOTE', CONCAT('VOTE ',v_vote1,' (',v_why1,')'));

  IF v_vote1 = 'YES' THEN
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'PREPARE', CONCAT('PREPARE sent to Site ',v_reg_site,' (registration)'));
    IF p_fail = 'VOTE_NO' THEN
      SET v_vote2 = 'NO', v_why2 = 'Simulated: site cannot write to its log';
    ELSE
      CASE v_reg_site
        WHEN 'A' THEN CALL smap_site_a.sp_prepare_reg(p_gtid, CONCAT('REG_',p_kind), p_matric, p_term, p_course, COALESCE(p_take,p_free), v_vote2, v_why2);
        WHEN 'B' THEN CALL smap_site_b.sp_prepare_reg(p_gtid, CONCAT('REG_',p_kind), p_matric, p_term, p_course, COALESCE(p_take,p_free), v_vote2, v_why2);
        WHEN 'C' THEN CALL smap_site_c.sp_prepare_reg(p_gtid, CONCAT('REG_',p_kind), p_matric, p_term, p_course, COALESCE(p_take,p_free), v_vote2, v_why2);
      END CASE;
    END IF;
    CALL sp_tpc_log(p_gtid, CONCAT('SITE ',v_reg_site), 'VOTE', CONCAT('VOTE ',v_vote2,' (',v_why2,')'));
  END IF;
  UPDATE tpc_participant SET vote = IF(v_vote1 = 'YES' AND (site_code <> v_reg_site OR v_vote2 = 'YES'), 'YES', 'NO'),
         state = IF(v_vote1 = 'YES' AND (site_code <> v_reg_site OR v_vote2 = 'YES'), 'PREPARED', 'WORKING')
   WHERE gtid = p_gtid;

  IF p_fail = 'CRASH_BEFORE_DECISION' THEN
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'CRASH', 'Coordinator crashed BEFORE writing a decision');
    DO RELEASE_LOCK(CONCAT('smap_tpc_', p_gtid));
    SET p_decision = 'IN_DOUBT', p_reason = 'Coordinator crashed before the decision';
    LEAVE main;
  END IF;

  -- PHASE 2 : decision ---------------------------------------------------
  IF v_vote1 = 'YES' AND v_vote2 = 'YES' THEN
    UPDATE tpc_transaction SET state = 'COMMITTING' WHERE gtid = p_gtid;      -- point of no return
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'DECISION', 'GLOBAL COMMIT written to log');
    IF p_fail = 'CRASH_AFTER_DECISION' THEN
      CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'CRASH', 'Coordinator crashed AFTER the decision, sites not informed');
      DO RELEASE_LOCK(CONCAT('smap_tpc_', p_gtid));
      SET p_decision = 'IN_DOUBT', p_reason = 'Coordinator crashed after the decision';
      LEAVE main;
    END IF;
    CALL sp_tpc_finish_site(p_gtid, v_seat_site, 1);
    IF v_reg_site <> v_seat_site THEN
      IF p_fail = 'PARTICIPANT_CRASH' THEN
        CALL sp_tpc_log(p_gtid, CONCAT('SITE ',v_reg_site), 'CRASH', 'Site went down before it received GLOBAL COMMIT');
        DO RELEASE_LOCK(CONCAT('smap_tpc_', p_gtid));
        SET p_decision = 'IN_DOUBT', p_reason = CONCAT('Site ',v_reg_site,' is down');
        LEAVE main;
      END IF;
      CALL sp_tpc_finish_site(p_gtid, v_reg_site, 1);
    END IF;
    UPDATE tpc_transaction SET state = 'COMMITTED', ended_at = NOW() WHERE gtid = p_gtid;
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'END', 'Transaction COMMITTED');
    SET p_decision = 'COMMITTED', p_reason = 'OK';
  ELSE
    SET p_reason = IF(v_vote1 = 'YES', v_why2, v_why1);
    UPDATE tpc_transaction SET state = 'ABORTING', reason = p_reason WHERE gtid = p_gtid;
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'DECISION', CONCAT('GLOBAL ABORT: ', p_reason));
    CALL sp_tpc_finish_site(p_gtid, v_seat_site, 0);
    IF v_reg_site <> v_seat_site THEN CALL sp_tpc_finish_site(p_gtid, v_reg_site, 0); END IF;
    UPDATE tpc_transaction SET state = 'ABORTED', ended_at = NOW() WHERE gtid = p_gtid;
    CALL sp_tpc_log(p_gtid, 'COORDINATOR', 'END', 'Transaction ABORTED');
    SET p_decision = 'ABORTED';
  END IF;
  DO RELEASE_LOCK(CONCAT('smap_tpc_', p_gtid));
END$$

-- Recovery: no decision in the log -> abort (presumed abort); decision found -> redo it
CREATE PROCEDURE sp_2pc_recover(OUT p_fixed INT)
BEGIN
  DECLARE v_gtid VARCHAR(50);
  DECLARE v_state VARCHAR(12);
  DECLARE v_commit TINYINT;
  DECLARE v_done INT DEFAULT 0;
  DECLARE c CURSOR FOR SELECT gtid FROM tpc_transaction WHERE state IN ('PREPARING','COMMITTING','ABORTING') ORDER BY started_at;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  SET p_fixed = 0;
  OPEN c;
  scan: LOOP
    FETCH c INTO v_gtid;
    IF v_done THEN LEAVE scan; END IF;
    one: BEGIN
    DECLARE v_err VARCHAR(255);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION      -- log it and continue with the next transaction
    BEGIN
      GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
      CALL sp_tpc_log(v_gtid, 'RECOVERY', 'FAILURE', v_err);
      DO RELEASE_LOCK(CONCAT('smap_tpc_', v_gtid));
    END;
    IF GET_LOCK(CONCAT('smap_tpc_', v_gtid), 0) = 1 THEN     -- coordinator really is dead
      SELECT state INTO v_state FROM tpc_transaction WHERE gtid = v_gtid;
      IF v_state IN ('PREPARING','COMMITTING','ABORTING') THEN
        SET v_commit = (v_state = 'COMMITTING');
        CALL sp_tpc_log(v_gtid, 'RECOVERY', 'RECOVER', IF(v_commit, 'GLOBAL COMMIT found in log: redo commit',
                        'No commit decision in log: presumed abort'));
        IF EXISTS (SELECT 1 FROM tpc_participant WHERE gtid = v_gtid AND site_code = 'A' AND state NOT IN ('COMMITTED','ABORTED')) THEN CALL sp_tpc_finish_site(v_gtid, 'A', v_commit); END IF;
        IF EXISTS (SELECT 1 FROM tpc_participant WHERE gtid = v_gtid AND site_code = 'B' AND state NOT IN ('COMMITTED','ABORTED')) THEN CALL sp_tpc_finish_site(v_gtid, 'B', v_commit); END IF;
        IF EXISTS (SELECT 1 FROM tpc_participant WHERE gtid = v_gtid AND site_code = 'C' AND state NOT IN ('COMMITTED','ABORTED')) THEN CALL sp_tpc_finish_site(v_gtid, 'C', v_commit); END IF;
        UPDATE tpc_transaction SET state = IF(v_commit,'COMMITTED','ABORTED'), ended_at = NOW(),
               reason = IF(v_commit, reason, COALESCE(reason,'Presumed abort by recovery')) WHERE gtid = v_gtid;
        CALL sp_tpc_log(v_gtid, 'RECOVERY', 'END', IF(v_commit,'Transaction COMMITTED','Transaction ABORTED'));
        SET p_fixed = p_fixed + 1;
      END IF;
      DO RELEASE_LOCK(CONCAT('smap_tpc_', v_gtid));
    END IF;
    END one;
    SET v_done = 0;
  END LOOP;
  CLOSE c;
END$$

-- =====================================================================
-- 8. STORED PROCEDURES (two per member, parameters + validation +
--    error handling). p_ok = 1 success, 0 failure; p_msg = message.
-- =====================================================================
-- custom exception: stops the caller when the chosen window is closed
CREATE PROCEDURE sp_assert_window(IN p_term INT, IN p_kind VARCHAR(10))
BEGIN
  DECLARE v_open INT DEFAULT 0;
  SELECT CASE WHEN p_kind = 'CHANGE' THEN NOW() BETWEEN change_start AND change_end
              ELSE NOW() BETWEEN reg_start AND reg_end OR NOW() BETWEEN adddrop_start AND adddrop_end END
    INTO v_open FROM v_term WHERE term_id = p_term;
  IF v_open = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course registration period is not active';
  END IF;
END$$

CREATE PROCEDURE sp_assert_no_clash(IN p_matric VARCHAR(10), IN p_term INT, IN p_course VARCHAR(8), IN p_section INT)
BEGIN
  DECLARE v_other VARCHAR(8) DEFAULT NULL;
  DECLARE v_text VARCHAR(120);
  SELECT r.course_code INTO v_other
    FROM v_registration r
    JOIN v_class_slot o ON o.section_id = r.section_id
    JOIN v_class_slot n ON n.section_id = p_section AND n.day_no = o.day_no
                       AND n.start_time < o.end_time AND o.start_time < n.end_time
   WHERE r.matric_no = p_matric AND r.term_id = p_term AND r.course_code <> p_course LIMIT 1;
  IF v_other IS NOT NULL THEN
    SET v_text = CONCAT('Timetable clash with ', v_other);
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_text;
  END IF;
END$$

-- [MEMBER 1 - PROCEDURE 1] register a course section
CREATE PROCEDURE sp_register_course(IN p_matric VARCHAR(10), IN p_section INT, OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_term INT DEFAULT NULL;
  DECLARE v_course, v_missing VARCHAR(8) DEFAULT NULL;
  DECLARE v_status, v_decision VARCHAR(10) DEFAULT NULL;
  DECLARE v_gtid VARCHAR(50);
  DECLARE v_err, v_reason VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
    SET p_ok = 0, p_msg = v_err;
  END;
  IF COALESCE(GET_LOCK(CONCAT('smap_stu_', p_matric), 10), 0) = 0 THEN   -- one request per student at a time
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Your previous request is still being processed';
  END IF;
  SELECT student_status INTO v_status FROM v_student WHERE matric_no = p_matric;
  IF v_status IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Student not found'; END IF;
  IF v_status <> 'ACTIVE' THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Student is not active'; END IF;
  SELECT term_id, course_code INTO v_term, v_course FROM v_section WHERE section_id = p_section;
  IF v_course IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found'; END IF;
  CALL sp_assert_window(v_term, 'ADD');
  IF EXISTS (SELECT 1 FROM v_registration WHERE matric_no = p_matric AND term_id = v_term AND course_code = v_course) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is already registered';
  END IF;
  IF EXISTS (SELECT 1 FROM v_completed_course WHERE matric_no = p_matric AND course_code = v_course
              AND grade IN ('A+','A','A-','B+','B','B-','C+','C')) THEN      -- C- and below may be repeated
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You have already passed this course';
  END IF;
  SELECT q.prereq_code INTO v_missing FROM v_prerequisite q
   WHERE q.course_code = v_course
     AND NOT EXISTS (SELECT 1 FROM v_completed_course k WHERE k.matric_no = p_matric AND k.course_code = q.prereq_code AND k.grade <> 'E')
   LIMIT 1;
  IF v_missing IS NOT NULL THEN
    SET v_err = CONCAT('Pre-requisite not fulfilled: ', v_missing);
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err;
  END IF;
  CALL sp_assert_no_clash(p_matric, v_term, v_course, p_section);
  CALL sp_2pc_execute('ADD', p_matric, v_term, v_course, p_section, NULL, 'NONE', v_gtid, v_decision, v_reason);
  SET p_ok = (v_decision = 'COMMITTED'),
      p_msg = IF(v_decision = 'COMMITTED', CONCAT(v_course, ' registered successfully'), v_reason);
  DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
END$$

-- [MEMBER 1 - PROCEDURE 2] cancel a registered course
CREATE PROCEDURE sp_drop_course(IN p_matric VARCHAR(10), IN p_term INT, IN p_course VARCHAR(8), OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_old INT DEFAULT NULL;
  DECLARE v_gtid VARCHAR(50);
  DECLARE v_decision VARCHAR(10);
  DECLARE v_err, v_reason VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
    SET p_ok = 0, p_msg = v_err;
  END;
  IF COALESCE(GET_LOCK(CONCAT('smap_stu_', p_matric), 10), 0) = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Your previous request is still being processed';
  END IF;
  CALL sp_assert_window(p_term, 'DROP');
  SELECT section_id INTO v_old FROM v_registration WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF v_old IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is not registered'; END IF;
  CALL sp_2pc_execute('DROP', p_matric, p_term, p_course, NULL, v_old, 'NONE', v_gtid, v_decision, v_reason);
  SET p_ok = (v_decision = 'COMMITTED'),
      p_msg = IF(v_decision = 'COMMITTED', CONCAT(p_course, ' has been deleted'), v_reason);
  DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
END$$

-- [MEMBER 2 - PROCEDURE 1] move to another section of the same course
CREATE PROCEDURE sp_change_section(IN p_matric VARCHAR(10), IN p_new INT, OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_old, v_term INT DEFAULT NULL;
  DECLARE v_course VARCHAR(8) DEFAULT NULL;
  DECLARE v_gtid VARCHAR(50);
  DECLARE v_decision VARCHAR(10);
  DECLARE v_err, v_reason VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
    SET p_ok = 0, p_msg = v_err;
  END;
  IF COALESCE(GET_LOCK(CONCAT('smap_stu_', p_matric), 10), 0) = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Your previous request is still being processed';
  END IF;
  SELECT term_id, course_code INTO v_term, v_course FROM v_section WHERE section_id = p_new;
  IF v_course IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found'; END IF;
  CALL sp_assert_window(v_term, 'CHANGE');
  SELECT section_id INTO v_old FROM v_registration WHERE matric_no = p_matric AND term_id = v_term AND course_code = v_course;
  IF v_old IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is not registered'; END IF;
  IF v_old = p_new THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are already in this section'; END IF;
  CALL sp_assert_no_clash(p_matric, v_term, v_course, p_new);
  CALL sp_2pc_execute('MOVE', p_matric, v_term, v_course, p_new, v_old, 'NONE', v_gtid, v_decision, v_reason);
  SET p_ok = (v_decision = 'COMMITTED'),
      p_msg = IF(v_decision = 'COMMITTED', CONCAT(v_course, ' section changed successfully'), v_reason);
  DO RELEASE_LOCK(CONCAT('smap_stu_', p_matric));
END$$

-- [MEMBER 2 - PROCEDURE 2] update the address kept in the vertical fragment at Site A
CREATE PROCEDURE sp_update_address(IN p_matric VARCHAR(10), IN p_a1 VARCHAR(100), IN p_a2 VARCHAR(100), IN p_a3 VARCHAR(100),
                                   IN p_post VARCHAR(10), IN p_district VARCHAR(50), IN p_state VARCHAR(30),
                                   IN p_house VARCHAR(20), IN p_mobile VARCHAR(20), IN p_email VARCHAR(50),
                                   OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    SET p_ok = 0, p_msg = v_err;
  END;
  IF TRIM(p_a1) = '' OR TRIM(p_district) = '' OR TRIM(p_state) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Address, district and state are required';
  ELSEIF p_post NOT REGEXP '^[0-9]{5}$' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Postcode must be 5 digits';
  ELSEIF p_mobile NOT REGEXP '^[+]?[0-9]{9,14}$' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Mobile phone must look like +60123456789';
  ELSEIF p_email <> '' AND p_email NOT REGEXP '^[^@ ]+@[^@ ]+[.][a-zA-Z]{2,}$' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Alternate email is not valid';
  ELSEIF NOT EXISTS (SELECT 1 FROM smap_site_a.student_contact WHERE matric_no = p_matric) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Student not found';
  END IF;
  UPDATE smap_site_a.student_contact
     SET address1 = p_a1, address2 = p_a2, address3 = p_a3, postcode = p_post, district = p_district, state = p_state,
         phone_house = p_house, phone_mobile = p_mobile, alt_email = p_email, address_updated_at = NOW()
   WHERE matric_no = p_matric;
  SET p_ok = 1, p_msg = 'Current address updated';
END$$

-- [MEMBER 3 - PROCEDURE 1] accept the ticked recommended courses, reject the others
CREATE PROCEDURE sp_respond_recommendation(IN p_matric VARCHAR(10), IN p_accept VARCHAR(500), OUT p_ok TINYINT, OUT p_msg VARCHAR(1000))
BEGIN
  DECLARE v_section, v_added INT DEFAULT 0;
  DECLARE v_done, v_one INT DEFAULT 0;
  DECLARE v_text VARCHAR(255);
  DECLARE v_decision VARCHAR(10);
  DECLARE c CURSOR FOR SELECT section_id FROM v_recommendation WHERE matric_no = p_matric AND decision = 'PENDING' ORDER BY section_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_text = MESSAGE_TEXT;
    SET p_ok = 0, p_msg = v_text;
  END;
  IF NOT EXISTS (SELECT 1 FROM v_recommendation WHERE matric_no = p_matric AND decision = 'PENDING') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'There is no pending course recommendation';
  END IF;
  SET p_ok = 1, p_msg = '';
  OPEN c;
  scan: LOOP
    SET v_done = 0;
    FETCH c INTO v_section;
    IF v_done THEN LEAVE scan; END IF;
    IF FIND_IN_SET(v_section, p_accept) > 0 THEN
      CALL sp_register_course(p_matric, v_section, v_one, v_text);
      SET v_decision = IF(v_one = 1, 'ACCEPTED', 'FAILED');
      IF v_one = 1 THEN SET v_added = v_added + 1;
      ELSE SET p_ok = 0, p_msg = LEFT(CONCAT(p_msg, ' | Section ', v_section, ': ', v_text), 1000); END IF;
    ELSE
      SET v_decision = 'REJECTED';
    END IF;
    UPDATE smap_site_a.recommendation SET decision = v_decision WHERE matric_no = p_matric AND section_id = v_section;
    UPDATE smap_site_b.recommendation SET decision = v_decision WHERE matric_no = p_matric AND section_id = v_section;
    UPDATE smap_site_c.recommendation SET decision = v_decision WHERE matric_no = p_matric AND section_id = v_section;
  END LOOP;
  CLOSE c;
  SET p_msg = CONCAT(v_added, ' recommended course(s) registered', p_msg);
END$$

-- [MEMBER 3 - PROCEDURE 2] open a new section at the site that owns the course
CREATE PROCEDURE sp_open_section(IN p_term INT, IN p_course VARCHAR(8), IN p_staff VARCHAR(8), IN p_limit INT,
                                 IN p_day INT, IN p_start TIME, IN p_end TIME, IN p_room VARCHAR(20),
                                 OUT p_section INT, OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_site, v_staff_site CHAR(1) DEFAULT NULL;
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    SET p_ok = 0, p_msg = v_err, p_section = NULL;
  END;
  SELECT f.site_code INTO v_site FROM v_course c JOIN v_faculty f ON f.faculty_code = c.faculty_code WHERE c.course_code = p_course;
  SELECT site_code INTO v_staff_site FROM v_lecturer WHERE staff_no = p_staff;
  IF v_site IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course not found';
  ELSEIF v_staff_site IS NULL OR v_staff_site <> v_site THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lecturer must belong to the same site as the course';
  ELSEIF p_limit NOT BETWEEN 5 AND 300 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Seat limit must be between 5 and 300';
  ELSEIF p_start >= p_end THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'End time must be later than start time';
  ELSEIF TRIM(p_room) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Room is required';
  END IF;
  CASE v_site
    WHEN 'A' THEN CALL smap_site_a.sp_open_section_local(p_term, p_course, p_staff, p_limit, p_day, p_start, p_end, p_room, p_section);
    WHEN 'B' THEN CALL smap_site_b.sp_open_section_local(p_term, p_course, p_staff, p_limit, p_day, p_start, p_end, p_room, p_section);
    WHEN 'C' THEN CALL smap_site_c.sp_open_section_local(p_term, p_course, p_staff, p_limit, p_day, p_start, p_end, p_room, p_section);
  END CASE;
  SET p_ok = 1, p_msg = CONCAT(p_course, ' section opened at Site ', v_site, ' (id ', p_section, ')');
END$$

-- Supporting procedures -----------------------------------------------------
CREATE PROCEDURE sp_set_seat_limit(IN p_section INT, IN p_limit INT, OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    SET p_ok = 0, p_msg = v_err;
  END;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 300 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Seat limit must be between 1 and 300';
  ELSEIF NOT EXISTS (SELECT 1 FROM v_section WHERE section_id = p_section) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found';
  END IF;
  CASE fn_section_site(p_section)
    WHEN 'A' THEN UPDATE smap_site_a.section SET seat_limit = p_limit WHERE section_id = p_section;
    WHEN 'B' THEN UPDATE smap_site_b.section SET seat_limit = p_limit WHERE section_id = p_section;
    WHEN 'C' THEN UPDATE smap_site_c.section SET seat_limit = p_limit WHERE section_id = p_section;
    ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found';
  END CASE;
  SET p_ok = 1, p_msg = 'Seat limit updated';
END$$

CREATE PROCEDURE sp_set_period(IN p_term INT, IN p_rs DATETIME, IN p_re DATETIME, IN p_as DATETIME, IN p_ae DATETIME,
                               IN p_cs DATETIME, IN p_ce DATETIME, OUT p_ok TINYINT, OUT p_msg VARCHAR(255))
BEGIN
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    SET p_ok = 0, p_msg = v_err;
  END;
  IF NOT EXISTS (SELECT 1 FROM v_term WHERE term_id = p_term) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Semester not found';
  ELSEIF COALESCE(p_rs < p_re AND p_as < p_ae AND p_cs < p_ce, 0) = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Start date must be earlier than end date';
  END IF;
  UPDATE smap_site_a.academic_term                  -- master copy; triggers replicate to B and C
     SET reg_start = p_rs, reg_end = p_re, adddrop_start = p_as, adddrop_end = p_ae, change_start = p_cs, change_end = p_ce
   WHERE term_id = p_term;
  SET p_ok = 1, p_msg = 'Registration period updated and replicated to all sites';
END$$

CREATE PROCEDURE sp_login_lookup(IN p_user VARCHAR(20))
BEGIN
  SELECT a.username, a.password_hash, a.role, a.matric_no, COALESCE(a.display_name, s.full_name) AS display_name
    FROM smap_site_a.account a LEFT JOIN v_student s ON s.matric_no = a.matric_no WHERE a.username = p_user;
END$$
CREATE PROCEDURE sp_change_password(IN p_user VARCHAR(20), IN p_hash VARCHAR(255))
BEGIN
  UPDATE smap_site_a.account SET password_hash = p_hash WHERE username = p_user;
END$$

-- Replica check: row count + checksum of every replicated table at every site
CREATE PROCEDURE sp_check_replicas()
BEGIN
  SELECT t.tbl, t.a_rows, t.b_rows, t.c_rows, t.a_sum, t.b_sum, t.c_sum,
         (t.a_rows = t.b_rows AND t.b_rows = t.c_rows AND t.a_sum = t.b_sum AND t.b_sum = t.c_sum) AS in_sync
  FROM (
    SELECT 'faculty' AS tbl, (SELECT COUNT(*) FROM smap_site_a.faculty) AS a_rows, (SELECT COUNT(*) FROM smap_site_b.faculty) AS b_rows, (SELECT COUNT(*) FROM smap_site_c.faculty) AS c_rows,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', faculty_code, faculty_name, site_code))),0) FROM smap_site_a.faculty) AS a_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', faculty_code, faculty_name, site_code))),0) FROM smap_site_b.faculty) AS b_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', faculty_code, faculty_name, site_code))),0) FROM smap_site_c.faculty) AS c_sum
    UNION ALL
    SELECT 'programme' AS tbl, (SELECT COUNT(*) FROM smap_site_a.programme) AS a_rows, (SELECT COUNT(*) FROM smap_site_b.programme) AS b_rows, (SELECT COUNT(*) FROM smap_site_c.programme) AS c_rows,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', prog_code, prog_name, faculty_code))),0) FROM smap_site_a.programme) AS a_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', prog_code, prog_name, faculty_code))),0) FROM smap_site_b.programme) AS b_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', prog_code, prog_name, faculty_code))),0) FROM smap_site_c.programme) AS c_sum
    UNION ALL
    SELECT 'course' AS tbl, (SELECT COUNT(*) FROM smap_site_a.course) AS a_rows, (SELECT COUNT(*) FROM smap_site_b.course) AS b_rows, (SELECT COUNT(*) FROM smap_site_c.course) AS c_rows,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, course_name, credit_hour, faculty_code))),0) FROM smap_site_a.course) AS a_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, course_name, credit_hour, faculty_code))),0) FROM smap_site_b.course) AS b_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, course_name, credit_hour, faculty_code))),0) FROM smap_site_c.course) AS c_sum
    UNION ALL
    SELECT 'prerequisite' AS tbl, (SELECT COUNT(*) FROM smap_site_a.prerequisite) AS a_rows, (SELECT COUNT(*) FROM smap_site_b.prerequisite) AS b_rows, (SELECT COUNT(*) FROM smap_site_c.prerequisite) AS c_rows,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, prereq_code))),0) FROM smap_site_a.prerequisite) AS a_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, prereq_code))),0) FROM smap_site_b.prerequisite) AS b_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', course_code, prereq_code))),0) FROM smap_site_c.prerequisite) AS c_sum
    UNION ALL
    SELECT 'academic_term' AS tbl, (SELECT COUNT(*) FROM smap_site_a.academic_term) AS a_rows, (SELECT COUNT(*) FROM smap_site_b.academic_term) AS b_rows, (SELECT COUNT(*) FROM smap_site_c.academic_term) AS c_rows,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit))),0) FROM smap_site_a.academic_term) AS a_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit))),0) FROM smap_site_b.academic_term) AS b_sum,
           (SELECT COALESCE(SUM(CRC32(CONCAT_WS('|', term_id, session_code, semester, reg_start, reg_end, adddrop_start, adddrop_end, change_start, change_end, min_credit, max_credit))),0) FROM smap_site_c.academic_term) AS c_sum
  ) t;
END$$

-- =====================================================================
-- 9. SERIALIZABILITY TESTING
-- =====================================================================
-- conflict test = precedence graph has no cycle
-- view test     = some serial order has the same reads-from and final writes
CREATE PROCEDURE sp_test_serializability(IN p_id INT, OUT p_conflict TINYINT, OUT p_conflict_order VARCHAR(100),
                                         OUT p_view TINYINT, OUT p_view_order VARCHAR(100))
BEGIN
  DECLARE v_perm VARCHAR(50);
  DECLARE v_bad, v_cycle, v_done INT DEFAULT 0;
  DECLARE c CURSOR FOR
    WITH RECURSIVE t AS (SELECT DISTINCT txn FROM schedule_op WHERE schedule_id = p_id),
    perm AS (SELECT CAST(txn AS CHAR(50)) AS p, 1 AS n FROM t
             UNION ALL
             SELECT CONCAT(perm.p, ',', t.txn), perm.n + 1 FROM perm JOIN t ON FIND_IN_SET(t.txn, perm.p) = 0)
    SELECT p FROM perm WHERE n = (SELECT COUNT(*) FROM t) ORDER BY p;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  WITH RECURSIVE reach AS (
    SELECT from_txn, to_txn FROM v_conflict_edge WHERE schedule_id = p_id
    UNION
    SELECT r.from_txn, e.to_txn FROM reach r JOIN v_conflict_edge e ON e.schedule_id = p_id AND e.from_txn = r.to_txn)
  SELECT COUNT(*) INTO v_cycle FROM reach WHERE from_txn = to_txn;
  SET p_conflict = (v_cycle = 0), p_conflict_order = NULL, p_view = 0, p_view_order = NULL;

  IF p_conflict = 1 THEN      -- topological order = fewer ancestors first
    WITH RECURSIVE reach AS (
      SELECT from_txn, to_txn FROM v_conflict_edge WHERE schedule_id = p_id
      UNION
      SELECT r.from_txn, e.to_txn FROM reach r JOIN v_conflict_edge e ON e.schedule_id = p_id AND e.from_txn = r.to_txn)
    SELECT GROUP_CONCAT(CONCAT('T', x.txn) ORDER BY x.anc, x.txn SEPARATOR ' -> ') INTO p_conflict_order
      FROM (SELECT t.txn, COUNT(r.from_txn) AS anc
              FROM (SELECT DISTINCT txn FROM schedule_op WHERE schedule_id = p_id) t
              LEFT JOIN reach r ON r.to_txn = t.txn GROUP BY t.txn) x;
  END IF;

  SET v_done = 0;
  OPEN c;
  scan: LOOP
    FETCH c INTO v_perm;
    IF v_done THEN LEAVE scan; END IF;
    -- reads-from must match for every read
    SELECT COUNT(*) INTO v_bad FROM schedule_op r
     WHERE r.schedule_id = p_id AND r.action = 'R'
       AND NOT ((SELECT w.step FROM schedule_op w WHERE w.schedule_id = p_id AND w.action = 'W' AND w.item = r.item AND w.step < r.step
                  ORDER BY w.step DESC LIMIT 1)
            <=> (SELECT w.step FROM schedule_op w WHERE w.schedule_id = p_id AND w.action = 'W' AND w.item = r.item
                    AND FIND_IN_SET(w.txn, v_perm) * 1000 + w.step < FIND_IN_SET(r.txn, v_perm) * 1000 + r.step
                  ORDER BY FIND_IN_SET(w.txn, v_perm) * 1000 + w.step DESC LIMIT 1));
    -- the final write of every item must match
    SELECT v_bad + COUNT(*) INTO v_bad FROM (SELECT DISTINCT item FROM schedule_op WHERE schedule_id = p_id AND action = 'W') i
     WHERE (SELECT w.step FROM schedule_op w WHERE w.schedule_id = p_id AND w.action = 'W' AND w.item = i.item ORDER BY w.step DESC LIMIT 1)
        <> (SELECT w.step FROM schedule_op w WHERE w.schedule_id = p_id AND w.action = 'W' AND w.item = i.item
             ORDER BY FIND_IN_SET(w.txn, v_perm) * 1000 + w.step DESC LIMIT 1);
    IF v_bad = 0 THEN
      SET p_view = 1, p_view_order = CONCAT('T', REPLACE(v_perm, ',', ' -> T'));
      LEAVE scan;
    END IF;
  END LOOP;
  CLOSE c;
END$$

-- =====================================================================
-- 10. REPORTS (two per member; every report walks a CURSOR and builds
--     lines in a temporary table: TITLE / HEAD / ROW / SUB / TOTAL)
-- =====================================================================
CREATE PROCEDURE rpt_begin(IN p_title VARCHAR(150), IN p_info VARCHAR(200))
BEGIN
  DROP TEMPORARY TABLE IF EXISTS rpt_out;
  CREATE TEMPORARY TABLE rpt_out (
    line_no INT AUTO_INCREMENT PRIMARY KEY, kind VARCHAR(5) NOT NULL,
    c1 VARCHAR(200), c2 VARCHAR(200), c3 VARCHAR(200), c4 VARCHAR(200), c5 VARCHAR(200), c6 VARCHAR(200), c7 VARCHAR(200));
  INSERT INTO rpt_out (kind, c1, c2) VALUES ('TITLE', p_title, p_info);
END$$
CREATE PROCEDURE rpt_line(IN k VARCHAR(5), IN a VARCHAR(200), IN b VARCHAR(200), IN c VARCHAR(200), IN d VARCHAR(200),
                          IN e VARCHAR(200), IN f VARCHAR(200), IN g VARCHAR(200))
BEGIN
  INSERT INTO rpt_out (kind, c1, c2, c3, c4, c5, c6, c7) VALUES (k, a, b, c, d, e, f, g);
END$$

-- [MEMBER 1 - REPORT 1] SUMMARY : registration by site and faculty
CREATE PROCEDURE rpt_faculty_summary(IN p_term INT)
BEGIN
  DECLARE v_site, v_prev CHAR(1);
  DECLARE v_code VARCHAR(6);
  DECLARE v_name VARCHAR(100);
  DECLARE v_sec, v_seat, v_taken, s_sec, s_seat, s_taken, t_sec, t_seat, t_taken, v_done INT DEFAULT 0;
  DECLARE c CURSOR FOR SELECT site_code, faculty_code, faculty_name, COUNT(*), SUM(seat_limit), SUM(seat_taken)
    FROM v_offered WHERE term_id = p_term GROUP BY site_code, faculty_code, faculty_name ORDER BY site_code, faculty_code;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  CALL rpt_begin('FACULTY REGISTRATION SUMMARY', CONCAT('Term ', p_term));
  CALL rpt_line('HEAD','SITE','FACULTY','FACULTY NAME','SECTIONS','SEATS','REGISTERED','FILLED %');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_site, v_code, v_name, v_sec, v_seat, v_taken;
    IF v_prev IS NOT NULL AND (v_done OR v_site <> v_prev) THEN
      CALL rpt_line('SUB', v_prev, NULL, CONCAT('Subtotal Site ', v_prev), s_sec, s_seat, s_taken, ROUND(100*s_taken/s_seat,1));
      SET s_sec = 0, s_seat = 0, s_taken = 0;
    END IF;
    IF v_done THEN LEAVE scan; END IF;
    CALL rpt_line('ROW', v_site, v_code, v_name, v_sec, v_seat, v_taken, ROUND(100*v_taken/v_seat,1));
    SET s_sec = s_sec + v_sec, s_seat = s_seat + v_seat, s_taken = s_taken + v_taken,
        t_sec = t_sec + v_sec, t_seat = t_seat + v_seat, t_taken = t_taken + v_taken, v_prev = v_site;
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, NULL, 'GRAND TOTAL', t_sec, t_seat, t_taken, ROUND(100*t_taken/NULLIF(t_seat,0),1));
  SELECT * FROM rpt_out ORDER BY line_no;
END$$

-- [MEMBER 1 - REPORT 2] DETAIL : class list of one section, students may come from any site
CREATE PROCEDURE rpt_class_list(IN p_section INT)
BEGIN
  DECLARE v_matric VARCHAR(10);
  DECLARE v_name VARCHAR(100);
  DECLARE v_prog VARCHAR(5);
  DECLARE v_year, v_done, n INT DEFAULT 0;
  DECLARE v_site CHAR(1);
  DECLARE v_at DATETIME;
  DECLARE v_info VARCHAR(200);
  DECLARE c CURSOR FOR SELECT r.matric_no, s.full_name, s.prog_code, s.year_of_study, s.site_code, r.registered_at
    FROM v_registration r JOIN v_student s ON s.matric_no = r.matric_no WHERE r.section_id = p_section ORDER BY s.full_name;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  SELECT CONCAT(course_code,' ',course_name,' | Section ',section_no,' | ',lecturer_name,' | ',fn_slots(section_id)) INTO v_info
    FROM v_offered WHERE section_id = p_section;
  IF v_info IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found'; END IF;
  SET v_done = 0;
  CALL rpt_begin('CLASS LIST', v_info);
  CALL rpt_line('HEAD','NO.','MATRIC NO.','NAME','PROGRAMME','YEAR','HOME SITE','REGISTERED AT');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_matric, v_name, v_prog, v_year, v_site, v_at;
    IF v_done THEN LEAVE scan; END IF;
    SET n = n + 1;
    CALL rpt_line('ROW', n, v_matric, v_name, v_prog, v_year, v_site, DATE_FORMAT(v_at,'%d/%m/%Y %H:%i'));
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, NULL, CONCAT('TOTAL STUDENTS: ', n), NULL, NULL, NULL, NULL);
  SELECT * FROM rpt_out ORDER BY line_no;
END$$

-- [MEMBER 2 - REPORT 1] ON DEMAND : registration statement of one student
CREATE PROCEDURE rpt_student_statement(IN p_matric VARCHAR(10), IN p_term INT)
BEGIN
  DECLARE v_code VARCHAR(8);
  DECLARE v_name, v_lect VARCHAR(100);
  DECLARE v_sec, v_credit, v_total, v_done, n, v_min INT DEFAULT 0;
  DECLARE v_time VARCHAR(255);
  DECLARE v_info VARCHAR(200);
  DECLARE c CURSOR FOR SELECT d.course_code, d.course_name, d.section_no, l.lecturer_name, fn_slots(d.section_id), d.credit_hour
    FROM v_reg_detail d JOIN v_lecturer l ON l.staff_no = d.staff_no
   WHERE d.matric_no = p_matric AND d.term_id = p_term ORDER BY d.course_code;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  SELECT CONCAT(matric_no,' ',full_name,' | ',prog_code,' ',prog_name,' | Year ',year_of_study) INTO v_info
    FROM v_student_full WHERE matric_no = p_matric;
  IF v_info IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Student not found'; END IF;
  SELECT min_credit INTO v_min FROM v_term WHERE term_id = p_term;
  SET v_done = 0;
  CALL rpt_begin('STUDENT REGISTRATION STATEMENT', v_info);
  CALL rpt_line('HEAD','NO.','CODE','COURSE','SECTION','LECTURER','CLASS TIME','CREDIT');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_code, v_name, v_sec, v_lect, v_time, v_credit;
    IF v_done THEN LEAVE scan; END IF;
    SET n = n + 1, v_total = v_total + v_credit;
    CALL rpt_line('ROW', n, v_code, v_name, v_sec, v_lect, v_time, v_credit);
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, NULL, IF(v_total < v_min, CONCAT('BELOW MINIMUM OF ', v_min, ' CREDITS'), 'CREDIT REQUIREMENT FULFILLED'),
                NULL, NULL, 'TOTAL', v_total);
  SELECT * FROM rpt_out ORDER BY line_no;
END$$

-- [MEMBER 2 - REPORT 2] EXCEPTION : students below the minimum credits (site A, B, C or ALL)
CREATE PROCEDURE rpt_credit_exception(IN p_term INT, IN p_site VARCHAR(3))
BEGIN
  DECLARE v_site, v_prev CHAR(1);
  DECLARE v_matric VARCHAR(10);
  DECLARE v_name VARCHAR(100);
  DECLARE v_prog VARCHAR(5);
  DECLARE v_phone VARCHAR(20);
  DECLARE v_credit, v_min, v_done, n, v_all INT DEFAULT 0;
  DECLARE c CURSOR FOR SELECT site_code, matric_no, full_name, prog_code, phone_mobile, fn_credits(matric_no, p_term) AS cr
    FROM v_student_full WHERE student_status = 'ACTIVE' AND (p_site = 'ALL' OR site_code = p_site)
   ORDER BY site_code, cr, matric_no;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  SELECT min_credit INTO v_min FROM v_term WHERE term_id = p_term;
  CALL rpt_begin('STUDENTS BELOW MINIMUM CREDITS', CONCAT('Term ', p_term, ' | Site ', p_site, ' | Minimum ', v_min));
  CALL rpt_line('HEAD','SITE','MATRIC NO.','NAME','PROGRAMME','PHONE','CREDITS','SHORT BY');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_site, v_matric, v_name, v_prog, v_phone, v_credit;
    IF v_prev IS NOT NULL AND (v_done OR v_site <> v_prev) THEN
      CALL rpt_line('SUB', v_prev, NULL, CONCAT('Site ', v_prev, ': ', n, ' student(s)'), NULL, NULL, NULL, NULL);
      SET n = 0;
    END IF;
    IF v_done THEN LEAVE scan; END IF;
    SET v_prev = v_site;
    IF v_credit < v_min THEN
      SET n = n + 1, v_all = v_all + 1;
      CALL rpt_line('ROW', v_site, v_matric, v_name, v_prog, v_phone, v_credit, v_min - v_credit);
    END IF;
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, NULL, CONCAT('TOTAL: ', v_all, ' student(s)'), NULL, NULL, NULL, NULL);
  SELECT * FROM rpt_out ORDER BY line_no;
END$$

-- [MEMBER 3 - REPORT 1] SUMMARY : course demand with a suggested action
CREATE PROCEDURE rpt_course_demand(IN p_term INT, IN p_faculty VARCHAR(6))
BEGIN
  DECLARE v_code VARCHAR(8);
  DECLARE v_name VARCHAR(100);
  DECLARE v_sec, v_seat, v_taken, t_seat, t_taken, v_done INT DEFAULT 0;
  DECLARE v_fill DECIMAL(5,1);
  DECLARE c CURSOR FOR SELECT course_code, course_name, COUNT(*), SUM(seat_limit), SUM(seat_taken)
    FROM v_offered WHERE term_id = p_term AND (p_faculty = 'ALL' OR faculty_code = p_faculty)
   GROUP BY course_code, course_name ORDER BY SUM(seat_taken)/SUM(seat_limit) DESC, course_code;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  CALL rpt_begin('COURSE DEMAND REPORT', CONCAT('Term ', p_term, ' | Faculty ', p_faculty));
  CALL rpt_line('HEAD','CODE','COURSE','SECTIONS','SEATS','REGISTERED','FILLED %','SUGGESTED ACTION');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_code, v_name, v_sec, v_seat, v_taken;
    IF v_done THEN LEAVE scan; END IF;
    SET v_fill = 100 * v_taken / v_seat, t_seat = t_seat + v_seat, t_taken = t_taken + v_taken;
    CALL rpt_line('ROW', v_code, v_name, v_sec, v_seat, v_taken, v_fill,
      CASE WHEN v_fill >= 90 THEN 'OPEN NEW SECTION' WHEN v_fill < 30 AND v_sec > 1 THEN 'MERGE SECTIONS'
           WHEN v_fill < 30 THEN 'REVIEW OFFERING' ELSE 'MAINTAIN' END);
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, 'TOTAL', NULL, t_seat, t_taken, ROUND(100*t_taken/NULLIF(t_seat,0),1), NULL);
  SELECT * FROM rpt_out ORDER BY line_no;
END$$

-- [MEMBER 3 - REPORT 2] DETAIL : add / change / drop activity grouped by day
CREATE PROCEDURE rpt_audit_trail(IN p_from DATE, IN p_to DATE)
BEGIN
  DECLARE v_at DATETIME;
  DECLARE v_prev DATE;
  DECLARE v_site CHAR(1);
  DECLARE v_matric VARCHAR(10);
  DECLARE v_name VARCHAR(100);
  DECLARE v_course VARCHAR(8);
  DECLARE v_action VARCHAR(6);
  DECLARE v_section, v_done, n, v_all INT DEFAULT 0;
  DECLARE c CURSOR FOR SELECT a.changed_at, a.site_code, a.matric_no, s.full_name, a.course_code, a.section_id, a.action
    FROM v_reg_audit a JOIN v_student s ON s.matric_no = a.matric_no
   WHERE a.changed_at >= p_from AND a.changed_at < p_to + INTERVAL 1 DAY ORDER BY a.changed_at, a.site_code, a.audit_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
  IF p_from > p_to THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'From date must not be later than To date'; END IF;
  CALL rpt_begin('REGISTRATION AUDIT TRAIL', CONCAT(DATE_FORMAT(p_from,'%d/%m/%Y'),' to ',DATE_FORMAT(p_to,'%d/%m/%Y')));
  CALL rpt_line('HEAD','DATE / TIME','SITE','MATRIC NO.','NAME','COURSE','SECTION ID','ACTION');
  OPEN c;
  scan: LOOP
    FETCH c INTO v_at, v_site, v_matric, v_name, v_course, v_section, v_action;
    IF v_prev IS NOT NULL AND (v_done OR DATE(v_at) <> v_prev) THEN
      CALL rpt_line('SUB', DATE_FORMAT(v_prev,'%d/%m/%Y'), NULL, NULL, CONCAT(n, ' transaction(s)'), NULL, NULL, NULL);
      SET n = 0;
    END IF;
    IF v_done THEN LEAVE scan; END IF;
    SET n = n + 1, v_all = v_all + 1, v_prev = DATE(v_at);
    CALL rpt_line('ROW', DATE_FORMAT(v_at,'%d/%m/%Y %H:%i:%s'), v_site, v_matric, v_name, v_course, v_section, v_action);
  END LOOP;
  CLOSE c;
  CALL rpt_line('TOTAL', NULL, NULL, NULL, CONCAT('TOTAL: ', v_all, ' transaction(s)'), NULL, NULL, NULL);
  SELECT * FROM rpt_out ORDER BY line_no;
END$$
DELIMITER ;

-- =====================================================================
-- 11. DECISION-MAKING QUERIES (two per member, different levels)
-- =====================================================================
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

-- [MEMBER 2 - QUERY 2] STRATEGIC : is the fragmentation good? Share of registrations that cross sites
CREATE VIEW q4_cross_site AS
  SELECT d.student_site AS Student_Site, d.section_site AS Section_Site, COUNT(*) AS Registrations,
         COUNT(DISTINCT d.matric_no) AS Students,
         ROUND(100 * COUNT(*) / (SELECT COUNT(*) FROM v_registration), 1) AS Percent_Of_All,
         IF(d.student_site = d.section_site, 'LOCAL (1 site)', 'DISTRIBUTED (2PC)') AS Transaction_Type
    FROM v_reg_detail d
   GROUP BY d.student_site, d.section_site
   ORDER BY Registrations DESC;

-- [MEMBER 3 - QUERY 1] TACTICAL : is the teaching load balanced between lecturers?
CREATE VIEW q5_lecturer_load AS
  SELECT l.staff_no AS Staff_No, l.lecturer_name AS Lecturer, l.faculty_code AS Faculty, l.site_code AS Site,
         COUNT(DISTINCT s.section_id) AS Sections, ROUND(SUM(h.hours), 1) AS Weekly_Hours, SUM(s.seat_taken) AS Students,
         CASE WHEN SUM(h.hours) > 12 THEN 'OVERLOADED' WHEN SUM(h.hours) < 4 THEN 'LIGHT' ELSE 'NORMAL' END AS Load_Level
    FROM v_lecturer l
    JOIN v_section s ON s.staff_no = l.staff_no
    JOIN (SELECT section_id, SUM(TIME_TO_SEC(TIMEDIFF(end_time, start_time))) / 3600 AS hours
            FROM v_class_slot GROUP BY section_id) h ON h.section_id = s.section_id
   GROUP BY l.staff_no, l.lecturer_name, l.faculty_code, l.site_code
   ORDER BY Weekly_Hours DESC, Students DESC;

-- [MEMBER 3 - QUERY 2] OPERATIONAL : when is each site busiest (rooms, shuttle bus, network support)?
CREATE VIEW q6_peak_time AS
  SELECT t.site_code AS Site, fn_day_name(t.day_no) AS Day, TIME_FORMAT(t.start_time,'%H:%i') AS Start_Time,
         COUNT(DISTINCT t.room) AS Rooms_Used, COUNT(*) AS Classes, SUM(s.seat_taken) AS Students_In_Class
    FROM v_class_slot t
    JOIN v_section s ON s.section_id = t.section_id
   GROUP BY t.site_code, t.day_no, t.start_time
   ORDER BY Students_In_Class DESC, Site;


-- =====================================================================
-- 12. SITE TRIGGERS (BUSINESS RULES) AND PARTICIPANT PROCEDURES
-- =====================================================================

-- ---------------------------------------------------------------------
-- SITE A : business-rule triggers and local (participant) procedures
-- ---------------------------------------------------------------------
USE smap_site_a;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 2] total credits may never exceed the semester maximum
CREATE TRIGGER trg_reg_credit_limit BEFORE INSERT ON registration FOR EACH ROW
BEGIN
  DECLARE v_now, v_new, v_max INT DEFAULT 0;
  SELECT COALESCE(SUM(c.credit_hour),0) INTO v_now
    FROM registration r JOIN course c ON c.course_code = r.course_code
   WHERE r.matric_no = NEW.matric_no AND r.term_id = NEW.term_id;
  SELECT credit_hour INTO v_new FROM course WHERE course_code = NEW.course_code;
  SELECT max_credit  INTO v_max FROM academic_term WHERE term_id = NEW.term_id;
  IF v_now + v_new > v_max THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 1] no overbooking, and no limit below the students already inside
CREATE TRIGGER trg_section_seat_guard BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_held INT DEFAULT 0;
  IF NEW.seat_limit < OLD.seat_limit THEN
    -- seats promised to a running 2PC must stay available, or its commit would fail later
    SELECT COUNT(*) INTO v_held FROM prepared_op WHERE section_id = NEW.section_id AND op_type = 'SEAT_TAKE';
    IF NEW.seat_limit < NEW.seat_taken + v_held THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Seat limit cannot be lower than the registered and promised seats';
    END IF;
  ELSEIF NEW.seat_taken > NEW.seat_limit THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 2] every add / change / drop is written to the audit trail
CREATE TRIGGER trg_reg_audit_add AFTER INSERT ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'ADD')$$
CREATE TRIGGER trg_reg_audit_change AFTER UPDATE ON registration FOR EACH ROW
BEGIN
  IF NEW.section_id <> OLD.section_id THEN
    INSERT INTO reg_audit (matric_no, course_code, section_id, action)
    VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'CHANGE');
  END IF;
END$$
CREATE TRIGGER trg_reg_audit_drop AFTER DELETE ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (OLD.matric_no, OLD.course_code, OLD.section_id, 'DROP')$$

-- 2PC PARTICIPANT, phase 1 : section side (seat counters) ------------------
CREATE PROCEDURE sp_prepare_seat(IN p_gtid VARCHAR(50), IN p_take INT, IN p_free INT,
                                 OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_limit, v_taken, v_held INT DEFAULT NULL;
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  IF p_take IS NOT NULL THEN
    -- exclusive row lock: competing students queue here
    SELECT seat_limit, seat_taken INTO v_limit, v_taken
      FROM section WHERE section_id = p_take FOR UPDATE;
    SELECT COUNT(*) INTO v_held FROM prepared_op
     WHERE section_id = p_take AND op_type = 'SEAT_TAKE';
    IF v_limit IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found';
    ELSEIF v_taken + v_held >= v_limit THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
    END IF;
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_TAKE', p_take);
  END IF;
  IF p_free IS NOT NULL THEN
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_FREE', p_free);
  END IF;
  COMMIT;   -- the promise is now durable
END$$

-- 2PC PARTICIPANT, phase 1 : student side (registration row) ----------------
CREATE PROCEDURE sp_prepare_reg(IN p_gtid VARCHAR(50), IN p_kind VARCHAR(10), IN p_matric VARCHAR(10),
                                IN p_term INT, IN p_course VARCHAR(8), IN p_section INT,
                                OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_exists, v_pending, v_credit, v_max INT DEFAULT 0;
  DECLARE v_student VARCHAR(10);
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  SELECT matric_no INTO v_student FROM student WHERE matric_no = p_matric FOR UPDATE;
  SELECT COUNT(*) INTO v_pending FROM prepared_op
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF v_pending > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A previous transaction for this course is still in doubt';
  END IF;
  SELECT COUNT(*) INTO v_exists FROM registration
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF p_kind = 'REG_ADD' THEN
    IF v_exists > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is already registered';
    END IF;
    -- registered + promised + requested credits
    SELECT (SELECT COALESCE(SUM(c.credit_hour),0) FROM registration r JOIN course c ON c.course_code = r.course_code
             WHERE r.matric_no = p_matric AND r.term_id = p_term)
         + (SELECT COALESCE(SUM(c.credit_hour),0) FROM prepared_op o JOIN course c ON c.course_code = o.course_code
             WHERE o.matric_no = p_matric AND o.term_id = p_term AND o.op_type = 'REG_ADD')
         + (SELECT credit_hour FROM course WHERE course_code = p_course)
      INTO v_credit;
    SELECT max_credit INTO v_max FROM academic_term WHERE term_id = p_term;
    IF v_credit > v_max THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
    END IF;
  ELSEIF v_exists = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is not registered';
  END IF;
  INSERT INTO prepared_op (gtid, op_type, section_id, matric_no, term_id, course_code)
  VALUES (p_gtid, p_kind, p_section, p_matric, p_term, p_course);
  COMMIT;
END$$

-- 2PC PARTICIPANT, phase 2 : apply the promised work. Safe to repeat (idempotent).
CREATE PROCEDURE sp_commit_local(IN p_gtid VARCHAR(50))
BEGIN
  DECLARE v_n INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COUNT(*) INTO v_n FROM prepared_op WHERE gtid = p_gtid FOR UPDATE;
  -- no UPDATE ... JOIN here: MariaDB handlers cannot catch a CHECK error raised by one
  UPDATE section SET seat_taken = seat_taken + 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_TAKE');
  UPDATE section SET seat_taken = seat_taken - 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_FREE');
  INSERT INTO registration (matric_no, term_id, course_code, section_id)
  SELECT matric_no, term_id, course_code, section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'REG_ADD';
  UPDATE registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_MOVE'
     SET r.section_id = o.section_id;
  DELETE r FROM registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_DROP';
  DELETE FROM prepared_op WHERE gtid = p_gtid;
  COMMIT;
END$$

CREATE PROCEDURE sp_abort_local(IN p_gtid VARCHAR(50))
BEGIN
  DELETE FROM prepared_op WHERE gtid = p_gtid;
END$$

CREATE PROCEDURE sp_open_section_local(IN p_term INT, IN p_course VARCHAR(8), IN p_staff VARCHAR(8), IN p_limit INT,
                                       IN p_day INT, IN p_start TIME, IN p_end TIME, IN p_room VARCHAR(20),
                                       OUT p_section INT)
BEGIN
  DECLARE v_no INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COALESCE(MAX(section_id), 100000) + 1 INTO p_section FROM section FOR UPDATE;
  SELECT COALESCE(MAX(section_no), 0) + 1 INTO v_no FROM section WHERE term_id = p_term AND course_code = p_course;
  INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit)
  VALUES (p_section, p_term, p_course, v_no, p_staff, p_limit);
  INSERT INTO class_slot (section_id, day_no, start_time, end_time, room)
  VALUES (p_section, p_day, p_start, p_end, p_room);
  COMMIT;
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- SITE B : business-rule triggers and local (participant) procedures
-- ---------------------------------------------------------------------
USE smap_site_b;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 2] total credits may never exceed the semester maximum
CREATE TRIGGER trg_reg_credit_limit BEFORE INSERT ON registration FOR EACH ROW
BEGIN
  DECLARE v_now, v_new, v_max INT DEFAULT 0;
  SELECT COALESCE(SUM(c.credit_hour),0) INTO v_now
    FROM registration r JOIN course c ON c.course_code = r.course_code
   WHERE r.matric_no = NEW.matric_no AND r.term_id = NEW.term_id;
  SELECT credit_hour INTO v_new FROM course WHERE course_code = NEW.course_code;
  SELECT max_credit  INTO v_max FROM academic_term WHERE term_id = NEW.term_id;
  IF v_now + v_new > v_max THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 1] no overbooking, and no limit below the students already inside
CREATE TRIGGER trg_section_seat_guard BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_held INT DEFAULT 0;
  IF NEW.seat_limit < OLD.seat_limit THEN
    -- seats promised to a running 2PC must stay available, or its commit would fail later
    SELECT COUNT(*) INTO v_held FROM prepared_op WHERE section_id = NEW.section_id AND op_type = 'SEAT_TAKE';
    IF NEW.seat_limit < NEW.seat_taken + v_held THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Seat limit cannot be lower than the registered and promised seats';
    END IF;
  ELSEIF NEW.seat_taken > NEW.seat_limit THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 2] every add / change / drop is written to the audit trail
CREATE TRIGGER trg_reg_audit_add AFTER INSERT ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'ADD')$$
CREATE TRIGGER trg_reg_audit_change AFTER UPDATE ON registration FOR EACH ROW
BEGIN
  IF NEW.section_id <> OLD.section_id THEN
    INSERT INTO reg_audit (matric_no, course_code, section_id, action)
    VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'CHANGE');
  END IF;
END$$
CREATE TRIGGER trg_reg_audit_drop AFTER DELETE ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (OLD.matric_no, OLD.course_code, OLD.section_id, 'DROP')$$

-- 2PC PARTICIPANT, phase 1 : section side (seat counters) ------------------
CREATE PROCEDURE sp_prepare_seat(IN p_gtid VARCHAR(50), IN p_take INT, IN p_free INT,
                                 OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_limit, v_taken, v_held INT DEFAULT NULL;
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  IF p_take IS NOT NULL THEN
    -- exclusive row lock: competing students queue here
    SELECT seat_limit, seat_taken INTO v_limit, v_taken
      FROM section WHERE section_id = p_take FOR UPDATE;
    SELECT COUNT(*) INTO v_held FROM prepared_op
     WHERE section_id = p_take AND op_type = 'SEAT_TAKE';
    IF v_limit IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found';
    ELSEIF v_taken + v_held >= v_limit THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
    END IF;
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_TAKE', p_take);
  END IF;
  IF p_free IS NOT NULL THEN
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_FREE', p_free);
  END IF;
  COMMIT;   -- the promise is now durable
END$$

-- 2PC PARTICIPANT, phase 1 : student side (registration row) ----------------
CREATE PROCEDURE sp_prepare_reg(IN p_gtid VARCHAR(50), IN p_kind VARCHAR(10), IN p_matric VARCHAR(10),
                                IN p_term INT, IN p_course VARCHAR(8), IN p_section INT,
                                OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_exists, v_pending, v_credit, v_max INT DEFAULT 0;
  DECLARE v_student VARCHAR(10);
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  SELECT matric_no INTO v_student FROM student WHERE matric_no = p_matric FOR UPDATE;
  SELECT COUNT(*) INTO v_pending FROM prepared_op
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF v_pending > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A previous transaction for this course is still in doubt';
  END IF;
  SELECT COUNT(*) INTO v_exists FROM registration
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF p_kind = 'REG_ADD' THEN
    IF v_exists > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is already registered';
    END IF;
    -- registered + promised + requested credits
    SELECT (SELECT COALESCE(SUM(c.credit_hour),0) FROM registration r JOIN course c ON c.course_code = r.course_code
             WHERE r.matric_no = p_matric AND r.term_id = p_term)
         + (SELECT COALESCE(SUM(c.credit_hour),0) FROM prepared_op o JOIN course c ON c.course_code = o.course_code
             WHERE o.matric_no = p_matric AND o.term_id = p_term AND o.op_type = 'REG_ADD')
         + (SELECT credit_hour FROM course WHERE course_code = p_course)
      INTO v_credit;
    SELECT max_credit INTO v_max FROM academic_term WHERE term_id = p_term;
    IF v_credit > v_max THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
    END IF;
  ELSEIF v_exists = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is not registered';
  END IF;
  INSERT INTO prepared_op (gtid, op_type, section_id, matric_no, term_id, course_code)
  VALUES (p_gtid, p_kind, p_section, p_matric, p_term, p_course);
  COMMIT;
END$$

-- 2PC PARTICIPANT, phase 2 : apply the promised work. Safe to repeat (idempotent).
CREATE PROCEDURE sp_commit_local(IN p_gtid VARCHAR(50))
BEGIN
  DECLARE v_n INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COUNT(*) INTO v_n FROM prepared_op WHERE gtid = p_gtid FOR UPDATE;
  -- no UPDATE ... JOIN here: MariaDB handlers cannot catch a CHECK error raised by one
  UPDATE section SET seat_taken = seat_taken + 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_TAKE');
  UPDATE section SET seat_taken = seat_taken - 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_FREE');
  INSERT INTO registration (matric_no, term_id, course_code, section_id)
  SELECT matric_no, term_id, course_code, section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'REG_ADD';
  UPDATE registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_MOVE'
     SET r.section_id = o.section_id;
  DELETE r FROM registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_DROP';
  DELETE FROM prepared_op WHERE gtid = p_gtid;
  COMMIT;
END$$

CREATE PROCEDURE sp_abort_local(IN p_gtid VARCHAR(50))
BEGIN
  DELETE FROM prepared_op WHERE gtid = p_gtid;
END$$

CREATE PROCEDURE sp_open_section_local(IN p_term INT, IN p_course VARCHAR(8), IN p_staff VARCHAR(8), IN p_limit INT,
                                       IN p_day INT, IN p_start TIME, IN p_end TIME, IN p_room VARCHAR(20),
                                       OUT p_section INT)
BEGIN
  DECLARE v_no INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COALESCE(MAX(section_id), 200000) + 1 INTO p_section FROM section FOR UPDATE;
  SELECT COALESCE(MAX(section_no), 0) + 1 INTO v_no FROM section WHERE term_id = p_term AND course_code = p_course;
  INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit)
  VALUES (p_section, p_term, p_course, v_no, p_staff, p_limit);
  INSERT INTO class_slot (section_id, day_no, start_time, end_time, room)
  VALUES (p_section, p_day, p_start, p_end, p_room);
  COMMIT;
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- SITE C : business-rule triggers and local (participant) procedures
-- ---------------------------------------------------------------------
USE smap_site_c;
DELIMITER $$
-- [MEMBER 1 - TRIGGER 2] total credits may never exceed the semester maximum
CREATE TRIGGER trg_reg_credit_limit BEFORE INSERT ON registration FOR EACH ROW
BEGIN
  DECLARE v_now, v_new, v_max INT DEFAULT 0;
  SELECT COALESCE(SUM(c.credit_hour),0) INTO v_now
    FROM registration r JOIN course c ON c.course_code = r.course_code
   WHERE r.matric_no = NEW.matric_no AND r.term_id = NEW.term_id;
  SELECT credit_hour INTO v_new FROM course WHERE course_code = NEW.course_code;
  SELECT max_credit  INTO v_max FROM academic_term WHERE term_id = NEW.term_id;
  IF v_now + v_new > v_max THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 1] no overbooking, and no limit below the students already inside
CREATE TRIGGER trg_section_seat_guard BEFORE UPDATE ON section FOR EACH ROW
BEGIN
  DECLARE v_held INT DEFAULT 0;
  IF NEW.seat_limit < OLD.seat_limit THEN
    -- seats promised to a running 2PC must stay available, or its commit would fail later
    SELECT COUNT(*) INTO v_held FROM prepared_op WHERE section_id = NEW.section_id AND op_type = 'SEAT_TAKE';
    IF NEW.seat_limit < NEW.seat_taken + v_held THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Seat limit cannot be lower than the registered and promised seats';
    END IF;
  ELSEIF NEW.seat_taken > NEW.seat_limit THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
  END IF;
END$$

-- [MEMBER 2 - TRIGGER 2] every add / change / drop is written to the audit trail
CREATE TRIGGER trg_reg_audit_add AFTER INSERT ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'ADD')$$
CREATE TRIGGER trg_reg_audit_change AFTER UPDATE ON registration FOR EACH ROW
BEGIN
  IF NEW.section_id <> OLD.section_id THEN
    INSERT INTO reg_audit (matric_no, course_code, section_id, action)
    VALUES (NEW.matric_no, NEW.course_code, NEW.section_id, 'CHANGE');
  END IF;
END$$
CREATE TRIGGER trg_reg_audit_drop AFTER DELETE ON registration FOR EACH ROW
  INSERT INTO reg_audit (matric_no, course_code, section_id, action)
  VALUES (OLD.matric_no, OLD.course_code, OLD.section_id, 'DROP')$$

-- 2PC PARTICIPANT, phase 1 : section side (seat counters) ------------------
CREATE PROCEDURE sp_prepare_seat(IN p_gtid VARCHAR(50), IN p_take INT, IN p_free INT,
                                 OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_limit, v_taken, v_held INT DEFAULT NULL;
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  IF p_take IS NOT NULL THEN
    -- exclusive row lock: competing students queue here
    SELECT seat_limit, seat_taken INTO v_limit, v_taken
      FROM section WHERE section_id = p_take FOR UPDATE;
    SELECT COUNT(*) INTO v_held FROM prepared_op
     WHERE section_id = p_take AND op_type = 'SEAT_TAKE';
    IF v_limit IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section not found';
    ELSEIF v_taken + v_held >= v_limit THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Section is full';
    END IF;
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_TAKE', p_take);
  END IF;
  IF p_free IS NOT NULL THEN
    INSERT INTO prepared_op (gtid, op_type, section_id) VALUES (p_gtid, 'SEAT_FREE', p_free);
  END IF;
  COMMIT;   -- the promise is now durable
END$$

-- 2PC PARTICIPANT, phase 1 : student side (registration row) ----------------
CREATE PROCEDURE sp_prepare_reg(IN p_gtid VARCHAR(50), IN p_kind VARCHAR(10), IN p_matric VARCHAR(10),
                                IN p_term INT, IN p_course VARCHAR(8), IN p_section INT,
                                OUT p_vote VARCHAR(3), OUT p_reason VARCHAR(255))
BEGIN
  DECLARE v_exists, v_pending, v_credit, v_max INT DEFAULT 0;
  DECLARE v_student VARCHAR(10);
  DECLARE v_err VARCHAR(255);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
    ROLLBACK;
    SET p_vote = 'NO', p_reason = v_err;
  END;
  SET p_vote = 'YES', p_reason = 'ready';
  START TRANSACTION;
  SELECT matric_no INTO v_student FROM student WHERE matric_no = p_matric FOR UPDATE;
  SELECT COUNT(*) INTO v_pending FROM prepared_op
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF v_pending > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A previous transaction for this course is still in doubt';
  END IF;
  SELECT COUNT(*) INTO v_exists FROM registration
   WHERE matric_no = p_matric AND term_id = p_term AND course_code = p_course;
  IF p_kind = 'REG_ADD' THEN
    IF v_exists > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is already registered';
    END IF;
    -- registered + promised + requested credits
    SELECT (SELECT COALESCE(SUM(c.credit_hour),0) FROM registration r JOIN course c ON c.course_code = r.course_code
             WHERE r.matric_no = p_matric AND r.term_id = p_term)
         + (SELECT COALESCE(SUM(c.credit_hour),0) FROM prepared_op o JOIN course c ON c.course_code = o.course_code
             WHERE o.matric_no = p_matric AND o.term_id = p_term AND o.op_type = 'REG_ADD')
         + (SELECT credit_hour FROM course WHERE course_code = p_course)
      INTO v_credit;
    SELECT max_credit INTO v_max FROM academic_term WHERE term_id = p_term;
    IF v_credit > v_max THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Maximum credits for this semester exceeded';
    END IF;
  ELSEIF v_exists = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Course is not registered';
  END IF;
  INSERT INTO prepared_op (gtid, op_type, section_id, matric_no, term_id, course_code)
  VALUES (p_gtid, p_kind, p_section, p_matric, p_term, p_course);
  COMMIT;
END$$

-- 2PC PARTICIPANT, phase 2 : apply the promised work. Safe to repeat (idempotent).
CREATE PROCEDURE sp_commit_local(IN p_gtid VARCHAR(50))
BEGIN
  DECLARE v_n INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COUNT(*) INTO v_n FROM prepared_op WHERE gtid = p_gtid FOR UPDATE;
  -- no UPDATE ... JOIN here: MariaDB handlers cannot catch a CHECK error raised by one
  UPDATE section SET seat_taken = seat_taken + 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_TAKE');
  UPDATE section SET seat_taken = seat_taken - 1
   WHERE section_id IN (SELECT section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'SEAT_FREE');
  INSERT INTO registration (matric_no, term_id, course_code, section_id)
  SELECT matric_no, term_id, course_code, section_id FROM prepared_op WHERE gtid = p_gtid AND op_type = 'REG_ADD';
  UPDATE registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_MOVE'
     SET r.section_id = o.section_id;
  DELETE r FROM registration r JOIN prepared_op o ON o.matric_no = r.matric_no AND o.term_id = r.term_id
         AND o.course_code = r.course_code AND o.gtid = p_gtid AND o.op_type = 'REG_DROP';
  DELETE FROM prepared_op WHERE gtid = p_gtid;
  COMMIT;
END$$

CREATE PROCEDURE sp_abort_local(IN p_gtid VARCHAR(50))
BEGIN
  DELETE FROM prepared_op WHERE gtid = p_gtid;
END$$

CREATE PROCEDURE sp_open_section_local(IN p_term INT, IN p_course VARCHAR(8), IN p_staff VARCHAR(8), IN p_limit INT,
                                       IN p_day INT, IN p_start TIME, IN p_end TIME, IN p_room VARCHAR(20),
                                       OUT p_section INT)
BEGIN
  DECLARE v_no INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  SELECT COALESCE(MAX(section_id), 300000) + 1 INTO p_section FROM section FOR UPDATE;
  SELECT COALESCE(MAX(section_no), 0) + 1 INTO v_no FROM section WHERE term_id = p_term AND course_code = p_course;
  INSERT INTO section (section_id, term_id, course_code, section_no, staff_no, seat_limit)
  VALUES (p_section, p_term, p_course, v_no, p_staff, p_limit);
  INSERT INTO class_slot (section_id, day_no, start_time, end_time, room)
  VALUES (p_section, p_day, p_start, p_end, p_room);
  COMMIT;
END$$
DELIMITER ;


-- =====================================================================
-- 13. SECURITY : ROLES AND PRIVILEGES
-- =====================================================================
-- The website logs in as smap_app, which has almost no rights of its own.
-- After a person signs in, the website runs SET ROLE for that person's role.
CREATE ROLE smap_student;
CREATE ROLE smap_staff;
CREATE ROLE smap_dba;
CREATE USER 'smap_app'@'localhost' IDENTIFIED BY 'smap_app_demo';
CREATE USER 'smap_app'@'127.0.0.1' IDENTIFIED BY 'smap_app_demo';
GRANT EXECUTE ON PROCEDURE smap_global.sp_login_lookup TO 'smap_app'@'localhost';
GRANT smap_student TO 'smap_app'@'localhost';
GRANT smap_staff TO 'smap_app'@'localhost';
GRANT smap_dba TO 'smap_app'@'localhost';
GRANT EXECUTE ON PROCEDURE smap_global.sp_login_lookup TO 'smap_app'@'127.0.0.1';
GRANT smap_student TO 'smap_app'@'127.0.0.1';
GRANT smap_staff TO 'smap_app'@'127.0.0.1';
GRANT smap_dba TO 'smap_app'@'127.0.0.1';

-- student : own registration only, no base tables
GRANT SELECT ON smap_global.v_term TO smap_student;
GRANT SELECT ON smap_global.v_course TO smap_student;
GRANT SELECT ON smap_global.v_faculty TO smap_student;
GRANT SELECT ON smap_global.v_prerequisite TO smap_student;
GRANT SELECT ON smap_global.v_offered TO smap_student;
GRANT SELECT ON smap_global.v_class_slot TO smap_student;
GRANT SELECT ON smap_global.v_student_full TO smap_student;
GRANT SELECT ON smap_global.v_reg_detail TO smap_student;
GRANT SELECT ON smap_global.v_recommendation TO smap_student;
GRANT SELECT ON smap_global.v_completed_course TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_register_course TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_drop_course TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_change_section TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_respond_recommendation TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_update_address TO smap_student;
GRANT EXECUTE ON PROCEDURE smap_global.sp_change_password TO smap_student;
GRANT EXECUTE ON FUNCTION smap_global.fn_slots TO smap_student;

-- staff : queries, reports, sections and periods
GRANT SELECT ON smap_global.v_term TO smap_staff;
GRANT SELECT ON smap_global.v_course TO smap_staff;
GRANT SELECT ON smap_global.v_faculty TO smap_staff;
GRANT SELECT ON smap_global.v_prerequisite TO smap_staff;
GRANT SELECT ON smap_global.v_offered TO smap_staff;
GRANT SELECT ON smap_global.v_class_slot TO smap_staff;
GRANT SELECT ON smap_global.v_student TO smap_staff;
GRANT SELECT ON smap_global.v_lecturer TO smap_staff;
GRANT SELECT ON smap_global.v_registration TO smap_staff;
GRANT SELECT ON smap_global.q1_programme_performance TO smap_staff;
GRANT SELECT ON smap_global.q2_long_class_days TO smap_staff;
GRANT SELECT ON smap_global.q3_next_semester_demand TO smap_staff;
GRANT SELECT ON smap_global.q4_cross_site TO smap_staff;
GRANT SELECT ON smap_global.q5_lecturer_load TO smap_staff;
GRANT SELECT ON smap_global.q6_peak_time TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.sp_open_section TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.sp_set_seat_limit TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.sp_set_period TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.sp_change_password TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_faculty_summary TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_class_list TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_student_statement TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_credit_exception TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_course_demand TO smap_staff;
GRANT EXECUTE ON PROCEDURE smap_global.rpt_audit_trail TO smap_staff;
GRANT EXECUTE ON FUNCTION smap_global.fn_slots TO smap_staff;

-- dba : all four schemas, for the distributed database console
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON smap_global.* TO smap_dba;
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON smap_site_a.* TO smap_dba;
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON smap_site_b.* TO smap_dba;
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON smap_site_c.* TO smap_dba;


-- =====================================================================
-- 14. SELF-TEST (output for the report)
-- =====================================================================
USE smap_global;
-- 14.1 fragments per site
SELECT site_code, COUNT(*) AS students FROM v_student GROUP BY site_code;
SELECT site_code, COUNT(*) AS sections, SUM(seat_taken) AS seats_taken FROM v_section GROUP BY site_code;
-- 14.2 seat counters must equal the registrations collected from all sites (0 rows = correct)
SELECT s.section_id, s.seat_taken, COUNT(r.matric_no) AS counted
  FROM v_section s LEFT JOIN v_registration r ON r.section_id = s.section_id
 GROUP BY s.section_id, s.seat_taken HAVING s.seat_taken <> counted;
-- 14.3 replicas are identical
CALL sp_check_replicas();
-- 14.4 serializability of the five sample schedules
CALL sp_test_serializability(1, @c, @co, @v, @vo); SELECT 'S1' AS schedule, @c AS conflict_ok, @co AS conflict_order, @v AS view_ok, @vo AS view_order;
CALL sp_test_serializability(2, @c, @co, @v, @vo); SELECT 'S2' AS schedule, @c AS conflict_ok, @co AS conflict_order, @v AS view_ok, @vo AS view_order;
CALL sp_test_serializability(3, @c, @co, @v, @vo); SELECT 'S3' AS schedule, @c AS conflict_ok, @co AS conflict_order, @v AS view_ok, @vo AS view_order;
CALL sp_test_serializability(4, @c, @co, @v, @vo); SELECT 'S4' AS schedule, @c AS conflict_ok, @co AS conflict_order, @v AS view_ok, @vo AS view_order;
CALL sp_test_serializability(5, @c, @co, @v, @vo); SELECT 'S5' AS schedule, @c AS conflict_ok, @co AS conflict_order, @v AS view_ok, @vo AS view_order;
-- 14.5 2PC: student at Site C, section at Site A (UHB33103 section 1)
SET @stu = 'AN250101', @sec = 100037;
CALL sp_2pc_execute('ADD', @stu, 202620271, 'UHB33103', @sec, NULL, 'VOTE_NO', @g, @d, @r);                SELECT 'abort scenario' AS test, @d AS result, @r AS reason;
CALL sp_2pc_execute('ADD', @stu, 202620271, 'UHB33103', @sec, NULL, 'CRASH_BEFORE_DECISION', @g, @d, @r);  SELECT 'coordinator crash, no decision' AS test, @d AS result, @r AS reason;
CALL sp_2pc_recover(@n); SELECT 'recovery' AS test, state, reason FROM tpc_transaction WHERE gtid = @g;
CALL sp_2pc_execute('ADD', @stu, 202620271, 'UHB33103', @sec, NULL, 'PARTICIPANT_CRASH', @g, @d, @r);      SELECT 'participant crash after decision' AS test, @d AS result, @r AS reason;
SELECT 'in doubt' AS test, v.* FROM v_prepared_op v;
CALL sp_2pc_recover(@n); SELECT 'recovery' AS test, state, reason FROM tpc_transaction WHERE gtid = @g;
SELECT logged_at, node, phase, message FROM tpc_log WHERE gtid = @g ORDER BY log_id;
CALL sp_2pc_execute('DROP', @stu, 202620271, 'UHB33103', NULL, @sec, 'NONE', @g, @d, @r);                  SELECT 'commit scenario (drop)' AS test, @d AS result, @r AS reason;
SELECT 'smap_all.sql finished' AS status;
