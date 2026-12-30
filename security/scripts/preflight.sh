#!/usr/bin/env bash
# Phase 2A hard gate. Usage: preflight.sh RUN_DIR   (run from the workspace root inside Jenkins)
set -uo pipefail
R="${1:?run dir}"; O="$R/preflight"; mkdir -p "$O"; : > "$O/checks.jsonl"; FAIL=0
. security/release-manifest.env
J="${JENKINS_CONTAINER:-scenario-b-jenkins}"
chk(){ local n="$1"; shift; local r=PASS; "$@" >>"$O/preflight.log" 2>&1 || { r=FAIL; FAIL=1; }
       jq -cn --arg c "$n" --arg r "$r" '{check:$c,result:$r}' >>"$O/checks.jsonl"; echo "$r  $n"; }
job(){ docker run --rm --volumes-from "$J" -w "$PWD" "$@"; }
net(){ docker run --rm --network security-net "$CURL_IMAGE" -sS --max-time 15 "$@"; }

chk docker-reachable docker info
chk workspace-writable test -w "$O"
for t in jq tshark python3 docker openssl; do chk "tool-$t" command -v $t; done
for p in git docker-workflow credentials-binding timestamper htmlpublisher workflow-aggregator; do
  chk "plugin-$p" test -f "/var/jenkins_home/plugins/$p.jpi"; done
for f in /var/jenkins_home/plugins/*.jpi; do
  echo "$(basename "$f" .jpi):$(unzip -p "$f" META-INF/MANIFEST.MF | tr -d '\r' | awk '/^Plugin-Version:/{print $2}')"; done > "$O/jenkins-plugins.txt"
pinned="$(grep ':' docker/jenkins/plugins.txt || true)"
[[ -n "$pinned" ]] && chk plugin-versions-match bash -c "! grep -vxF -f '$O/jenkins-plugins.txt' docker/jenkins/plugins.txt | grep ':'"

{ date -u +%FT%TZ; docker --version; tshark -v 2>/dev/null | head -1; jq --version; python3 --version; openssl version; } > "$O/tool-versions.txt"
: > "$O/images.txt"
while IFS='=' read -r k v; do [[ $k == *_IMAGE ]] || continue
  chk "image $v" bash -c "docker image inspect $v >/dev/null 2>&1 || docker pull -q $v"
  echo "$v $(docker image inspect -f '{{.Id}} {{join .RepoDigests ","}}' "$v" 2>/dev/null)" >> "$O/images.txt"
done < security/release-manifest.env
for n in security-net scenario-b_dn-net scenario-b_app-net scenario-b_obs-net; do chk "network $n" docker network inspect $n; done
for c in juice-shop scenario-b-selenium scenario-b-django scenario-b-nginx scenario-b-upf scenario-b-ue; do
  chk "running $c" bash -c "[[ \$(docker inspect -f '{{.State.Running}}' $c) == true ]]"; done
chk juice-is-controlled-target bash -c "[[ \$(docker inspect -f '{{.Config.Image}} {{(index .NetworkSettings.Networks \"security-net\").IPAddress}}' juice-shop) == '$JUICE_IMAGE 10.20.10.20' ]]"
chk juice-reachable net -f -o /dev/null http://juice-shop:3000/
chk selenium-ready bash -c "docker run --rm --network security-net $CURL_IMAGE -sf http://10.20.10.30:4444/status | jq -e .value.ready"
chk selenium-session job --network security-net $CORRELATION_IMAGE python -c \
  "from selenium import webdriver as w; d=w.Remote('http://10.20.10.30:4444',options=w.ChromeOptions()); d.quit()"
chk zap-version job $ZAP_IMAGE zap.sh -cmd -version
chk zap-plans-parse job $CORRELATION_IMAGE python -c \
  "import yaml; p=yaml.safe_load(open('security/zap/plan.yaml')); yaml.safe_load(open('security/zap/baseline.yaml')); assert any(r['id']==40018 for j in p['jobs'] if j['type']=='activeScan-policy' for r in j['policyDefinition']['rules'])"
# ZAP API really answers: short-lived daemon
docker rm -f zap-preflight >/dev/null 2>&1
docker run -d --name zap-preflight --network security-net $ZAP_IMAGE zap.sh -daemon -host 0.0.0.0 -port 8090 -config api.disablekey=true -config 'api.addrs.addr.name=.*' -config api.addrs.addr.regex=true >/dev/null
chk zap-api bash -c "for i in \$(seq 30); do docker run --rm --network container:zap-preflight $CURL_IMAGE -sf http://localhost:8090/JSON/core/view/version/ && exit 0; sleep 3; done; exit 1"
docker rm -f zap-preflight >/dev/null 2>&1

# The capture point must actually see Juice Shop traffic, not merely start
docker rm -f cap-preflight >/dev/null 2>&1
docker run -d --name cap-preflight --network container:juice-shop --cap-add NET_ADMIN --cap-add NET_RAW \
  --volumes-from "$J" -w "$PWD" $CAPTURE_IMAGE capture.sh "$PWD/$O/probe.pcapng" >/dev/null
sleep 3; net -o /dev/null "http://10.20.10.20:3000/rest/products/search?q=preflight"; sleep 2
docker stop cap-preflight >/dev/null; docker rm cap-preflight >/dev/null
chk capture-sees-traffic bash -c "tshark -r '$O/probe.pcapng' -d tcp.port==3000,http -Y 'http.request.uri contains \"q=preflight\"' | grep -q ."

SUR="docker run --rm --user $(id -u):$(id -g) --volumes-from $J -w $PWD -v /etc/suricata/suricata.yaml:/etc/suricata/suricata.yaml:ro --entrypoint suricata $SURICATA_IMAGE"
chk suricata-version $SUR -V
chk suricata-rule-loads $SUR -T -c /etc/suricata/suricata.yaml -S "$PWD/security/ids/rules/scenario-b-local.rules" -l "$PWD/$O"
chk rule-sid-present grep -q 'sid:1000001;' security/ids/rules/scenario-b-local.rules
for f in security/scripts/{correlate,traffic_intel,gate}.py security/selenium/test_juice.py; do chk "script $f" test -s $f; done
chk trivy docker run --rm $TRIVY_IMAGE --version
chk trivy-db docker run --rm -v trivy-cache:/root/.cache/trivy $TRIVY_IMAGE image --download-db-only -q
chk syft docker run --rm $SYFT_IMAGE version

jq -s --arg run "$(basename "$R")" --arg t "$(date -u +%FT%TZ)" \
  '{run_id:$run,time:$t,status:(if all(.[]; .result=="PASS") then "PASS" else "FAIL" end),checks:.}' "$O/checks.jsonl" > "$O/preflight.json"
{ echo "# Preflight $(basename "$R")"; jq -r '"Status: \(.status)\n", (.checks[]|"- \(.result) \(.check)")' "$O/preflight.json"; } > "$O/preflight.md"
exit $FAIL
