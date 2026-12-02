# Replace any forwarded headers supplied by the caller.
proxy_set_header Host cms.carlosbarcelo.es;
proxy_set_header X-Forwarded-Host cms.carlosbarcelo.es;
proxy_set_header X-Forwarded-Proto https;
proxy_set_header X-Forwarded-Port 443;
proxy_set_header X-Forwarded-For $remote_addr;
proxy_set_header Forwarded "";
proxy_set_header X-Forwarded-Prefix "";
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header Connection "";
proxy_http_version 1.1;
proxy_redirect off;
proxy_cache off;
client_max_body_size 32k;
