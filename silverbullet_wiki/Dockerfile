# SilverBullet's official slim image (no Chromium), pinned.
FROM zefhemel/silverbullet:3.0.1-slim

RUN apk add --no-cache nginx jq

COPY run.sh /run.sh
COPY nginx.conf.tpl /etc/nginx/silverbullet.conf.tpl
COPY seed /seed
RUN chmod +x /run.sh

ENTRYPOINT ["/sbin/tini", "--", "/run.sh"]
