<?php
// Shared helpers: database access, session, security and formatting.
mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
date_default_timezone_set('Asia/Kuala_Lumpur');
session_name('smap_project');
session_set_cookie_params(['httponly' => true, 'samesite' => 'Lax']);
session_start();

const DB_ROLES = ['STUDENT' => 'smap_student', 'STAFF' => 'smap_staff', 'ADMIN' => 'smap_dba'];

/** Open a new connection. With a role, the connection only gets that role's privileges. */
function db_connect(?string $role = null): mysqli
{
    $c = require __DIR__ . '/config.php';
    $db = new mysqli($c['host'], $c['user'], $c['pass'], 'smap_global', $c['port']);
    $db->set_charset('utf8mb4');
    $db->query("SET collation_connection = 'utf8mb4_unicode_ci'");
    // Only lock the rows we touch. The default level also locks gaps, which caused deadlocks when many students register together.
    $db->query('SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED');
    if ($role !== null) {
        $db->query('SET ROLE ' . DB_ROLES[$role]);
    }
    return $db;
}

function db(): mysqli
{
    static $db = null;
    if ($db === null) {
        try {
            $db = db_connect($_SESSION['user']['role'] ?? null);
        } catch (mysqli_sql_exception $e) {
            http_response_code(503);
            exit('<h2>Cannot connect to the database</h2><p>Start MySQL in XAMPP, import <b>database/smap_all.sql</b>, and check <b>app/config.php</b>.</p><pre>'
                . h($e->getMessage()) . '</pre>');
        }
    }
    return $db;
}

/** Run a query with parameters and return all rows. */
function rows(string $sql, array $args = [], ?mysqli $db = null): array
{
    $db = $db ?? db();
    $st = $db->prepare($sql);
    $st->execute($args);
    $res = $st->get_result();
    $out = $res ? $res->fetch_all(MYSQLI_ASSOC) : [];
    while ($st->more_results() && $st->next_result()) {
        if ($r = $st->get_result()) { $r->free(); }
    }
    $st->close();
    return $out;
}

function row(string $sql, array $args = [], ?mysqli $db = null): ?array
{
    return rows($sql, $args, $db)[0] ?? null;
}

/** CALL a procedure that has OUT parameters. Returns the OUT values by name. */
function call_out(string $proc, array $in, array $out = ['ok', 'msg'], ?mysqli $db = null): array
{
    $db = $db ?? db();
    $marks = array_merge(array_fill(0, count($in), '?'), array_map(fn($o) => "@$o", $out));
    $st = $db->prepare("CALL $proc(" . implode(',', $marks) . ')');
    try {
        $st->execute($in);
    } catch (mysqli_sql_exception $e) {      // for example a value that is too long or not a valid date
        error_log("$proc: " . $e->getMessage());
        return ['ok' => 0, 'msg' => 'The value you entered is not valid.'] + array_fill_keys($out, null);
    }
    while ($st->more_results() && $st->next_result()) { /* drain */ }
    $st->close();
    return $db->query('SELECT ' . implode(',', array_map(fn($o) => "@$o AS $o", $out)))->fetch_assoc();
}

function h($v): string { return htmlspecialchars((string)$v, ENT_QUOTES, 'UTF-8'); }
function go(string $url): never { header("Location: $url"); exit; }
function flash(string $msg, bool $ok = true): void { $_SESSION['flash'][] = [$msg, $ok]; }
function user(): array { return $_SESSION['user'] ?? []; }
function dt(?string $v): string { return $v ? date('d/m/Y h:i:s A', strtotime($v)) : '-'; }

function need_role(string ...$roles): void
{
    if (!user()) { go('login.php'); }
    if (!in_array(user()['role'], $roles, true)) {
        http_response_code(403);
        exit('403 - your account cannot open this page. <a href="dashboard.php">Back</a>');
    }
}

function csrf(): string
{
    $_SESSION['csrf'] ??= bin2hex(random_bytes(16));
    return '<input type="hidden" name="csrf" value="' . $_SESSION['csrf'] . '">';
}

/** True on a valid form post; stops a forged one. */
function posted(): bool
{
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') { return false; }
    if (!hash_equals($_SESSION['csrf'] ?? '', (string)($_POST['csrf'] ?? ''))) {
        http_response_code(400);
        exit('Form expired. Go back, refresh the page and try again.');
    }
    return true;
}

/** Current semester plus three flags that say which windows are open. */
function term(): array
{
    static $t = null;
    if ($t === null) {
        $t = row('SELECT *, NOW() BETWEEN reg_start AND reg_end AS reg_open, NOW() BETWEEN adddrop_start AND adddrop_end AS add_open,
                         NOW() BETWEEN change_start AND change_end AS change_open FROM v_term ORDER BY term_id DESC LIMIT 1');
        $t['can_add'] = $t['reg_open'] || $t['add_open'];
    }
    return $t;
}

const DAYS = [1 => 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];

/** Weekly slots grouped by section: [section_id => [[day_no, start_time, end_time, room], ...]] */
function slots_by_section(): array
{
    $out = [];
    foreach (rows('SELECT section_id, day_no, start_time, end_time, room FROM v_class_slot ORDER BY day_no, start_time') as $s) {
        $out[$s['section_id']][] = $s;
    }
    return $out;
}

function slot_text(array $slots): string
{
    return implode(', ', array_map(fn($s) => substr(DAYS[$s['day_no']], 0, 3) . ' ' . substr($s['start_time'], 0, 5) . '-' . substr($s['end_time'], 0, 5), $slots));
}

function slots_clash(array $a, array $b): bool
{
    foreach ($a as $x) {
        foreach ($b as $y) {
            if ($x['day_no'] == $y['day_no'] && $x['start_time'] < $y['end_time'] && $y['start_time'] < $x['end_time']) { return true; }
        }
    }
    return false;
}
