<?php
// Database connection used by the website.
// XAMPP's MySQL normally listens on 3306. The SMAP_DB_PORT variable is only used for testing.
return [
    'host' => '127.0.0.1',
    'port' => (int)(getenv('SMAP_DB_PORT') ?: 3306),
    'user' => 'smap_app',          // created by database/smap_all.sql
    'pass' => 'smap_app_demo',     // local demo password, change it in both places if needed
];
