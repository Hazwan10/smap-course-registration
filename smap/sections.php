<?php
require __DIR__ . '/app/layout.php'; need_role('STAFF', 'ADMIN'); $t = term(); $tid = $t['term_id'];
if (posted()) {
    if ($_POST['do'] === 'limit') { $r = call_out('sp_set_seat_limit', [(int)$_POST['id'], (int)$_POST['limit']]); }
    else { $r = call_out('sp_open_section', [$tid, $_POST['course'], $_POST['staff'], (int)$_POST['limit'], (int)$_POST['day'], $_POST['start'], $_POST['end'], trim($_POST['room'])], ['id', 'ok', 'msg']); }
    flash($r['msg'], (bool)$r['ok']); go('sections.php');
}
$slots = slots_by_section();
$list = rows('SELECT * FROM v_offered WHERE term_id = ? ORDER BY course_code, section_no', [$tid]);
$course = rows('SELECT c.course_code, c.course_name, f.site_code FROM v_course c JOIN v_faculty f ON f.faculty_code = c.faculty_code ORDER BY c.course_code');
$lect = rows('SELECT staff_no, lecturer_name, faculty_code, site_code FROM v_lecturer ORDER BY site_code, lecturer_name');
page_top('Sections Offered', 'session ' . $t['session_code'] . ' semester ' . $t['semester']); ?>
<form method="post" class="panel green"><?= csrf() ?><input type="hidden" name="do" value="open"><h2 class="green">Open a new section</h2><div class="row">
  <label>Course<select name="course"><?php foreach ($course as $c): ?><option value="<?= h($c['course_code']) ?>"><?= h("{$c['course_code']} {$c['course_name']} (Site {$c['site_code']})") ?></option><?php endforeach ?></select></label>
  <label>Lecturer (same site as the course)<select name="staff"><?php foreach ($lect as $l): ?><option value="<?= h($l['staff_no']) ?>"><?= h("Site {$l['site_code']} - {$l['lecturer_name']} ({$l['faculty_code']})") ?></option><?php endforeach ?></select></label>
  <label>Seats<input type="number" name="limit" value="30" min="5" max="300" style="width:80px"></label>
  <label>Day<select name="day"><?php foreach (array_slice(DAYS, 0, 5, true) as $k => $d): ?><option value="<?= $k ?>"><?= $d ?></option><?php endforeach ?></select></label>
  <label>Start<input type="time" name="start" value="08:00" required></label><label>End<input type="time" name="end" value="10:00" required></label>
  <label>Room<input name="room" maxlength="20" required style="width:130px"></label><button class="btn g">Open section</button></div></form>
<section class="panel orange dt"><h2 class="orange">Sections</h2><div class="dthead"><label>Show <select><option>10</option><option>25</option><option>100</option></select> entries</label><label>Search: <input type="search"></label></div>
<div class="scroll"><table class="oranget" data-dt><thead><tr><th data-sort>SITE</th><th data-sort>ID</th><th data-sort>CODE</th><th data-sort>COURSE NAME</th><th data-sort>SECTION</th><th data-sort>LECTURER</th><th>CLASS TIME</th><th data-sort>REGISTERED</th><th>LIMIT</th><th></th></tr></thead><tbody>
<?php foreach ($list as $o): ?><tr><td><?= $o['site_code'] ?></td><td><?= $o['section_id'] ?></td><td><?= h($o['course_code']) ?></td><td><?= h($o['course_name']) ?></td><td class="c"><?= $o['section_no'] ?></td><td><?= h($o['lecturer_name']) ?></td><td><?= h(slot_text($slots[$o['section_id']] ?? [])) ?></td><td class="c"><?= $o['seat_taken'] ?></td>
<td><form method="post" class="row" style="flex-wrap:nowrap"><?= csrf() ?><input type="hidden" name="do" value="limit"><input type="hidden" name="id" value="<?= $o['section_id'] ?>"><input type="number" name="limit" min="1" max="300" value="<?= $o['seat_limit'] ?>" style="width:64px" aria-label="Seat limit of section <?= $o['section_id'] ?>"><button class="btn">Save</button></form></td><td><a href="reports.php?r=class&amp;section=<?= $o['section_id'] ?>">Class list</a></td></tr><?php endforeach ?>
</tbody></table></div><div class="dtfoot"><span class="info"></span><span class="pager"></span></div></section><?php page_end();
