<?php
// bootstrap_webservices.php
$dbhost = getenv('MOODLE_DATABASE_HOST') ?: 'mysql.railway.internal';
$dbport = (int)(getenv('MOODLE_DATABASE_PORT_NUMBER') ?: 3306);
$dbuser = getenv('MOODLE_DATABASE_USER') ?: 'root';
$dbpass = getenv('MOODLE_DATABASE_PASSWORD') ?: '';
$dbname = getenv('MOODLE_DATABASE_NAME') ?: 'railway';
$token  = getenv('MOODLE_TOKEN') ?: '605f8bb52549b3a9266c88d797fc10e7';
$now    = time();

echo "==> [Ponytail] Connecting to MySQL ($dbhost:$dbport) to bootstrap Web Services...\n";
$mysqli = new mysqli($dbhost, $dbuser, $dbpass, $dbname, $dbport);
if ($mysqli->connect_error) {
    echo "==> [Ponytail] MySQL connection failed: " . $mysqli->connect_error . "\n";
    exit(1);
}

// 1. Enable web services and rest protocol
$mysqli->query("INSERT INTO mdl_config (name, value) VALUES ('enablewebservices', '1') ON DUPLICATE KEY UPDATE value = '1'");
$mysqli->query("INSERT INTO mdl_config (name, value) VALUES ('webserviceprotocols', 'rest') ON DUPLICATE KEY UPDATE value = 'rest'");

// 2. Create or enable external service
$res = $mysqli->query("SELECT id FROM mdl_external_services WHERE shortname = 'lexi_bridge'");
if ($res && $res->num_rows > 0) {
    $row = $res->fetch_assoc();
    $serviceId = (int)$row['id'];
    $mysqli->query("UPDATE mdl_external_services SET enabled = 1, restrictedusers = 0 WHERE id = $serviceId");
} else {
    $stmt = $mysqli->prepare("INSERT INTO mdl_external_services (name, shortname, enabled, restrictedusers, timecreated, timemodified, downloadfiles, uploadfiles) VALUES ('Lexi Bridge', 'lexi_bridge', 1, 0, ?, ?, 1, 1)");
    $stmt->bind_param("ii", $now, $now);
    $stmt->execute();
    $serviceId = $stmt->insert_id;
    $stmt->close();
}

// 3. Add functions to service
$functions = [
    'core_enrol_get_users_courses',
    'core_completion_update_activity_completion_status_manually',
    'core_course_get_courses',
    'core_user_get_users_by_field',
    'core_user_get_user_preferences',
    'core_user_update_user_preferences'
];

foreach ($functions as $fn) {
    $stmt = $mysqli->prepare("SELECT id FROM mdl_external_services_functions WHERE externalserviceid = ? AND functionname = ?");
    $stmt->bind_param("is", $serviceId, $fn);
    $stmt->execute();
    $res = $stmt->get_result();
    if ($res->num_rows === 0) {
        $ins = $mysqli->prepare("INSERT INTO mdl_external_services_functions (externalserviceid, functionname) VALUES (?, ?)");
        $ins->bind_param("is", $serviceId, $fn);
        $ins->execute();
        $ins->close();
    }
    $stmt->close();
}

// Find admin user id (usually 2)
$adminId = 2;
$adminRes = $mysqli->query("SELECT id FROM mdl_user WHERE username = 'admin' LIMIT 1");
if ($adminRes && $adminRes->num_rows > 0) {
    $adminRow = $adminRes->fetch_assoc();
    $adminId = (int)$adminRow['id'];
}

// 4. Create or update token for admin
$stmt = $mysqli->prepare("SELECT id FROM mdl_external_tokens WHERE userid = ? AND externalserviceid = ?");
$stmt->bind_param("ii", $adminId, $serviceId);
$stmt->execute();
$res = $stmt->get_result();

if ($res->num_rows === 0) {
    $ins = $mysqli->prepare("INSERT INTO mdl_external_tokens (token, tokentype, userid, externalserviceid, contextid, creatorid, validuntil, timecreated, name) VALUES (?, 0, ?, ?, 1, ?, 0, ?, 'Lexi Bridge Token')");
    $ins->bind_param("siiii", $token, $adminId, $serviceId, $adminId, $now);
    $ins->execute();
    $ins->close();
    echo "==> [Ponytail] Inserted external token: $token for user $adminId\n";
} else {
    $row = $res->fetch_assoc();
    $tokenId = (int)$row['id'];
    $upd = $mysqli->prepare("UPDATE mdl_external_tokens SET token = ?, tokentype = 0, validuntil = 0 WHERE id = ?");
    $upd->bind_param("si", $token, $tokenId);
    $upd->execute();
    $upd->close();
    echo "==> [Ponytail] Updated external token: $token for user $adminId\n";
}
$stmt->close();

$mysqli->close();
echo "==> [Ponytail] Web Services bootstrap complete!\n";
