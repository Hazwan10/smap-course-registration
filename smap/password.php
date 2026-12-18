<?php
require __DIR__ . '/app/layout.php'; need_role('STUDENT', 'STAFF', 'ADMIN');
if (posted()) {
    $lookup = row('CALL sp_login_lookup(?)', [user()['username']], db_connect());
    $new = $_POST['new'] ?? '';
    if (!password_verify($_POST['old'] ?? '', $lookup['password_hash'])) { flash('Current password is wrong.', false); }
    elseif (strlen($new) < 8) { flash('New password needs at least 8 characters.', false); }
    elseif ($new !== ($_POST['again'] ?? '')) { flash('The two new passwords are not the same.', false); }
    else { rows('CALL sp_change_password(?,?)', [user()['username'], password_hash($new, PASSWORD_BCRYPT)]); flash('Password changed.'); }
    go('password.php');
}
page_top('Change Password', 'account security');
?><form method="post" class="panel"><?= csrf() ?>
  <div class="fr"><label for="o">Current password</label><input id="o" type="password" name="old" required autocomplete="current-password"></div>
  <div class="fr"><label for="n">New password</label><div><input id="n" type="password" name="new" required minlength="8" autocomplete="new-password"><span class="hint">At least 8 characters</span></div></div>
  <div class="fr"><label for="a">Repeat new password</label><input id="a" type="password" name="again" required autocomplete="new-password"></div>
  <p><button class="btn g">Save</button></p></form><?php page_end();