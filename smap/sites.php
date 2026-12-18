<?php
require __DIR__ . '/app/layout.php'; need_role('ADMIN');
$S = ['A' => 'smap_site_a', 'B' => 'smap_site_b', 'C' => 'smap_site_c'];
$frag = ['student' => 'matric_no, full_name, prog_code, year_of_study', 'lecturer' => 'staff_no, lecturer_name, faculty_code', 'section' => 'section_id, course_code, section_no, seat_taken, seat_limit',
         'class_slot' => 'section_id, day_no, start_time, room', 'registration' => 'matric_no, course_code, section_id', 'completed_course' => 'matric_no, course_code, grade', 'recommendation' => 'matric_no, section_id, decision', 'reg_audit' => 'audit_id, matric_no, course_code, action, changed_at'];
if (posted()) {
    try {
        if ($_POST['do'] === 'course') {
            rows('UPDATE smap_site_a.course SET course_name = ? WHERE course_code = ?', [strtoupper(mb_substr(trim($_POST['name']), 0, 100)), $_POST['code']]);
            flash('Course updated at Site A. The trigger copied it to Sites B and C.');
        } else {
            rows("INSERT INTO smap_site_b.student (matric_no, full_name, prog_code) VALUES ('TEST0001', 'WRONG SITE TEST', 'BIW')");
            rows("DELETE FROM smap_site_b.student WHERE matric_no = 'TEST0001'");
            flash('The row was accepted. The fragmentation trigger is missing.', false);
        }
    } catch (mysqli_sql_exception $e) { flash('Database refused: ' . $e->getMessage(), false); }
    go('sites.php' . ($_POST['do'] === 'course' ? '#replica' : ''));
}
$tb = isset($frag[$_GET['t'] ?? '']) ? $_GET['t'] : 'student';
$counts = [];
foreach ($frag as $f => $_) {
    $x = ['Fragmented table' => $f]; $sum = 0;
    foreach ($S as $c => $name) { $n = row("SELECT COUNT(*) AS n FROM $name.$f")['n']; $x["Site $c"] = $n; $sum += $n; }
    $x['Global view'] = row("SELECT COUNT(*) AS n FROM v_$f")['n']; $x['Complete'] = $sum == $x['Global view'] ? 'YES' : 'NO'; $counts[] = $x;
}
$look = 'BIW33103';
page_top('Fragments & Replicas', 'what is stored at each site'); ?>
<div class="cols"><section class="panel"><h2>Horizontal fragments (rows per site)</h2><?php table($counts) ?><form method="post"><?= csrf() ?><p>Fragmentation rule test: try to store a Site A student at Site B. <button class="btn r" name="do" value="wrong">Run test</button></p></form></section>
<section class="panel"><h2>Vertical fragments of a student</h2><p>The academic part is stored at the home site. The contact part is stored at Site A only.</p>
<?php table(rows("SELECT matric_no, full_name, prog_code, year_of_study FROM smap_site_b.student WHERE matric_no = 'AE250101'")) ?><p class="small muted">smap_site_b.student</p>
<?php table(rows("SELECT matric_no, ic_no, district, phone_mobile FROM smap_site_a.student_contact WHERE matric_no = 'AE250101'")) ?><p class="small muted">smap_site_a.student_contact, joined back by the view <code>v_student_full</code></p></section></div>
<section class="panel" id="frag"><h2>Browse a fragment (8 rows per site)</h2><div class="tabs"><?php foreach ($frag as $f => $_): ?><a class="<?= $f === $tb ? 'on' : '' ?>" href="?t=<?= $f ?>#frag"><?= $f ?></a><?php endforeach ?></div>
<div class="cols"><?php foreach ($S as $c => $name): ?><div><h3>Site <?= $c ?></h3><?php table(rows("SELECT $frag[$tb] FROM $name.$tb ORDER BY 1 DESC LIMIT 8")) ?></div><?php endforeach ?></div></section>
<section class="panel green" id="replica"><h2 class="green">Replicated tables (master at Site A)</h2>
<?php table(array_map(fn($x) => ['Table' => $x['tbl'], 'Rows A' => $x['a_rows'], 'Rows B' => $x['b_rows'], 'Rows C' => $x['c_rows'], 'Checksum A' => $x['a_sum'], 'Checksum B' => $x['b_sum'], 'Checksum C' => $x['c_sum'], 'In sync' => $x['in_sync'] ? 'YES' : 'NO'], rows('CALL sp_check_replicas()')), '', 'greent'); $cur = row('SELECT course_name FROM smap_site_a.course WHERE course_code = ?', [$look]); ?>
<h3>Replication test</h3><form method="post" class="row"><?= csrf() ?><input type="hidden" name="do" value="course"><label>Course code<input name="code" readonly value="<?= h($look) ?>"></label><label>Course name (saved at Site A only)<input name="name" required maxlength="100" size="40" value="<?= h($cur['course_name']) ?>"></label><button class="btn g">Update master</button></form><br>
<?php table(array_map(fn($c) => ['Site' => $c] + row("SELECT course_code, course_name, credit_hour FROM {$S[$c]}.course WHERE course_code = ?", [$look]), array_keys($S)), '', 'greent') ?></section><?php page_end();
