<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT');
$m = user()['matric'];
$s = row('SELECT * FROM v_student_full WHERE matric_no = ?', [$m]);
$f = ['address1', 'address2', 'address3', 'postcode', 'district', 'state', 'phone_house', 'phone_mobile', 'alt_email'];
if (posted()) {
    $in = array_map(fn($k) => mb_substr(trim($_POST[$k] ?? ''), 0, ['address1' => 100, 'address2' => 100, 'address3' => 100, 'postcode' => 10, 'district' => 50, 'state' => 30, 'phone_house' => 20, 'phone_mobile' => 20, 'alt_email' => 50][$k]), $f);
    $r = call_out('sp_update_address', [$m, ...$in]);
    flash($r['msg'], (bool)$r['ok']);
    if ($r['ok']) { go('courses.php'); }
    $s = array_merge($s, array_combine($f, $in));
}
$states = ['JOHOR','KEDAH','KELANTAN','MELAKA','NEGERI SEMBILAN','PAHANG','PERAK','PERLIS','PULAU PINANG','SABAH','SARAWAK','SELANGOR','TERENGGANU','W.P. KUALA LUMPUR','W.P. LABUAN','W.P. PUTRAJAYA'];
page_top('Update Current Address', "student's address information");
message('Please update your current address information regularly. This helps the University to contact you in an emergency.');
?><form method="post"><?= csrf() ?><section class="panel"><h2>Current address</h2>
  <div class="fr"><label for="address1">Address</label><div><?php foreach ([1, 2, 3] as $i): ?><input class="wide" id="address<?= $i ?>" name="address<?= $i ?>" aria-label="Address line <?= $i ?>" maxlength="100" value="<?= h($s["address$i"]) ?>" <?= $i === 1 ? 'required' : '' ?>><?php endforeach ?><span class="hint">Max 100 characters on each input field</span></div></div>
  <div class="fr"><label for="postcode">Postcode</label><div><input id="postcode" name="postcode" required pattern="[0-9]{5}" maxlength="5" value="<?= h($s['postcode']) ?>"><span class="hint">5 digits</span></div></div>
  <div class="fr"><label for="district">District</label><div><input id="district" name="district" required maxlength="50" value="<?= h($s['district']) ?>"><span class="hint">Max 50 characters</span></div></div>
  <div class="fr"><label for="state">State</label><div><select id="state" name="state"><?php foreach ($states as $x): ?><option <?= $x === $s['state'] ? 'selected' : '' ?>><?= $x ?></option><?php endforeach ?></select></div></div>
  <div class="fr"><label for="phone_house">Phone (House)</label><div><input id="phone_house" name="phone_house" maxlength="20" value="<?= h($s['phone_house']) ?>"></div></div>
  <div class="fr"><label for="phone_mobile">Phone (Mobile)</label><div><input id="phone_mobile" name="phone_mobile" required maxlength="15" value="<?= h($s['phone_mobile']) ?>"><span class="hint">Example: +60123456789</span></div></div>
  <div class="fr"><label for="alt_email">Alternate Email</label><div><input id="alt_email" name="alt_email" type="email" maxlength="50" value="<?= h($s['alt_email']) ?>"></div></div>
  <div class="fr"><b>UTHM Email</b><div style="padding-top:5px"><?= h($s['uthm_email']) ?></div></div>
</section><p class="r"><button class="tool"><?= icon('save') ?>Submit</button></p></form><?php page_end();