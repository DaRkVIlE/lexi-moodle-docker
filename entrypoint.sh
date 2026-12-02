#!/bin/bash
set -e

echo "==> [Ponytail] Fixing volume ownership and permissions..."
mkdir -p /bitnami/moodle /bitnami/moodledata /bitnami/apache/conf /bitnami/apache/logs /bitnami/apache/run
chown -R 1001:root /bitnami /opt/bitnami 2>/dev/null || true
chmod -R 775 /bitnami /opt/bitnami 2>/dev/null || true
chmod 777 /bitnami/moodledata 2>/dev/null || true

# If webservice or core files are missing in volume, hydrate from /opt/moodle-source
if [ -d "/opt/moodle-source" ]; then
    echo "==> [Ponytail] Hydrating Moodle core files into volume..."
    cp -rn /opt/moodle-source/* /bitnami/moodle/ 2>/dev/null || true
fi

# Ensure block_xp (Level Up!) is present in persistent volume
if [ -d "/opt/moodle-block-xp" ]; then
    echo "==> [Ponytail] Hydrating Level Up! (block_xp) plugin into volume..."
    mkdir -p /bitnami/moodle/blocks/xp
    cp -a /opt/moodle-block-xp/* /bitnami/moodle/blocks/xp/ 2>/dev/null || true
fi

# Ensure /opt/bitnami/moodle points to /bitnami/moodle
if [ ! -L "/opt/bitnami/moodle" ]; then
    rm -rf /opt/bitnami/moodle
    ln -sf /bitnami/moodle /opt/bitnami/moodle
fi

# Write active config.php
echo "==> [Ponytail] Generating production config.php..."
DB_HOST="${MOODLE_DATABASE_HOST:-mysql.railway.internal}"
DB_USER="${MOODLE_DATABASE_USER:-root}"
DB_PASS="${MOODLE_DATABASE_PASSWORD:-qdvVaoCWoUnPPEaYnvaHlWtATqaBHhGm}"
DB_NAME="${MOODLE_DATABASE_NAME:-railway}"
DB_PORT="${MOODLE_DATABASE_PORT_NUMBER:-3306}"
SITE_URL="${MOODLE_SITE_URL:-https://lexi-moodle-docker-production.up.railway.app}"

cat << EOF > /bitnami/moodle/config.php
<?php
unset(\$CFG);
global \$CFG;
\$CFG = new stdClass();

\$CFG->dbtype    = 'mysqli';
\$CFG->dblibrary = 'native';
\$CFG->dbhost    = '${DB_HOST}';
\$CFG->dbname    = '${DB_NAME}';
\$CFG->dbuser    = '${DB_USER}';
\$CFG->dbpass    = '${DB_PASS}';
\$CFG->prefix    = 'mdl_';
\$CFG->dboptions = array (
  'dbpersist' => 0,
  'dbport' => ${DB_PORT},
  'dbsocket' => '',
  'dbcollation' => 'utf8mb4_unicode_ci',
);

\$CFG->wwwroot   = '${SITE_URL}';
\$CFG->dataroot  = '/bitnami/moodledata';
\$CFG->admin     = 'admin';

\$CFG->directorypermissions = 0777;
\$CFG->sslproxy  = true;
\$CFG->reverseproxy = false;
\$CFG->enablewebservices = 1;
\$CFG->webserviceprotocols = 'rest';

require_once(__DIR__ . '/lib/setup.php');
EOF

chmod 664 /bitnami/moodle/config.php 2>/dev/null || true
chown 1001:root /bitnami/moodle/config.php 2>/dev/null || true

# Wait for MySQL to be accessible
echo "==> [Ponytail] Waiting for MySQL ($DB_HOST:$DB_PORT) to be ready..."
for i in $(seq 1 30); do
    if /opt/bitnami/php/bin/php -r "
        \$c = @mysqli_connect('${DB_HOST}', '${DB_USER}', '${DB_PASS}', '${DB_NAME}', (int)'${DB_PORT}');
        if (\$c) { mysqli_close(\$c); exit(0); } else { exit(1); }
    " 2>/dev/null; then
        echo "==> [Ponytail] MySQL is reachable!"
        break
    fi
    echo "Waiting for MySQL... ($i/30)"
    sleep 2
done

# Check if Moodle database has tables installed
echo "==> [Ponytail] Checking database tables..."
INSTALL_STATUS=$(/opt/bitnami/php/bin/php -r "
    \$c = @mysqli_connect('${DB_HOST}', '${DB_USER}', '${DB_PASS}', '${DB_NAME}', (int)'${DB_PORT}');
    if (!\$c) { echo 'NEEDS_INSTALL'; exit(0); }
    \$res = mysqli_query(\$c, \"SHOW TABLES LIKE 'mdl_%'\");
    \$count = \$res ? mysqli_num_rows(\$res) : 0;
    mysqli_close(\$c);
    echo (\$count > 10) ? 'INSTALLED' : 'NEEDS_INSTALL';
" 2>/dev/null || echo "NEEDS_INSTALL")

echo "==> [Ponytail] Moodle database install status: $INSTALL_STATUS"

if [ "$INSTALL_STATUS" = "NEEDS_INSTALL" ]; then
    echo "==> [Ponytail] Running non-interactive Moodle database installation..."
    ADMIN_PASS="${MOODLE_PASSWORD:-Lexi2026!}"
    ADMIN_USER="${MOODLE_USERNAME:-admin}"
    ADMIN_EMAIL="${MOODLE_EMAIL:-Nekomayakashi@gmail.com}"
    SITE_NAME="${MOODLE_SITE_NAME:-LexiQuest}"

    if command -v runuser >/dev/null 2>&1; then
        runuser -u moodleuser -- /opt/bitnami/php/bin/php /bitnami/moodle/admin/cli/install_database.php \
            --agree-license \
            --adminuser="$ADMIN_USER" \
            --adminpass="$ADMIN_PASS" \
            --adminemail="$ADMIN_EMAIL" \
            --fullname="$SITE_NAME" \
            --shortname="LexiQuest" || true
    else
        /opt/bitnami/php/bin/php /bitnami/moodle/admin/cli/install_database.php \
            --agree-license \
            --adminuser="$ADMIN_USER" \
            --adminpass="$ADMIN_PASS" \
            --adminemail="$ADMIN_EMAIL" \
            --fullname="$SITE_NAME" \
            --shortname="LexiQuest" || true
    fi
fi

# Run non-interactive Moodle CLI upgrade to register new plugins (like block_xp)
echo "==> [Ponytail] Running non-interactive Moodle CLI upgrade for plugins..."
/opt/bitnami/php/bin/php /bitnami/moodle/admin/cli/upgrade.php --non-interactive || true

# Run Web Services & token bootstrap
echo "==> [Ponytail] Bootstrapping Web Services & token..."
/opt/bitnami/php/bin/php /bootstrap_webservices.php || true

# Re-ensure ownership and permissions on /bitnami and /opt/bitnami (including Apache log/run dirs)
chown -R 1001:root /bitnami /opt/bitnami /opt/bitnami/apache2 2>/dev/null || true
chmod -R 775 /bitnami /opt/bitnami 2>/dev/null || true
chmod -R 777 /bitnami/moodledata /bitnami/apache /opt/bitnami/apache/logs /opt/bitnami/apache/var /opt/bitnami/apache/run 2>/dev/null || true
rm -f /opt/bitnami/apache/logs/error_log /opt/bitnami/apache/logs/access_log /bitnami/apache/logs/error_log /bitnami/apache/logs/access_log 2>/dev/null || true

echo "==> [Ponytail] Verified Moodle config:"
grep -E "(reverseproxy|sslproxy|wwwroot|enablewebservices|dbhost)" /bitnami/moodle/config.php 2>/dev/null || true

# Ensure Apache SSL certs exist
mkdir -p /opt/bitnami/apache/conf/bitnami/certs
if [ ! -f "/opt/bitnami/apache/conf/bitnami/certs/tls.crt" ]; then
    echo "==> [Ponytail] Generating self-signed certs for Apache..."
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
        -keyout /opt/bitnami/apache/conf/bitnami/certs/tls.key \
        -out /opt/bitnami/apache/conf/bitnami/certs/tls.crt \
        -subj "/CN=localhost" 2>/dev/null || true
    cp -a /opt/bitnami/apache/conf/bitnami/certs/tls.crt /opt/bitnami/apache/conf/bitnami/certs/server.crt 2>/dev/null || true
    cp -a /opt/bitnami/apache/conf/bitnami/certs/tls.key /opt/bitnami/apache/conf/bitnami/certs/server.key 2>/dev/null || true
fi
chown -R 1001:root /opt/bitnami/apache/conf/bitnami/certs 2>/dev/null || true

echo "==> [Ponytail] Starting Apache as user 1001..."
if command -v runuser >/dev/null 2>&1; then
    exec runuser -u moodleuser -- /opt/bitnami/scripts/apache/run.sh
elif command -v gosu >/dev/null 2>&1; then
    exec gosu 1001 /opt/bitnami/scripts/apache/run.sh
else
    exec su -s /bin/bash moodleuser -c "/opt/bitnami/scripts/apache/run.sh"
fi
