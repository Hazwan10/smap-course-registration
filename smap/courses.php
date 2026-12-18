<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT');
$m = user()['matric']; $t = term(); $tid = $t['term_id'];

if (posted()) {
    $do = $_POST['do'] ?? '';
    $r = match ($do) {
        'add' => call_out('sp_register_course', [$m, (int)$_POST['id']]),
        'change' => call_out('sp_change_section', [$m, (int)$_POST['id']]),
        'drop' => call_out('sp_drop_course', [$m, $tid, (string)$_POST['id']]),
        'accept' => isset($_POST['agree']) ? call_out('sp_respond_recommendation', [$m, implode(',', array_map('intval', $_POST['rec'] ?? []))])
                                           : ['ok' => 0, 'msg' => 'You must agree to the terms and conditions.'],
        'reject' => isset($_POST['agree']) ? call_out('sp_respond_recommendation', [$m, ''])
                                           : ['ok' => 0, 'msg' => 'You must agree to the terms and conditions.'],
        default => ['ok' => 0, 'msg' => 'Unknown action.'],
    };
    flash($r['msg'], (bool)$r['ok']);
    go('courses.php' . (isset($_POST['q']) && $_POST['q'] !== '' ? '?q=' . urlencode($_POST['q']) : ''));
}

$s = row('SELECT * FROM v_student_full WHERE matric_no = ?', [$m]);
if (($t['can_add'] || $t['change_open']) && !$s['address_updated_at']) { go('address.php'); }   // step 3 of the SMAP manual

$reg = rows('SELECT * FROM v_reg_detail WHERE matric_no = ? AND term_id = ? ORDER BY course_code', [$m, $tid]);
$mine = array_column($reg, null, 'course_code');
$credits = (int)array_sum(array_column($reg, 'credit_hour'));
$rec = $t['can_add'] ? rows("SELECT o.* FROM v_recommendation r JOIN v_offered o ON o.section_id = r.section_id WHERE r.matric_no = ? AND r.decision = 'PENDING' ORDER BY o.course_code", [$m]) : [];
$open = $t['can_add'] || $t['change_open'];
$badge = fn($on) => $on ? '<br><span class="badge ok">OPEN</span>' : '<br><span class="badge">CLOSED</span>';

page_top('Course Registration', 'records of course registration');
message($open ? 'Please register courses correctly. If you have an error, please contact the Academic Management Office or your faculty.' : 'Course registration period is not active.');
?>
<section class="panel"><h2>Registration information</h2><div class="scroll"><table class="navy"><thead>
  <tr class="c"><th rowspan="2" class="c">SESSION / SEMESTER</th><th rowspan="2" class="c">YEAR OF STUDY /<br>OBTAINED CREDITS</th><th colspan="2" class="c">REGISTRATION DATE<?= $badge($t['reg_open']) ?></th><th colspan="2" class="c">INSERT/DELETE COURSE DATE<?= $badge($t['add_open']) ?></th><th colspan="2" class="c">CHANGE SECTION DATE<?= $badge($t['change_open']) ?></th><th rowspan="2" class="c">MANUAL</th></tr>
  <tr><?= str_repeat('<th class="c">START</th><th class="c">END</th>', 3) ?></tr></thead>
  <tbody><tr><td class="c"><?= h($t['session_code'] . ' / ' . $t['semester']) ?></td><td class="c"><?= $s['year_of_study'] ?> / <?= $s['credits_obtained'] ?></td><?php foreach (['reg_start', 'reg_end', 'adddrop_start', 'adddrop_end', 'change_start', 'change_end'] as $k): ?><td class="c"><?= dt($t[$k]) ?></td><?php endforeach ?><td class="c"><a href="manual.php">View</a></td></tr></tbody></table></div>
  <div class="note small"><b>Note:</b><p>1. Students must register between <?= $t['min_credit'] ?> and <?= $t['max_credit'] ?> credits in this semester.</p></div></section>
<?php credit_boxes($t, $credits);

if ($rec): ?>
<form method="post" class="panel green"><?= csrf() ?><h2 class="green">Course recommendations</h2><div class="scroll"><table class="greent"><thead><tr><th></th><th>NO.</th><th>CODE</th><th>COURSE NAME</th><th>SECTION</th><th>CREDIT HOUR(s)</th></tr></thead><tbody>
  <?php foreach ($rec as $i => $o): ?><tr><td><input type="checkbox" name="rec[]" value="<?= $o['section_id'] ?>" checked aria-label="<?= h($o['course_code']) ?>"></td><td><?= $i + 1 ?>.</td><td><?= h($o['course_code']) ?></td><td><?= h($o['course_name']) ?></td><td><?= $o['section_no'] ?></td><td><?= $o['credit_hour'] ?></td></tr><?php endforeach ?></tbody></table></div>
  <div class="note small"><b>Terms and conditions:</b><p>1. The courses above are recommended from your academic record and programme requirements.</p><p>2. Registration is first come, first served and depends on the seats available.</p><p>3. You can accept or reject the recommended courses.</p><p>4. Course changes are allowed during the registration period.</p><p>5. You are responsible for following the academic regulations in force.</p><p>6. Course schedules may change without prior notice.</p></div>
  <p class="c"><label><input type="checkbox" name="agree" id="agree" value="1"> <b>I agree to accept all the terms and conditions.</b></label></p>
  <p class="c"><button class="btn r" name="do" value="reject" data-need-agree>Reject All</button> <button class="btn g" name="do" value="accept" data-need-agree>Accept Selected</button></p></form>
<?php elseif ($open):
  $slots = slots_by_section(); $mySlots = [];
  foreach ($reg as $r) { $mySlots[$r['course_code']] = $slots[$r['section_id']] ?? []; }
  $offered = rows('SELECT * FROM v_offered WHERE term_id = ? ORDER BY course_code, section_no', [$tid]); ?>
<section class="panel orange dt"><h2 class="orange">Courses offered</h2>
  <div class="dthead"><label>Show <select><option>10</option><option>25</option><option>50</option><option>100</option></select> entries</label><label>Search: <input type="search" value="<?= h($_GET['q'] ?? '') ?>"></label></div>
  <div class="scroll"><table class="oranget" data-dt><thead><tr><th data-sort>NO</th><th></th><th data-sort>CODE</th><th data-sort>COURSE NAME</th><th data-sort>SECTION</th><th data-sort>CREDIT</th><th data-sort>PRE-REQUISITE</th><th data-sort>STATUS</th><th data-sort>LIMIT</th><th data-sort>CURRENT</th><th>ADD</th></tr></thead><tbody>
  <?php foreach ($offered as $i => $o):
    $have = $mine[$o['course_code']] ?? null; $here = $have && $have['section_id'] == $o['section_id'];
    $clash = '';
    foreach ($mySlots as $code => $ms) { if ($code !== $o['course_code'] && slots_clash($ms, $slots[$o['section_id']] ?? [])) { $clash = $code; break; } }
    $full = $o['seat_taken'] >= $o['seat_limit'];
    $status = $here ? '<span class="badge ok">REGISTERED</span>' : ($full ? '<span class="badge">FULL</span>' : ($clash ? '<span class="badge warn">CLASH ' . h($clash) . '</span>' : ''));
    $btn = '';
    if (!$here && !$full && !$clash && ($have ? $t['change_open'] : $t['can_add'])) {
        $btn = '<form class="in" method="post">' . csrf() . '<input type="hidden" name="id" value="' . $o['section_id'] . '"><input type="hidden" name="q" value="' . h($_GET['q'] ?? '') . '"><button class="op ' . ($have ? 'b' : 'g') . '" name="do" value="' . ($have ? 'change' : 'add') . '" aria-label="' . ($have ? 'Change to ' : 'Add ') . h($o['course_code']) . ' section ' . $o['section_no'] . '" title="' . ($have ? 'Change to this section' : 'Register this course') . '">' . icon($have ? 'sync' : 'plus') . '</button></form>';
    } ?>
    <tr><td><?= $i + 1 ?></td><td><?= $btn ?></td><td><?= h($o['course_code']) ?></td><td><?= h($o['course_name']) ?><br><span class="small muted"><?= h(slot_text($slots[$o['section_id']] ?? [])) ?></span></td><td class="c"><?= $o['section_no'] ?></td><td class="c"><?= $o['credit_hour'] ?></td><td><?= h($o['prereq']) ?></td><td><?= $status ?></td><td class="c"><?= $o['seat_limit'] ?></td><td class="c"><?= $o['seat_taken'] ?></td><td><?= $btn ?></td></tr>
  <?php endforeach ?></tbody></table></div><div class="dtfoot"><span class="info"></span><span class="pager"></span></div></section>
<?php endif ?>
<section class="panel green"><h2 class="green">Courses registered</h2><div class="scroll"><table class="greent"><thead><tr><th rowspan="2">NO.</th><th rowspan="2"></th><th rowspan="2">CODE</th><th rowspan="2" style="width:50%">COURSE NAME</th><th rowspan="2">SECTION</th><th colspan="2" class="c">STATUS</th><th rowspan="2">CREDIT HOUR(s)</th></tr><tr><th>COURSE</th><th>REGISTRATION</th></tr></thead><tbody>
  <?php foreach ($reg as $i => $r): ?><tr><td><?= $i + 1 ?>.</td><td><?php if ($t['can_add']): ?><form class="in" method="post" data-ask="Delete <?= h($r['course_code'] . ' ' . $r['course_name']) ?> from your registration?"><?= csrf() ?><input type="hidden" name="id" value="<?= h($r['course_code']) ?>"><input type="hidden" name="do" value="drop"><button class="op r" aria-label="Delete <?= h($r['course_code']) ?>" title="Delete"><?= icon('x') ?></button></form><?php endif ?></td><td><?= h($r['course_code']) ?></td><td><?= h($r['course_name']) ?></td><td class="c"><?= $r['section_no'] ?></td><td class="c"><?= h($r['course_status']) ?></td><td class="c"><?= h($r['reg_status']) ?></td><td class="c"><?= $r['credit_hour'] ?></td></tr><?php endforeach;
  if (!$reg): ?><tr><td colspan="8" class="c muted">No course registered yet.</td></tr><?php endif ?>
  <tr><td colspan="7" class="r"><b>TOTAL CREDITS REGISTERED</b></td><td class="c"><b><?= $credits ?></b></td></tr></tbody></table></div>
  <div class="note small"><b>Note :</b><p>1. Course schedules are subject to change without prior notice.</p><?php if ($credits < $t['min_credit']): ?><p class="hint">2. You are still <?= $t['min_credit'] - $credits ?> credit(s) below the minimum.</p><?php endif ?></div></section>
<?php page_end();