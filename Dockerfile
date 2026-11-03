FROM bitnamilegacy/moodle:5.0.2-debian-12-r2

USER root

# Save clean copy of Moodle source so entrypoint can hydrate the persistent volume
RUN cp -a /opt/bitnami/moodle /opt/moodle-source

# Clone official block_xp (Level Up!) plugin into dedicated staging area and source tree
RUN git clone --depth 1 --branch master https://github.com/FMCorz/moodle-block_xp.git /opt/moodle-block-xp && \
    mkdir -p /opt/moodle-source/blocks/xp && \
    cp -a /opt/moodle-block-xp/* /opt/moodle-source/blocks/xp/

# Ensure user 1001 exists in /etc/passwd so runuser/su can switch users
RUN id -u 1001 >/dev/null 2>&1 || useradd -u 1001 -g 0 -m -s /bin/bash moodleuser

COPY bootstrap_webservices.php /bootstrap_webservices.php
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh /bootstrap_webservices.php

ENTRYPOINT ["/entrypoint.sh"]
