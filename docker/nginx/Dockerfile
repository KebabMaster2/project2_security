ARG NGINX_IMAGE=nginx:latest
FROM ${NGINX_IMAGE}
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 && rm -rf /var/lib/apt/lists/*
COPY entrypoint.sh /p2-entrypoint.sh
RUN chmod +x /p2-entrypoint.sh
ENTRYPOINT ["/p2-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
