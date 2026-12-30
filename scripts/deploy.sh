#!/usr/bin/env bash
# Builds and starts Scenario A (on top of Project 1) and the Scenario B environment.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
./scripts/setup.sh
set -a; . ./.env; set +a
A=(docker compose --env-file .env -f project1/scenario-b/docker-compose.yml -f compose.project2.yml)
"${A[@]}" up -d --build
# Project 1 readiness gate: PDU session, policy rule and iperf3 return routes (needs root for nsenter).
sudo bash project1/scenario-b/scripts/wait_for_ready.sh
docker exec -e DJANGO_SUPERUSER_PASSWORD="$LAB_ADMIN_PASSWORD" scenario-b-django \
  python manage.py createsuperuser --noinput --username securityadmin --email admin@telecom-lab.local \
  || echo "securityadmin already exists"
docker build -t telecom-lab-capture:1.0 docker/capture
docker build -t telecom-lab-correlation:1.0 docker/correlation
docker compose --env-file .env -f compose.security.yml up -d --build
echo "Jenkins: http://localhost:8080  (initial password: docker exec scenario-b-jenkins cat /var/jenkins_home/secrets/initialAdminPassword)"
