#!/usr/bin/env bash
# Pin Jenkins plugins (incl. dependencies) to what the built image actually contains. Commit the result.
set -euo pipefail
cd "$(dirname "$0")/.."
docker exec scenario-b-jenkins sh -c 'cd /var/jenkins_home/plugins && for f in *.jpi; do
  v=$(unzip -p "$f" META-INF/MANIFEST.MF | tr -d "\r" | awk "/^Plugin-Version:/{print \$2}"); echo "${f%.jpi}:$v"; done' > docker/jenkins/plugins.txt
wc -l docker/jenkins/plugins.txt
