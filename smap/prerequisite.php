<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT');
$list = rows('SELECT q.course_code, c.course_name, q.prereq_code, p.course_name AS prereq_name, k.grade FROM v_prerequisite q JOIN v_course c ON c.course_code = q.course_code JOIN v_course p ON p.course_code = q.prereq_code
              LEFT JOIN v_completed_course k ON k.course_code = q.prereq_code AND k.matric_no = ? ORDER BY q.course_code', [user()['matric']]);
page_top('Pre-Requisite', 'courses that must be passed first'); ?>
<section class="panel"><div class="scroll"><table class="navy"><thead><tr><th>CODE</th><th>COURSE NAME</th><th>PRE-REQUISITE</th><th>YOUR GRADE</th><th>STATUS</th></tr></thead><tbody>
<?php foreach ($list as $r): $ok = $r['grade'] && $r['grade'] !== 'E'; ?><tr><td><?= h($r['course_code']) ?></td><td><?= h($r['course_name']) ?></td><td><?= h($r['prereq_code'] . ' ' . $r['prereq_name']) ?></td><td><?= h($r['grade'] ?? '-') ?></td><td><span class="badge <?= $ok ? 'ok' : 'gray' ?>"><?= $ok ? 'FULFILLED' : 'NOT TAKEN' ?></span></td></tr><?php endforeach ?></tbody></table></div></section><?php page_end();