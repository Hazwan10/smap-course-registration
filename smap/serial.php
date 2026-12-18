<?php
require __DIR__ . '/app/layout.php'; need_role('ADMIN');
if (posted()) {
    if ($_POST['do'] === 'delete') { rows('DELETE FROM schedule WHERE schedule_id = ? AND schedule_id > 5', [(int)$_POST['id']]); go('serial.php'); }
    $pat = '/([RW])\s*([1-4])\s*\(\s*([A-Z])\s*\)/i';
    preg_match_all($pat, $_POST['ops'] ?? '', $x, PREG_SET_ORDER);
    $left = trim(preg_replace($pat, '', $_POST['ops'] ?? ''), " \t\r\n;,");
    if (count($x) < 2 || count($x) > 30 || $left !== '') { flash('Write 2 to 30 operations like R1(X) W2(X), with transactions 1 to 4.', false); go('serial.php'); }
    rows('INSERT INTO schedule (title) VALUES (?)', ['My schedule ' . date('H:i:s')]); $id = db()->insert_id;
    foreach ($x as $i => $o) { rows('INSERT INTO schedule_op VALUES (?,?,?,?,?)', [$id, $i + 1, (int)$o[2], strtoupper($o[1]), strtoupper($o[3])]); }
    go("serial.php?s=$id");
}
$all = rows('SELECT * FROM schedule ORDER BY schedule_id'); $id = (int)($_GET['s'] ?? 1);
$cur = current(array_filter($all, fn($s) => $s['schedule_id'] == $id)) ?: $all[0]; $id = $cur['schedule_id'];
$ops = rows('SELECT * FROM schedule_op WHERE schedule_id = ? ORDER BY step', [$id]);
$edge = rows('SELECT from_txn, to_txn, why FROM v_conflict_edge WHERE schedule_id = ?', [$id]);
$r = call_out('sp_test_serializability', [$id], ['c', 'co', 'v', 'vo']);
$tx = array_values(array_unique(array_column($ops, 'txn'))); sort($tx); $pos = [];
foreach ($tx as $i => $n) { $a = -M_PI / 2 + 2 * M_PI * $i / count($tx); $pos[$n] = [150 + 90 * cos($a), 125 + 85 * sin($a)]; }
page_top('Serializability Test', 'conflict and view serializability'); ?>
<div class="tabs"><?php foreach ($all as $s): ?><a class="<?= $s['schedule_id'] == $id ? 'on' : '' ?>" href="?s=<?= $s['schedule_id'] ?>"><?= h(trim(strtok($s['title'], '-'))) ?></a><?php endforeach ?></div>
<section class="panel"><h2><?= h($cur['title']) ?></h2><p><?= h($cur['story']) ?></p><p><code><?= h(implode('  ', array_map(fn($o) => "{$o['action']}{$o['txn']}({$o['item']})", $ops))) ?></code></p>
<div class="cols"><div><h3>Schedule</h3><table class="navy"><thead><tr><th>STEP</th><?php foreach ($tx as $n): ?><th>T<?= $n ?></th><?php endforeach ?></tr></thead><tbody><?php foreach ($ops as $o): ?><tr><td><?= $o['step'] ?></td><?php foreach ($tx as $n): ?><td><?= $n == $o['txn'] ? ($o['action'] === 'R' ? 'READ ' : 'WRITE ') . h($o['item']) : '' ?></td><?php endforeach ?></tr><?php endforeach ?></tbody></table></div>
<div><h3>Precedence graph</h3><svg class="graph" viewBox="0 0 300 250" role="img" aria-label="Precedence graph"><defs><marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0 10 5 0 10z" fill="#b5382a"/></marker></defs>
<?php foreach ($edge as $e): [$x1, $y1] = $pos[$e['from_txn']]; [$x2, $y2] = $pos[$e['to_txn']]; $d = hypot($x2 - $x1, $y2 - $y1); $ux = ($x2 - $x1) / $d; $uy = ($y2 - $y1) / $d; $ox = -$uy * 9; $oy = $ux * 9; ?><line x1="<?= round($x1 + $ux * 22 + $ox) ?>" y1="<?= round($y1 + $uy * 22 + $oy) ?>" x2="<?= round($x2 - $ux * 22 + $ox) ?>" y2="<?= round($y2 - $uy * 22 + $oy) ?>" stroke="#b5382a" stroke-width="2" marker-end="url(#ar)"/><?php endforeach;
foreach ($pos as $n => [$x, $y]): ?><circle cx="<?= round($x) ?>" cy="<?= round($y) ?>" r="21" fill="#000080"/><text x="<?= round($x) ?>" y="<?= round($y) + 5 ?>" fill="#fff" text-anchor="middle" font-weight="700">T<?= $n ?></text><?php endforeach ?></svg></div>
<div><h3>Result</h3><table><tr><td><b>Conflict serializable</b></td><td><span class="badge <?= $r['c'] ? 'ok' : '' ?>"><?= $r['c'] ? 'YES' : 'NO' ?></span> <?= $r['c'] ? 'No cycle. Equivalent to ' . h($r['co']) : 'The graph has a cycle' ?></td></tr><tr><td><b>View serializable</b></td><td><span class="badge <?= $r['v'] ? 'ok' : '' ?>"><?= $r['v'] ? 'YES' : 'NO' ?></span> <?= $r['v'] ? 'Same reads and final writes as ' . h($r['vo']) : 'No serial order gives the same reads and final writes' ?></td></tr></table></div></div>
<h3>Conflicting operations</h3><?php table(array_map(fn($e) => ['Edge' => "T{$e['from_txn']} -> T{$e['to_txn']}", 'Because' => $e['why']], $edge), 'No conflicts.') ?>
<?php if ($id > 5): ?><form method="post"><?= csrf() ?><input type="hidden" name="id" value="<?= $id ?>"><p><button class="btn" name="do" value="delete">Delete this schedule</button></p></form><?php endif ?></section>
<form method="post" class="panel row"><?= csrf() ?><label>Test your own schedule<input name="ops" size="50" maxlength="400" placeholder="R1(X) R2(X) W1(X) W2(X)" required></label><button class="btn g" name="do" value="add">Analyse</button></form><?php page_end();
