<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT', 'STAFF', 'ADMIN');
$t = term();
page_top('Dashboard', 'session ' . $t['session_code'] . ' semester ' . $t['semester']);
message($t['can_add'] ? 'Course registration is open. Please register your courses correctly.' : 'Course registration period is not active.');
if (user()['role'] === 'STUDENT') {
    $m = user()['matric'];
    $s = row('SELECT * FROM v_student_full WHERE matric_no = ?', [$m]);
    $reg = rows('SELECT * FROM v_reg_detail WHERE matric_no = ? AND term_id = ? ORDER BY course_code', [$m, $t['term_id']]);
    credit_boxes($t, (int)array_sum(array_column($reg, 'credit_hour')));
    $slots = slots_by_section(); $today = [];
    foreach ($reg as $r) { foreach ($slots[$r['section_id']] ?? [] as $x) { if ($x['day_no'] == date('N')) { $today[] = ['Time' => substr($x['start_time'], 0, 5) . ' - ' . substr($x['end_time'], 0, 5), 'Course' => $r['course_code'] . ' ' . $r['course_name'], 'Room' => $x['room']]; } } }
    sort($today); ?>
    <div class="cols"><section class="panel"><h2>Student information</h2><table>
      <?php foreach (['Name' => $s['full_name'], 'Matric No' => $s['matric_no'], 'Programme' => $s['prog_code'] . ' - ' . $s['prog_name'], 'Faculty' => $s['faculty_code'] . ' - ' . $s['faculty_name'], 'Year of study' => $s['year_of_study'], 'Credits obtained' => $s['credits_obtained']] as $k => $v): ?><tr><td><b><?= $k ?></b></td><td><?= h($v) ?></td></tr><?php endforeach ?></table></section>
    <section class="panel"><h2>Classes today (<?= date('l') ?>)</h2><?php table($today, 'No class today.') ?><p><a href="timetable.php">View full timetable</a></p></section></div><?php
} else {
    $n = row('SELECT (SELECT COUNT(*) FROM v_student WHERE student_status = "ACTIVE") AS st, (SELECT COUNT(*) FROM v_registration WHERE term_id = ?) AS rg,
              (SELECT COUNT(*) FROM v_offered WHERE term_id = ?) AS se, (SELECT COUNT(*) FROM v_offered WHERE term_id = ? AND seat_taken >= seat_limit) AS fu', [$t['term_id'], $t['term_id'], $t['term_id']]); ?>
    <div class="boxes"><div class="box aqua"><b><?= $n['st'] ?></b>Active Students</div><div class="box greenb"><b><?= $n['rg'] ?></b>Course Registrations</div><div class="box orange"><b><?= $n['se'] ?></b>Sections Offered</div><div class="box red"><b><?= $n['fu'] ?></b>Full Sections</div></div>
    <section class="panel"><h2>Students and registrations by site</h2><?php table(rows('SELECT s.site_code AS Site, COUNT(DISTINCT s.matric_no) AS Students, COUNT(r.course_code) AS Registrations FROM v_student s LEFT JOIN v_registration r ON r.matric_no = s.matric_no AND r.term_id = ? GROUP BY s.site_code', [$t['term_id']])) ?></section><?php
}
page_end();