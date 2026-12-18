<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT'); $t = term();
$reg = rows('SELECT * FROM v_reg_detail WHERE matric_no = ? AND term_id = ?', [user()['matric'], $t['term_id']]);
$slots = slots_by_section(); $grid = [];
foreach ($reg as $r) { foreach ($slots[$r['section_id']] ?? [] as $x) { $grid[$x['day_no']][(int)$x['start_time']] = [(int)$x['end_time'] - (int)$x['start_time'], $r, $x['room']]; } }
page_top('Class Timetable', 'session ' . $t['session_code'] . ' semester ' . $t['semester']); ?>
<section class="panel"><div class="scroll"><table class="navy tt"><thead><tr><th>DAY</th><?php for ($x = 8; $x < 18; $x++): ?><th><?= sprintf('%02d:00 - %02d:00', $x, $x + 1) ?></th><?php endfor ?></tr></thead><tbody>
<?php for ($d = 1; $d <= max(5, ...array_keys($grid + [1 => 0])); $d++): ?><tr><td><b><?= DAYS[$d] ?></b></td><?php for ($x = 8; $x < 18; $x++): if (isset($grid[$d][$x])): [$len, $r, $room] = $grid[$d][$x]; ?><td class="slot" colspan="<?= $len ?>"><b><?= h($r['course_code']) ?></b> (S<?= $r['section_no'] ?>)<br><?= h($r['course_name']) ?><br><?= h($room) ?></td><?php $x += $len - 1; else: ?><td></td><?php endif; endfor ?></tr><?php endfor ?></tbody></table></div>
<p class="noprint"><button class="btn" onclick="print()">Print</button></p></section><?php page_end();