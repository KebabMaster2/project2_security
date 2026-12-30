// Scenario B security pipeline. Stage order is a dependency contract; do not reorder.
def stageRun(String name, String script) {
  stage(name) {
    int rc = sh(returnStatus: true, label: name, script: "#!/bin/bash\nset -euo pipefail\n. security/release-manifest.env\n" + script)
    sh "jq -cn --arg s '${name}' --argjson rc ${rc} --arg t \"\$(date -u +%FT%TZ)\" '{stage:\$s,exit_code:\$rc,finished:\$t}' >> \$RUN_DIR/stages.jsonl"
    if (rc != 0) { error("${name} failed (exit ${rc})") }
  }
}

pipeline {
  agent any
  options { timestamps(); disableConcurrentBuilds() }
  parameters { choice(name: 'GATE_MODE', choices: ['REPORT_ONLY', 'ENFORCE'], description: 'Security Gate policy') }
  environment {
    J = 'scenario-b-jenkins'
    TARGET = 'http://10.20.10.20:3000'
  }
  stages {
    stage('Init') {
      steps { script {
        env.RUN_ID = sh(returnStdout: true, script: 'date -u +%Y%m%dT%H%M%SZ').trim() + "-${env.BUILD_NUMBER}"
        env.RUN_DIR = "evidence/${env.RUN_ID}"
        env.ABS = "${env.WORKSPACE}/${env.RUN_DIR}"
        sh 'test ! -e "$RUN_DIR"'
        sh 'for d in zap selenium pcap suricata trivy sbom intel correlation; do mkdir -p "$RUN_DIR/$d"; done'
      } }
    }
    stage('Pipeline') {
      steps { withCredentials([string(credentialsId: 'lab-admin-password', variable: 'LAB_ADMIN_PASSWORD')]) { script {
        stageRun '1E Scenario A acceptance', 'security/scripts/acceptance.sh "$RUN_DIR/scenario-a"'
        stageRun '2A Preflight', 'security/scripts/preflight.sh "$RUN_DIR"'

        stageRun '2B-1 ZAP baseline', '''
          docker run --rm --network security-net --volumes-from $J -e REPORT_DIR="$ABS/zap" $ZAP_IMAGE \
            zap.sh -cmd -autorun "$WORKSPACE/security/zap/baseline.yaml" 2>&1 | tee "$RUN_DIR/zap/baseline.log"
          test -s "$RUN_DIR/zap/zap-baseline.json"'''

        stageRun '2B-2 Selenium', '''
          docker run --rm --network security-net --volumes-from $J -w "$WORKSPACE" -e RUN_ID $CORRELATION_IMAGE \
            python security/selenium/test_juice.py "$RUN_DIR/selenium"'''

        stageRun '2B-3 Start capture', '''
          date +%s.%N > "$RUN_DIR/pcap/window_start"
          docker run -d --name "cap-$RUN_ID" --network container:juice-shop --cap-add NET_ADMIN --cap-add NET_RAW \
            --volumes-from $J $CAPTURE_IMAGE capture.sh "$ABS/pcap/juice-shop-ci-sqli.pcapng"
          sleep 3
          test "$(docker inspect -f '{{.State.Running}}' "cap-$RUN_ID")" = true'''

        stageRun '2B-4 SQLi network positive control', '''
          req() { docker run --rm --network security-net $CURL_IMAGE -sS -o /dev/null -w '%{http_code}\\n' \
                    -H "X-Run-ID: $RUN_ID" -H "X-Traffic-Class: $1" "$TARGET$2"; }
          for q in apple banana juice lemon orange green fruit salad melon carrot eggfruit sticker shirt mask; do
            req benign "/rest/products/search?q=$q" >/dev/null
          done
          req sqli-positive-control '/rest/products/search?q=%27%28' | tee "$RUN_DIR/pcap/positive_control_http_status.txt"'''

        stageRun '2B-5 ZAP targeted SQLi', '''
          cp security/zap/plan.yaml "$RUN_DIR/zap/plan-$RUN_ID.yaml"
          docker run --rm --network security-net --volumes-from $J -e REPORT_DIR="$ABS/zap" $ZAP_IMAGE \
            zap.sh -cmd -autorun "$ABS/zap/plan-$RUN_ID.yaml" 2>&1 | tee "$RUN_DIR/zap/sqli.log"
          jq '[.site[].alerts[] | select(.pluginid=="40018")]' "$RUN_DIR/zap/zap-sqli.json" > "$RUN_DIR/zap/alert-40018.json"
          jq -e 'length >= 1' "$RUN_DIR/zap/alert-40018.json"'''

        stageRun '2C Stop capture and validate PCAP', '''
          docker stop "cap-$RUN_ID"; docker rm "cap-$RUN_ID"
          date +%s.%N > "$RUN_DIR/pcap/window_end"
          P="$RUN_DIR/pcap/juice-shop-ci-sqli.pcapng"
          test -s "$P"
          tshark -r "$P" -d tcp.port==3000,http -Y http.request -T fields -E header=y -E separator=/t -E occurrence=a \
            -e frame.number -e frame.time_epoch -e ip.src -e tcp.srcport -e ip.dst -e tcp.dstport -e tcp.stream \
            -e http.request.method -e http.request.uri -e http.request.line > "$RUN_DIR/pcap/http-requests.tsv"
          grep -F "q=%27%28" "$RUN_DIR/pcap/http-requests.tsv" | grep -F "$RUN_ID" >/dev/null
          grep -F "/rest/user/login" "$RUN_DIR/pcap/http-requests.tsv" >/dev/null
          awk -F'\\t' -v s="$(cat "$RUN_DIR/pcap/window_start")" -v e="$(cat "$RUN_DIR/pcap/window_end")" \
            'NR>1 && ($2<s || $2>e) {bad=1} END {exit bad}' "$RUN_DIR/pcap/http-requests.tsv"'''

        stageRun '2C Suricata offline', '''
          docker run --rm --volumes-from $J -w "$WORKSPACE" \
            -v /etc/suricata/suricata.yaml:/etc/suricata/suricata.yaml:ro --entrypoint suricata $SURICATA_IMAGE \
            -c /etc/suricata/suricata.yaml -S "$WORKSPACE/security/ids/rules/scenario-b-local.rules" \
            -k none -r "$RUN_DIR/pcap/juice-shop-ci-sqli.pcapng" -l "$RUN_DIR/suricata"
          docker run --rm --user 0 --volumes-from $J $CAPTURE_IMAGE chmod -R a+rX "$ABS/suricata"
          test "$(jq -s '[.[]|select(.event_type=="alert" and .alert.signature_id==1000001)]|length' "$RUN_DIR/suricata/eve.json")" -ge 1'''

        stageRun '2C-Advanced Traffic intelligence', '''
          docker run --rm --volumes-from $J -w "$WORKSPACE" $CORRELATION_IMAGE \
            python security/scripts/traffic_intel.py "$RUN_DIR"'''

        stageRun '2D Trivy', '''
          T() { docker run --rm -v trivy-cache:/root/.cache/trivy -v /var/run/docker.sock:/var/run/docker.sock \
                  --volumes-from $J -w "$WORKSPACE" $TRIVY_IMAGE "$@"; }
          T fs --scanners vuln,secret --skip-dirs evidence --format json -q . > "$RUN_DIR/trivy/fs.json"
          T config --skip-dirs evidence --format json -q . > "$RUN_DIR/trivy/config.json"
          for pair in django=telecom-lab-django:0.1 nginx=telecom-lab-nginx:p2 juice-shop=$JUICE_IMAGE; do
            T image --scanners vuln --format json -q "${pair#*=}" > "$RUN_DIR/trivy/image-${pair%%=*}.json"
          done'''

        stageRun '2D Syft SBOM', '''
          for pair in django=telecom-lab-django:0.1 nginx=telecom-lab-nginx:p2 juice-shop=$JUICE_IMAGE; do
            docker run --rm -v /var/run/docker.sock:/var/run/docker.sock $SYFT_IMAGE "docker:${pair#*=}" \
              -o cyclonedx-json -q > "$RUN_DIR/sbom/${pair%%=*}.cdx.json"
          done'''

        stageRun '2E Correlation', '''
          docker run --rm --volumes-from $J -w "$WORKSPACE" $CORRELATION_IMAGE python security/scripts/correlate.py "$RUN_DIR"
          docker run --rm --volumes-from $J -w "$WORKSPACE" $CORRELATION_IMAGE python security/scripts/llm_bundle.py "$RUN_DIR"'''
      } } }
    }
    stage('Evidence archive') {
      steps { archiveArtifacts artifacts: "${env.RUN_DIR}/**", fingerprint: true }
    }
    stage('Security Gate') {
      steps { sh 'docker run --rm --volumes-from $J -w "$WORKSPACE" telecom-lab-correlation:1.0 python security/scripts/gate.py "$RUN_DIR" --mode "$GATE_MODE"' }
    }
  }
  post {
    always {
      sh 'docker rm -f "cap-$RUN_ID" zap-preflight cap-preflight >/dev/null 2>&1 || true'
      archiveArtifacts artifacts: "${env.RUN_DIR}/**", allowEmptyArchive: true, fingerprint: true
    }
  }
}
