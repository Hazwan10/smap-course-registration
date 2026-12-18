<?php
require __DIR__ . '/app/layout.php'; need_role('ADMIN'); $tid = term()['term_id'];
const STU = 'AN250101', CRS = 'UHB33103';      // student at Site C, course at Site A
$sc = ['NONE' => ['Commit', 'Both sites vote YES, so both commit.'], 'VOTE_NO' => ['Abort', 'One site votes NO, so both sites discard the work.'],
 'CRASH_BEFORE_DECISION' => ['Coordinator crash before decision', 'Sites stay in doubt. Recovery finds no decision and aborts.'],
 'CRASH_AFTER_DECISION' => ['Coordinator crash after decision', 'GLOBAL COMMIT is in the log. Recovery finishes the commit.'],
 'PARTICIPANT_CRASH' => ['Site crash during commit', 'Site A commits, Site C is down. Recovery redoes the commit at Site C.']];
$mine = fn() => row('SELECT section_id FROM v_registration WHERE matric_no = ? AND term_id = ? AND course_code = ?', [STU, $tid, CRS]);
$doubt = fn() => rows("SELECT gtid, state FROM tpc_transaction WHERE state IN ('PREPARING','COMMITTING','ABORTING')");
if (posted()) {
    if ($_POST['do'] === 'recover') { $n = call_out('sp_2pc_recover', [], ['n'])['n']; flash("Recovery finished $n transaction(s)."); go('tpc.php?g=' . urlencode($_POST['g'] ?? '')); }
    $fail = isset($sc[$_POST['do']]) ? $_POST['do'] : 'NONE';
    if ($doubt()) { flash('Run recovery first. A transaction is still in doubt.', false); go('tpc.php'); }
    if ($old = $mine()) { call_out('sp_2pc_execute', ['DROP', STU, $tid, CRS, null, $old['section_id'], 'NONE'], ['g', 'd', 'r']); }   // reset the demo
    $sec = row('SELECT section_id FROM v_section WHERE course_code = ? AND term_id = ? AND seat_taken < seat_limit ORDER BY section_id LIMIT 1', [CRS, $tid]);
    if (!$sec) { flash('All sections of ' . CRS . ' are full. Raise a seat limit first.', false); go('tpc.php'); }
    $r = call_out('sp_2pc_execute', ['ADD', STU, $tid, CRS, $sec['section_id'], null, $fail], ['g', 'd', 'r']);
    flash("{$sc[$fail][0]}: {$r['d']} ({$r['r']})", $r['d'] === 'COMMITTED'); go('tpc.php?g=' . urlencode($r['g']));
}
$last = rows('SELECT gtid, kind, matric_no, course_code, state, reason, started_at FROM tpc_transaction ORDER BY started_at DESC LIMIT 12');
$g = ($_GET['g'] ?? '') ?: ($last[0]['gtid'] ?? ''); $bad = $doubt();
page_top('Two-Phase Commit', 'coordinator smap_global, participants Site A, B, C');
message('Every add, change and drop made by a student uses this protocol. The test below registers student ' . STU . ' (Site C) into ' . CRS . ' (Site A), so two sites must agree.'); ?>
<section class="panel"><h2>Run a scenario</h2><form method="post" class="cols"><?= csrf() ?><?php foreach ($sc as $k => $v): ?><div><button class="btn <?= $k === 'NONE' ? 'g' : ($k === 'VOTE_NO' ? 'r' : 'b') ?>" name="do" value="<?= $k ?>" <?= $bad ? 'disabled' : '' ?>><?= h($v[0]) ?></button><p class="small"><?= h($v[1]) ?></p></div><?php endforeach ?></form>
<?php if ($bad): ?><form method="post" class="alert bad"><?= csrf() ?><input type="hidden" name="g" value="<?= h($bad[0]['gtid']) ?>"><?= count($bad) ?> transaction(s) in doubt (<?= h($bad[0]['state']) ?>). <button class="btn g" name="do" value="recover">Run recovery</button></form><?php endif ?></section>
<?php if ($g): ?><section class="panel green"><h2 class="green">Log of <?= h($g) ?></h2><?php table(rows('SELECT logged_at AS Time, node AS Node, phase AS Phase, message AS Message FROM tpc_log WHERE gtid = ? ORDER BY log_id', [$g]), 'No log.', 'greent') ?>
<div class="cols"><div><h3>Participants</h3><?php table(rows('SELECT site_code AS Site, vote AS Vote, state AS State FROM tpc_participant WHERE gtid = ?', [$g]), 'None.', 'greent') ?></div><div><h3>Promised work still waiting (prepared_op)</h3><?php table(rows('SELECT site_code AS Site, op_type AS Operation, section_id AS Section, matric_no AS Matric FROM v_prepared_op WHERE gtid = ?', [$g]), 'None. Nothing is in doubt.', 'greent') ?></div>
<div><h3>Data now</h3><p>Registration row of <?= STU ?> at Site C: <b><?= ($x = $mine()) ? 'YES, section ' . $x['section_id'] : 'NO' ?></b></p></div></div></section><?php endif ?>
<section class="panel"><h2>Latest transactions</h2><div class="scroll"><table class="navy"><thead><tr><th>GTID</th><th>KIND</th><th>MATRIC</th><th>COURSE</th><th>STATE</th><th>REASON</th><th>STARTED</th></tr></thead><tbody><?php foreach ($last as $l): ?><tr><td><a href="?g=<?= h($l['gtid']) ?>"><?= h($l['gtid']) ?></a></td><td><?= h($l['kind']) ?></td><td><?= h($l['matric_no']) ?></td><td><?= h($l['course_code']) ?></td><td><?= h($l['state']) ?></td><td><?= h($l['reason']) ?></td><td><?= h($l['started_at']) ?></td></tr><?php endforeach ?></tbody></table></div></section><?php page_end();
