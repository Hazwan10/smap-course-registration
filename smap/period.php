<?php
require __DIR__ . '/app/layout.php'; need_role('STAFF', 'ADMIN'); $t = term();
$k = ['reg_start' => 'Registration start', 'reg_end' => 'Registration end', 'adddrop_start' => 'Insert/delete start', 'adddrop_end' => 'Insert/delete end', 'change_start' => 'Change section start', 'change_end' => 'Change section end'];
$official = ['2026-09-09 14:00:00', '2026-09-13 23:59:00', '2026-09-21 00:00:00', '2026-09-25 23:59:00', '2026-09-21 00:00:00', '2026-10-02 23:59:00'];
if (posted()) {
    $end = date('Y-m-d 23:59:00', strtotime('+30 days'));
    $v = match ($_POST['do']) {
        'official' => $official,
        'open' => [$official[0], $official[1], $official[2], $end, $official[4], $end],
        default => array_map(fn($x) => date('Y-m-d H:i:s', strtotime($_POST[$x] ?? '') ?: 0), array_keys($k)),
    };
    $r = call_out('sp_set_period', [$t['term_id'], ...$v]); flash($r['msg'], (bool)$r['ok']); go('period.php');
}
page_top('Registration Period', 'session ' . $t['session_code'] . ' semester ' . $t['semester']);
message('Dates are saved at Site A and copied to Sites B and C by the replication triggers. Students see the change immediately.'); ?>
<form method="post" class="panel"><?= csrf() ?><?php foreach ($k as $n => $l): ?><div class="fr"><label for="<?= $n ?>"><?= $l ?></label><input id="<?= $n ?>" type="datetime-local" name="<?= $n ?>" required value="<?= date('Y-m-d\TH:i', strtotime($t[$n])) ?>"></div><?php endforeach ?>
<p><button class="btn g" name="do" value="save">Save dates</button> <button class="btn b" name="do" value="open">Open for 30 days</button> <button class="btn r" name="do" value="official">Use official dates (closed)</button></p></form><?php page_end();
