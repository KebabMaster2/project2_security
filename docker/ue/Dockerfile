FROM gradiant/ueransim:3.3.0
USER root
RUN command -v ip >/dev/null || (apt-get update && apt-get install -y --no-install-recommends iproute2 && rm -rf /var/lib/apt/lists/*)
COPY entrypoint.sh /p2-ue.sh
RUN chmod +x /p2-ue.sh
ENTRYPOINT ["/p2-ue.sh"]
