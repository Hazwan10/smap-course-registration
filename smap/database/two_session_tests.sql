-- =====================================================================
-- DISTRIBUTED TRANSACTION CONTROL - manual test with TWO windows
-- The website runs the same tests under "Locks & Concurrency".
-- Open two MySQL windows (T1 and T2) and copy the lines in step order.
-- Every test ends with ROLLBACK, so the sample data does not change.
-- 100001 = a section at Site A, 200001 = a section at Site B
-- =====================================================================

-- TEST 1 : EXCLUSIVE LOCK --------------------------------------------
/* T1 */ START TRANSACTION;
/* T1 */ SELECT seat_taken FROM smap_site_a.section WHERE section_id = 100001 FOR UPDATE;
/* T2 */ SET SESSION innodb_lock_wait_timeout = 5;
/* T2 */ START TRANSACTION;
/* T2 */ SELECT seat_taken FROM smap_site_a.section WHERE section_id = 100001 FOR UPDATE;   -- waits, then error 1205
/* T1 */ ROLLBACK;
/* T2 */ SELECT seat_taken FROM smap_site_a.section WHERE section_id = 100001 FOR UPDATE;   -- works now
/* T2 */ ROLLBACK;
-- Result: only one transaction can hold an exclusive (X) lock on a row.

-- TEST 2 : SHARED LOCK -----------------------------------------------
/* T1 */ START TRANSACTION;
/* T1 */ SELECT seat_limit FROM smap_site_a.section WHERE section_id = 100001 LOCK IN SHARE MODE;
/* T2 */ START TRANSACTION;
/* T2 */ SELECT seat_limit FROM smap_site_a.section WHERE section_id = 100001 LOCK IN SHARE MODE;   -- works, S + S
/* T2 */ UPDATE smap_site_a.section SET seat_limit = seat_limit + 1 WHERE section_id = 100001;      -- waits, S + X
/* T1 */ ROLLBACK;      -- T2 continues if it has not timed out yet
/* T2 */ ROLLBACK;
-- Result: shared locks can be held together, but they block a writer.

-- TEST 3 : DEADLOCK BETWEEN TWO SITES AND RECOVERY -------------------
/* T1 */ START TRANSACTION;
/* T2 */ START TRANSACTION;
/* T1 */ UPDATE smap_site_a.section SET seat_limit = seat_limit + 1 WHERE section_id = 100001;
/* T2 */ UPDATE smap_site_b.section SET seat_limit = seat_limit + 1 WHERE section_id = 200001;
/* T1 */ UPDATE smap_site_b.section SET seat_limit = seat_limit + 1 WHERE section_id = 200001;      -- waits for T2
/* T2 */ UPDATE smap_site_a.section SET seat_limit = seat_limit + 1 WHERE section_id = 100001;      -- error 1213 in one window
/* T1 */ ROLLBACK;
/* T2 */ ROLLBACK;
-- Evidence for the report (run as root): SHOW ENGINE INNODB STATUS;
-- Recovery: InnoDB already rolled back the victim. Run its transaction again and it succeeds.
-- Prevention: always lock the sites in the same order (A, then B, then C).

-- TEST 4 : ISOLATION LEVELS ------------------------------------------
-- Repeat with READ UNCOMMITTED, READ COMMITTED, REPEATABLE READ, SERIALIZABLE
/* T1 */ SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
/* T1 */ START TRANSACTION;
/* T1 */ SELECT seat_limit FROM smap_site_a.section WHERE section_id = 100001;                      -- first value
/* T2 */ START TRANSACTION;
/* T2 */ UPDATE smap_site_a.section SET seat_limit = seat_limit + 5 WHERE section_id = 100001;      -- SERIALIZABLE: waits
/* T1 */ SELECT seat_limit FROM smap_site_a.section WHERE section_id = 100001;                      -- READ UNCOMMITTED: dirty read
/* T2 */ ROLLBACK;
/* T1 */ ROLLBACK;
/* T1 */ SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ;
-- To see the non-repeatable read at READ COMMITTED, use COMMIT in T2 and read again in T1,
-- then restore the value with: UPDATE smap_site_a.section SET seat_limit = seat_limit - 5 WHERE section_id = 100001;
