<?php
require __DIR__ . '/app/layout.php'; require __DIR__ . '/app/lab.php'; need_role('ADMIN');
$tests = ['race' => ['Last-seat race', 'High concurrency: 8 students, 2 seats'], 'exclusive' => ['Exclusive lock', 'SELECT ... FOR UPDATE'], 'shared' => ['Shared lock', 'LOCK IN SHARE MODE'],
          'deadlock' => ['Deadlock and recovery', 'Circular wait between Site A and Site B'], 'isolation' => ['Isolation levels', 'All four levels compared']];
$out = null; $sel = '';
if (posted() && isset($tests[$_POST['do'] ?? ''])) { $sel = $_POST['do']; $out = ("lab_$sel")(); }
page_top('Locks & Concurrency', 'live tests with separate database connections'); ?>
<section class="panel"><h2>Choose a test</h2><form method="post" class="cols"><?= csrf() ?><?php foreach ($tests as $k => $v): ?><div><button class="btn <?= $k === $sel ? 'g' : 'b' ?>" name="do" value="<?= $k ?>"><?= h($v[0]) ?></button><p class="small"><?= h($v[1]) ?></p></div><?php endforeach ?></form></section>
<?php if ($out): ?><section class="panel green"><h2 class="green"><?= h($tests[$sel][0]) ?></h2><div class="scroll"><table class="greent"><thead><tr><th>STEP</th><th>SESSION</th><th>STATEMENT</th><th>RESULT</th></tr></thead><tbody>
<?php $n = 0; foreach ($out[0] as [$s, $q, $res]): if ($s === ''): ?><tr class="sub"><td colspan="4"><?= h($q) ?></td></tr><?php else:
  $cls = preg_match('/^(BLOCKED|DEADLOCK|REFUSED|ERROR)/', $res) ? '' : (str_starts_with($res, 'WAIT') ? 'warn' : 'ok'); $len = strcspn($res, ' ,:'); ?>
<tr><td><?= ++$n ?></td><td class="<?= $s === 'T1' ? 'ses1' : ($s === 'T2' ? 'ses2' : '') ?>"><b><?= h($s) ?></b></td><td><code><?= h($q) ?></code></td><td><span class="badge <?= $cls ?>"><?= h(substr($res, 0, $len)) ?></span> <?= h(ltrim(substr($res, $len), ' ,:')) ?></td></tr><?php endif; endforeach ?></tbody></table></div><p><b>Explanation:</b> <?= h($out[1]) ?></p></section><?php endif; page_end();
