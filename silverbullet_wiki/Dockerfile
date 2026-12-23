# SilverBullet's official slim image (no Chromium), pinned.
FROM zefhemel/silverbullet:3.0.1-slim

# The base image empties /etc/group; nginx needs the root group to exist.
RUN grep -q "^root:" /etc/group || echo "root:x:0:" >> /etc/group \
 && apk add --no-cache nginx jq git

COPY run.sh /run.sh
COPY wiki-sync.sh /wiki-sync.sh
COPY ha-panel-bridge.js /ha-panel-bridge.js
COPY nginx.conf.tpl /etc/nginx/silverbullet.conf.tpl
COPY seed /seed
RUN chmod +x /run.sh /wiki-sync.sh

ENTRYPOINT ["/sbin/tini", "--", "/run.sh"]
