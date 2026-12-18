<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT'); $t = term(); $m = user()['matric'];
$s = row('SELECT * FROM v_student_full WHERE matric_no = ?', [$m]);
$reg = rows('SELECT * FROM v_reg_detail WHERE matric_no = ? AND term_id = ? ORDER BY course_code', [$m, $t['term_id']]);
page_top('Course Registration Slip', 'print or save for your reference'); ?>
<p class="noprint"><button class="btn b" onclick="print()"><?= icon('print') ?> Print slip</button> <a class="btn" href="courses.php">Back</a></p>
<section class="slip"><h2>Course registration slip semester <?= $t['semester'] ?> session <?= h($t['session_code']) ?></h2>
  <div class="head"><?= logo() ?><div class="r"><b>COURSE REGISTRATION SLIP</b><br>SEMESTER : <?= $t['semester'] ?><br>SESSION : <?= h($t['session_code']) ?></div></div>
  <table><tr><td><b>Name</b></td><td colspan="3"><?= h($s['full_name']) ?></td></tr><tr><td><b>Matric No</b></td><td><?= h($m) ?></td><td><b>IC/Passport</b></td><td><?= h($s['ic_no']) ?></td></tr>
  <tr><td><b>Programme</b></td><td><?= h($s['prog_code'] . ' - ' . strtoupper($s['prog_name'])) ?></td><td><b>Faculty</b></td><td><?= h($s['faculty_code'] . ' - ' . strtoupper($s['faculty_name'])) ?></td></tr></table><br>
  <table class="navy"><thead><tr><th rowspan="2">NO.</th><th rowspan="2">COURSE CODE</th><th rowspan="2">COURSE NAME</th><th rowspan="2">SECTION</th><th colspan="2" class="c">STATUS</th><th rowspan="2">CREDIT</th></tr><tr><th>COURSE</th><th>REGISTRATION</th></tr></thead><tbody>
  <?php foreach ($reg as $i => $r): ?><tr><td><?= $i + 1 ?></td><td><?= h($r['course_code']) ?></td><td><?= h($r['course_name']) ?></td><td class="c"><?= $r['section_no'] ?></td><td class="c"><?= h($r['course_status']) ?></td><td class="c"><?= h($r['reg_status']) ?></td><td class="c"><?= $r['credit_hour'] ?></td></tr><?php endforeach ?>
  <tr class="total"><td colspan="6" class="r">TOTAL CREDITS REGISTERED</td><td class="c"><?= array_sum(array_column($reg, 'credit_hour')) ?></td></tr></tbody></table>
  <p class="small muted">Printed <?= date('d/m/Y h:i A') ?>. Sample data from a student project.</p></section><?php page_end();