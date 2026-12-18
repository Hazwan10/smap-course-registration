<?php
require_once __DIR__ . '/core.php';

function icon(string $n): string
{
    $p = [
        'gauge' => '<path d="M3 18a9 9 0 1 1 18 0M12 18l4-7"/>',
        'user' => '<circle cx="12" cy="7" r="4"/><path d="M4 21c0-5 4-7 8-7s8 2 8 7"/>',
        'case' => '<rect x="3" y="7" width="18" height="13" rx="1"/><path d="M8 7V4h8v3M3 13h18"/>',
        'chart' => '<path d="M4 20V4M4 20h17M8 17v-5M12 17V8M16 17v-7M20 17V6"/>',
        'cap' => '<path d="M2 9l10-5 10 5-10 5zM6 11v5c3 3 9 3 12 0v-5M22 9v6"/>',
        'bank' => '<path d="M3 9l9-6 9 6zM5 9v9M10 9v9M14 9v9M19 9v9M3 20h18"/>',
        'data' => '<ellipse cx="12" cy="5" rx="8" ry="3"/><path d="M4 5v14c0 4 16 4 16 0V5M4 12c0 4 16 4 16 0"/>',
        'lock' => '<rect x="5" y="11" width="14" height="10" rx="1"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
        'sync' => '<path d="M4 8h15l-4-4M20 16H5l4 4"/>',
        'list' => '<path d="M8 6h13M8 12h13M8 18h13M3 6h1M3 12h1M3 18h1"/>',
        'menu' => '<path d="M3 6h18M3 12h18M3 18h18"/>',
        'search' => '<circle cx="10" cy="10" r="6"/><path d="M15 15l6 6"/>',
        'plus' => '<path d="M12 4v16M4 12h16"/>', 'x' => '<path d="M5 5l14 14M19 5L5 19"/>',
        'print' => '<path d="M7 9V3h10v6M7 17H4v-8h16v8h-3M7 14h10v7H7z"/>',
        'cubes' => '<path d="M12 2l5 3v5l-5 3-5-3V5zM7 12l5 3v5l-5 3-5-3v-5zM17 12l5 3v5l-5 3-5-3v-5z"/>',
        'save' => '<path d="M4 3h13l4 4v14H4zM8 3v6h8V3M8 21v-7h9v7"/>',
        'cal' => '<rect x="3" y="5" width="18" height="16" rx="1"/><path d="M3 10h18M8 2v5M16 2v5"/>',
        'doc' => '<path d="M5 2h10l5 5v15H5zM15 2v5h5M9 12h7M9 16h7"/>',
    ][$n];
    return "<svg class=\"ic\" viewBox=\"0 0 24 24\" aria-hidden=\"true\">$p</svg>";
}

function logo(string $cls = ''): string
{
    return "<span class=\"logo $cls\"><svg viewBox=\"0 0 60 34\" aria-hidden=\"true\"><path d=\"M2 12 32 1l27 9-29 12z\"/><path d=\"M16 18v8c8 6 20 5 28-2v-9l-14 6z\"/><path d=\"M7 13v13\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"/></svg>"
        . '<b>SMAP</b><i>Online</i><small>Sistem Maklumat Akademik Pelajar</small></span>';
}

function menu(): array
{
    $student = [
        ['Dashboard', 'gauge', 'dashboard.php'],
        ['Biodata', 'user', ['address.php' => 'Current Address']],
        ['Registration', 'case', ['courses.php' => 'Course Registration', 'timetable.php' => 'Class Timetable',
            'prerequisite.php' => 'Pre-Requisite', 'slip.php' => 'Registration Slip']],
        ['Help', 'doc', 'manual.php'],
    ];
    $staff = [
        ['Dashboard', 'gauge', 'dashboard.php'],
        ['Registration', 'case', ['sections.php' => 'Sections Offered', 'period.php' => 'Registration Period']],
        ['Decision Making', 'chart', ['queries.php' => 'Management Queries', 'reports.php' => 'Reports']],
    ];
    $admin = [['Distributed Database', 'data', ['sites.php' => 'Fragments & Replicas', 'tpc.php' => 'Two-Phase Commit',
        'locks.php' => 'Locks & Concurrency', 'serial.php' => 'Serializability Test']]];
    return match (user()['role']) { 'STUDENT' => $student, 'STAFF' => $staff, 'ADMIN' => array_merge($staff, $admin) };
}

function page_top(string $title, string $sub = ''): void
{
    $u = user();
    $here = basename($_SERVER['SCRIPT_NAME']);
    $tag = ['STUDENT' => '(UG) MAIN NAVIGATION', 'STAFF' => 'STAFF NAVIGATION', 'ADMIN' => 'ADMIN NAVIGATION'][$u['role']];
    ?><!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?> - SMAPOnline (Student Project)</title><link rel="stylesheet" href="assets/style.css"></head>
<body>
<header class="top">
  <a class="brand" href="dashboard.php"><?= logo() ?></a>
  <button class="tbtn" id="burger" aria-label="Show or hide menu"><?= icon('menu') ?></button>
  <?php if ($u['role'] === 'STUDENT'): ?>
  <form class="tsearch" action="courses.php"><input name="q" placeholder="Search course..." aria-label="Search course" value="<?= h($_GET['q'] ?? '') ?>"><button aria-label="Search"><?= icon('search') ?></button></form>
  <?php endif ?>
  <details class="umenu"><summary><span class="ava"><?= h($u['name'][0]) ?></span><span class="uname"><?= h($u['username']) ?></span></summary>
    <div class="ucard"><div class="uhead"><span class="ava big"><?= h($u['name'][0]) ?></span><p><?= h($u['name']) ?></p><p><?= h($u['username']) ?></p></div>
      <div class="ufoot"><a class="btn" href="password.php">Change Password</a><a class="btn" href="logout.php">Sign Out</a></div></div></details>
</header>
<aside class="side">
  <div class="me"><span class="ava"><?= h($u['name'][0]) ?></span><div><b><?= h($u['name']) ?></b><small><i class="dot"></i> Active</small></div></div>
  <p class="nhead"><?= $tag ?></p>
  <nav><?php foreach (menu() as [$label, $ic, $to]):
    if (is_string($to)): ?><a class="nitem <?= $to === $here ? 'on' : '' ?>" href="<?= $to ?>"><?= icon($ic) ?><?= h($label) ?></a><?php
    else: ?><details <?= isset($to[$here]) || $label === 'Registration' ? 'open' : '' ?>><summary class="nitem"><?= icon($ic) ?><?= h($label) ?><span class="chev"></span></summary>
      <?php foreach ($to as $f => $l): ?><a class="nsub <?= $f === $here ? 'on' : '' ?>" href="<?= $f ?>"><?= h($l) ?></a><?php endforeach ?></details><?php
    endif; endforeach ?></nav>
</aside>
<main>
  <h1><?= h($title) ?><?php if ($sub): ?><small>| <?= h($sub) ?></small><?php endif ?></h1>
  <?php foreach ($_SESSION['flash'] ?? [] as [$m, $ok]): ?><div class="alert <?= $ok ? 'good' : 'bad' ?>" role="status"><?= h($m) ?></div><?php endforeach;
    unset($_SESSION['flash']);
}

function page_end(): void
{
    ?></main>
<footer>BIW33103 Distributed Database project, Semester I 2026/2027. Sample data only. This is not the official SMAP website.</footer>
<script src="assets/app.js"></script></body></html><?php
}

function message(string $text): void
{
    echo '<div class="callout"><b>Message</b><p>' . h($text) . '</p></div>';
}

/** Plain result table. Column names come from the query. */
function table(array $rows, string $empty = 'No records found.', string $cls = 'navy'): void
{
    if (!$rows) { echo '<p class="muted">' . h($empty) . '</p>'; return; }
    echo "<div class=\"scroll\"><table class=\"$cls\"><thead><tr>";
    foreach (array_keys($rows[0]) as $k) { echo '<th>' . h(strtoupper(str_replace('_', ' ', $k))) . '</th>'; }
    echo '</tr></thead><tbody>';
    foreach ($rows as $r) { echo '<tr>' . implode('', array_map(fn($v) => '<td>' . h($v ?? '-') . '</td>', $r)) . '</tr>'; }
    echo '</tbody></table></div>';
}

/** The three coloured credit boxes plus the Pre-Requisite and Slip buttons. */
function credit_boxes(array $t, int $now): void
{
    ?><div class="boxes"><div class="box orange"><b><?= $t['min_credit'] ?></b>Minimum Credits</div>
      <div class="box red"><b><?= $t['max_credit'] ?></b>Maximum Credits</div>
      <div class="box aqua"><b><?= $now ?></b>Credits Registered</div>
      <div class="tools"><a class="tool" href="prerequisite.php"><?= icon('cubes') ?>Pre-Requisite</a><a class="tool" href="slip.php"><?= icon('print') ?>Slip</a></div></div><?php
}
