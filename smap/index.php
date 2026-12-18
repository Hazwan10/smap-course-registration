<?php require __DIR__ . '/app/layout.php'; if (user()) { go('dashboard.php'); } ?>
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>SMAPOnline (Student Project)</title><link rel="stylesheet" href="assets/style.css"></head>
<body><div class="land"><?= logo() ?>
  <div class="cards">
    <div class="card"><b>Sign in with</b><h2>Student ID</h2><a class="btn" href="login.php">Sign in</a><p>For students: register courses, change section, view the timetable and print the slip.</p></div>
    <div class="card"><b>Sign in with</b><h2>Staff ID</h2><a class="btn" href="login.php?staff=1">Sign in</a><p>For the academic office and the database administrator.</p></div>
  </div>
  <p class="warnbar"><b>BIW33103 student project, not the official SMAP.</b><br>Use the demo accounts only. Never type your real UTHM password here.</p>
</div></body></html>