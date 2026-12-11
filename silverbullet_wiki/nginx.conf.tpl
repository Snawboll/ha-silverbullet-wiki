worker_processes 1;
user root;
error_log /dev/stderr warn;
pid /run/nginx.pid;

events { worker_connections 256; }

http {
    access_log off;
    client_max_body_size 100m;

    map $http_upgrade $connection_upgrade {
        default upgrade;
        ''      close;
    }

    server {
        listen 8099;

        # Only Home Assistant's Ingress proxy may connect.
        allow 172.30.32.2;
        __TEST_ALLOW__
        deny all;

        location / {
            # Ingress strips its path before passing the request on.
            # SilverBullet serves the space under that same path, so put it back.
            proxy_pass http://127.0.0.1:3000__INGRESS_ENTRY__$request_uri;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection $connection_upgrade;
            proxy_buffering off;
            proxy_read_timeout 1h;
        }
    }
}
