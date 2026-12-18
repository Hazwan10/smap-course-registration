<?php
// Live concurrency tests. Each test opens real, separate database connections.
// Every log row is [session, SQL or action, result]. An empty session means a heading.

function lab_error(mysqli_sql_exception $e): string
{
    return match ($e->getCode()) {
        1205 => 'BLOCKED: lock wait timeout (error 1205)',
        1213 => 'DEADLOCK: rolled back as the victim (error 1213)',
        default => 'ERROR ' . $e->getCode() . ': ' . $e->getMessage(),
    };
}

/** Run SQL on a connection and describe the result in words. */
function lab_run(mysqli $c, string $sql): string
{
    try {
        $r = $c->query($sql);
        if ($r instanceof mysqli_result) {
            $x = $r->fetch_row();
            $r->free();
            return $x ? 'OK, value = ' . implode(' / ', $x) : 'OK, no row';
        }
        return $c->affected_rows > 0 ? "OK, {$c->affected_rows} row changed" : 'OK';
    } catch (mysqli_sql_exception $e) {
        return lab_error($e);
    }
}

/** One section at Site A and one at Site B. */
function lab_sections(): array
{
    return [(int)row('SELECT MIN(section_id) AS i FROM smap_site_a.section')['i'], (int)row('SELECT MIN(section_id) AS i FROM smap_site_b.section')['i']];
}

function lab_exclusive(): array
{
    [$a] = lab_sections();
    $t1 = db_connect('ADMIN'); $t2 = db_connect('ADMIN'); $log = [];
    $do = function (string $s, mysqli $c, string $q) use (&$log) { $log[] = [$s, $q, lab_run($c, $q)]; };
    $read = "SELECT seat_taken FROM smap_site_a.section WHERE section_id = $a FOR UPDATE";
    $do('T2', $t2, 'SET SESSION innodb_lock_wait_timeout = 1');
    $do('T1', $t1, 'START TRANSACTION');
    $do('T1', $t1, $read);
    $do('T2', $t2, 'START TRANSACTION');
    $do('T2', $t2, $read);
    $do('T1', $t1, 'COMMIT');
    $do('T2', $t2, $read);
    $do('T2', $t2, 'ROLLBACK');
    return [$log, 'T1 holds an exclusive lock on the seat row, so T2 must wait. After T1 commits, T2 gets the lock. This is why two students cannot take the same last seat.'];
}

function lab_shared(): array
{
    [$a] = lab_sections();
    $t1 = db_connect('ADMIN'); $t2 = db_connect('ADMIN'); $log = [];
    $do = function (string $s, mysqli $c, string $q) use (&$log) { $log[] = [$s, $q, lab_run($c, $q)]; };
    $read = "SELECT seat_limit FROM smap_site_a.section WHERE section_id = $a LOCK IN SHARE MODE";
    $write = "UPDATE smap_site_a.section SET seat_limit = seat_limit + 1 WHERE section_id = $a";
    $do('T2', $t2, 'SET SESSION innodb_lock_wait_timeout = 1');
    $do('T1', $t1, 'START TRANSACTION');
    $do('T1', $t1, $read);
    $do('T2', $t2, 'START TRANSACTION');
    $do('T2', $t2, $read);
    $do('T2', $t2, $write);
    $do('T1', $t1, 'COMMIT');
    $do('T2', $t2, $write);
    $do('T2', $t2, 'ROLLBACK');
    return [$log, 'Two shared locks can exist together, so both transactions read. A write needs an exclusive lock and is blocked until the other shared lock is released.'];
}

function lab_deadlock(): array
{
    [$a, $b] = lab_sections();
    $c = ['T1' => db_connect('ADMIN'), 'T2' => db_connect('ADMIN')]; $log = [];
    $upA = "UPDATE smap_site_a.section SET seat_limit = seat_limit + 1 WHERE section_id = $a";
    $upB = "UPDATE smap_site_b.section SET seat_limit = seat_limit + 1 WHERE section_id = $b";
    foreach ([['T1', 'START TRANSACTION'], ['T2', 'START TRANSACTION'], ['T1', $upA], ['T2', $upB]] as [$s, $q]) {
        $log[] = [$s, $q, lab_run($c[$s], $q)];
    }
    $c['T1']->query($upB, MYSQLI_ASYNC);
    $log[] = ['T1', $upB, 'WAITING for T2'];
    usleep(300000);
    $c['T2']->query($upA, MYSQLI_ASYNC);
    $log[] = ['T2', $upA, 'WAITING for T1, the circle is closed'];
    $victim = null;
    foreach (lab_reap($c) as $s => $res) {
        $log[] = [$s, '(result of the waiting statement)', $res];
        if (str_starts_with($res, 'DEADLOCK')) { $victim = $s; }
    }
    if ($victim) {
        $win = $victim === 'T1' ? 'T2' : 'T1';
        $log[] = [$win, 'ROLLBACK  -- the survivor could commit here; rolled back to keep the sample data', lab_run($c[$win], 'ROLLBACK')];
        $log[] = [$victim, 'START TRANSACTION  -- recovery: run the victim again', lab_run($c[$victim], 'START TRANSACTION')];
        foreach ([$upA, $upB] as $q) { $log[] = [$victim, $q, lab_run($c[$victim], $q)]; }
        $log[] = [$victim, 'ROLLBACK  -- keep the sample data unchanged', lab_run($c[$victim], 'ROLLBACK')];
    }
    return [$log, 'T1 holds Site A and wants Site B. T2 holds Site B and wants Site A. InnoDB finds the circle, rolls back one victim and lets the other continue. The victim succeeds when it is run again.'];
}

/** Wait for asynchronous statements on several connections. Returns [name => result text]. */
function lab_reap(array $conns): array
{
    $out = []; $until = microtime(true) + 20;
    while (count($out) < count($conns) && microtime(true) < $until) {
        $r = $e = $x = array_values(array_diff_key($conns, $out));
        if (mysqli_poll($r, $e, $x, 0, 200000) < 1) { continue; }
        foreach ($r as $link) {
            $s = array_search($link, $conns, true);
            try {
                $link->reap_async_query();
                $out[$s] = 'OK, got the lock';
                while ($link->more_results()) { $link->next_result(); }
            } catch (mysqli_sql_exception $ex) {
                $out[$s] = lab_error($ex);
            }
        }
    }
    return $out;
}

function lab_isolation(): array
{
    [$a] = lab_sections(); $log = [];
    $old = (int)row("SELECT seat_limit AS n FROM smap_site_a.section WHERE section_id = $a")['n'];
    $read = "SELECT seat_limit FROM smap_site_a.section WHERE section_id = $a";
    $write = 'UPDATE smap_site_a.section SET seat_limit = ' . ($old + 5) . " WHERE section_id = $a";
    foreach (['READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE'] as $level) {
        $t1 = db_connect('ADMIN'); $t2 = db_connect('ADMIN');
        $log[] = ['', $level, ''];
        $do = function (string $s, mysqli $c, string $q) use (&$log) { $log[] = [$s, $q, lab_run($c, $q)]; };
        $t2->query('SET SESSION innodb_lock_wait_timeout = 1');
        $do('T1', $t1, "SET SESSION TRANSACTION ISOLATION LEVEL $level");
        $do('T1', $t1, 'START TRANSACTION');
        $do('T1', $t1, $read);
        $do('T2', $t2, 'START TRANSACTION');
        $do('T2', $t2, $write);
        $do('T1', $t1, $read);
        $do('T2', $t2, 'COMMIT');
        $do('T1', $t1, $read);
        $do('T1', $t1, 'COMMIT');
        db()->query("UPDATE smap_site_a.section SET seat_limit = $old WHERE section_id = $a");   // restore
        $t1->close(); $t2->close();
    }
    return [$log, "The limit starts at $old and T2 changes it to " . ($old + 5) . '. READ UNCOMMITTED sees the change before commit (dirty read). READ COMMITTED sees it after commit (non-repeatable read). REPEATABLE READ always sees the first value. SERIALIZABLE makes T2 wait.'];
}

function lab_race(): array
{
    $tid = term()['term_id']; $slots = slots_by_section(); $log = []; $pick = []; $used = [];
    $o = row("SELECT * FROM v_offered WHERE term_id = ? AND course_code = 'UQI11202' ORDER BY section_no LIMIT 1", [$tid]);
    $id = $o['section_id'];
    foreach (rows('SELECT matric_no, section_id FROM v_registration WHERE term_id = ?', [$tid]) as $r) { $used[$r['matric_no']][] = $r['section_id']; }
    $free = rows("SELECT matric_no, site_code FROM v_student WHERE student_status = 'ACTIVE' AND fn_credits(matric_no, ?) <= 18
                  AND matric_no NOT IN (SELECT matric_no FROM v_registration WHERE term_id = ? AND course_code = 'UQI11202') ORDER BY RAND()", [$tid, $tid]);
    foreach ($free as $s) {
        foreach ($used[$s['matric_no']] ?? [] as $x) { if (slots_clash($slots[$x] ?? [], $slots[$id])) { continue 2; } }
        $pick[$s['matric_no']] = $s['site_code'];
        if (count($pick) === 8) { break; }
    }
    if (count($pick) < 3 || !term()['can_add']) { return [[['', 'NOT STARTED', '']], 'Open the registration period first (Registration Period page).']; }

    call_out('sp_set_seat_limit', [$id, $o['seat_taken'] + 2]);
    $log[] = ['', "{$o['course_code']} section {$o['section_no']}: 2 seats left, " . count($pick) . ' students click at the same moment', ''];
    $c = []; $won = [];
    foreach ($pick as $m => $_) { $c[$m] = db_connect('ADMIN'); }
    foreach ($c as $m => $db) { $db->query("CALL sp_register_course('$m', $id, @ok, @msg)", MYSQLI_ASYNC); }
    $state = lab_reap($c);
    foreach ($c as $m => $db) {
        $r = str_starts_with($state[$m] ?? '', 'OK') ? $db->query('SELECT @ok AS ok, @msg AS msg')->fetch_assoc() : ['ok' => 0, 'msg' => $state[$m] ?? 'no answer'];
        if ($r['ok']) { $won[] = $m; }
        $log[] = ["$m (Site {$pick[$m]})", 'CALL sp_register_course', ($r['ok'] ? 'SUCCESS: ' : 'REFUSED: ') . $r['msg']];
    }
    $now = row('SELECT seat_taken, seat_limit FROM v_section WHERE section_id = ?', [$id]);
    $real = row('SELECT COUNT(*) AS n FROM v_registration WHERE section_id = ?', [$id])['n'];
    $log[] = ['', "Seat counter {$now['seat_taken']} of {$now['seat_limit']}, registration rows in all sites $real", ''];
    foreach ($won as $m) { call_out('sp_drop_course', [$m, $tid, $o['course_code']]); }
    call_out('sp_set_seat_limit', [$id, $o['seat_limit']]);
    return [$log, count($won) . ' students got a seat and nobody was overbooked, because the seat row is locked during the prepare phase. The test registrations were removed and the seat limit was restored.'];
}
