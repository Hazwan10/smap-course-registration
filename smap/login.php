<?php
require __DIR__ . '/app/layout.php';
if (user()) { go('dashboard.php'); }
$error = '';
if (posted()) {
    $name = strtoupper(explode('@', trim($_POST['username'] ?? ''))[0]);   // matric number or e-mail
    $acc = row('CALL sp_login_lookup(?)', [$name]);
    if ($acc && password_verify($_POST['password'] ?? '', $acc['password_hash'])) {
        session_regenerate_id(true);
        $_SESSION['user'] = ['username' => $acc['username'], 'role' => $acc['role'], 'matric' => $acc['matric_no'], 'name' => $acc['display_name']];
        go('dashboard.php');
    }
    $error = 'Invalid username or password.';
}
?>
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sign in - SMAPOnline (Student Project)</title><link rel="stylesheet" href="assets/style.css"></head>
<body><div class="sso"><form method="post"><?= logo() ?><?= csrf() ?>
  <h1>Sign in to your account</h1>
  <?php if ($error): ?><div class="alert bad" role="alert"><?= h($error) ?></div><?php endif ?>
  <label for="u"><?= isset($_GET['staff']) ? 'Staff ID' : 'Matric number or e-mail' ?></label><input id="u" name="username" required autofocus autocomplete="username" value="<?= h($_POST['username'] ?? '') ?>">
  <label for="p">Password</label><input id="p" name="password" type="password" required autocomplete="current-password">
  <button class="btn">Sign In</button>
  <p class="small muted">Student project with sample data. Use a demo account from README.md, never your real UTHM password. <a href="index.php">Back</a></p>
</form></div></body></html>