<?php
require __DIR__ . '/app/layout.php'; need_role('STAFF', 'ADMIN');
$q = [
 'q1_programme_performance' => ['Programme performance', 'STRATEGIC', 1, 'Which programmes have the strongest and weakest results, compared with the whole university? Supports curriculum review.'],
 'q2_long_class_days' => ['Long class days', 'OPERATIONAL', 1, 'Which students have 8 or more class hours in one day? The office can suggest another section before the change period ends.'],
 'q3_next_semester_demand' => ['Next-semester demand', 'TACTICAL', 2, 'How many students could take each follow-on course next semester, and are there enough seats?'],
 'q4_cross_site' => ['Cross-site registrations', 'STRATEGIC', 2, 'How many registrations need more than one site? A high share means the fragmentation should be redesigned.'],
 'q5_lecturer_load' => ['Lecturer teaching load', 'TACTICAL', 3, 'Who is overloaded and who can take another section this semester?'],
 'q6_peak_time' => ['Peak class times', 'OPERATIONAL', 3, 'When does each site have the most students in class? Used for rooms, buses and network support.'],
];
$sel = isset($q[$_GET['q'] ?? '']) ? $_GET['q'] : 'q1_programme_performance';
page_top('Management Queries', 'distributed multi-table queries'); ?>
<div class="tabs"><?php foreach ($q as $k => $v): ?><a class="<?= $k === $sel ? 'on' : '' ?>" href="?q=<?= $k ?>"><?= h($v[0]) ?></a><?php endforeach ?></div>
<?php $t0 = microtime(true); $data = rows("SELECT * FROM $sel"); $ms = (microtime(true) - $t0) * 1000; ?>
<section class="panel"><h2><?= h($q[$sel][0]) ?> <span class="badge ok"><?= $q[$sel][1] ?></span> <span class="badge gray">MEMBER <?= $q[$sel][2] ?></span></h2><p><?= h($q[$sel][3]) ?></p><p class="small muted">View <code>smap_global.<?= $sel ?></code>, <?= count($data) ?> rows from all sites in <?= number_format($ms, 1) ?> ms</p><?php table($data) ?></section><?php page_end();
