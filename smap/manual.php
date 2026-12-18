<?php require __DIR__ . '/app/layout.php'; need_role('STUDENT'); page_top('Course Registration Manual', 'how to register'); ?>
<section class="panel"><ol>
<li>Sign in with your matric number and password.</li>
<li>Open <b>Registration</b>, then <b>Course Registration</b>.</li>
<li>Check your current address and phone number, then click <b>Submit</b>.</li>
<li>If there are recommended courses, untick the ones you do not need, tick the agreement, then click <b>Accept Selected</b> or <b>Reject All</b>.</li>
<li>In <b>Courses Offered</b>, search by code or name. The green plus button registers a course. The blue arrows move you to another section.</li>
<li>In <b>Courses Registered</b>, the red button deletes a course.</li>
<li>Click <b>Slip</b> to print or save your registration slip.</li></ol>
<p>A course cannot be added when the section is full, the timetable clashes, a pre-requisite is missing, the credit limit is exceeded, or the period is closed.</p></section><?php page_end();