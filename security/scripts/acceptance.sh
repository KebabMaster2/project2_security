#!/usr/bin/env bash
# Phase 1E: Scenario A acceptance over the real 5G path. Usage: acceptance.sh OUTDIR  (needs LAB_ADMIN_PASSWORD)
set -uo pipefail
OUT="${1:?outdir}"; mkdir -p "$OUT"; : > "$OUT/checks.jsonl"; FAIL=0
: "${LAB_ADMIN_PASSWORD:?}"
T=scenario-b-tools; B=https://10.20.6.20
ue()   { docker exec "$T" "$@"; }
c()    { ue curl -sS --max-time 10 --interface uesimtun0 --cacert /etc/telecom-lab/ca.crt "$@"; }
code() { c -o /dev/null -w '%{http_code}' "$@"; }
check(){ local n="$1" exp="$2" got="$3" r=PASS; [[ "$got" == "$exp" ]] || { r=FAIL; FAIL=1; }
         jq -cn --arg n "$n" --arg e "$exp" --arg g "$got" --arg r "$r" '{check:$n,expected:$e,observed:$g,result:$r}' >> "$OUT/checks.jsonl"
         echo "$r  $n (expected $exp, got $got)"; }

ue ip addr show uesimtun0 > "$OUT/uesimtun0.txt" 2>&1
ue ip route get 10.20.6.20 > "$OUT/route.txt" 2>&1
check "route-via-pdu" yes "$(grep -q 'dev uesimtun0' "$OUT/route.txt" && echo yes || echo no)"
check "django-not-on-dn-net" 1 "$(docker inspect scenario-b-django | jq '.[0].NetworkSettings.Networks|length')"
check "django-health" healthy "$(docker inspect -f '{{.State.Health.Status}}' scenario-b-django)"
check "http-redirect" 301 "$(code http://10.20.6.20/)"
for v in 1.2 1.3; do
  c -v --tlsv$v --tls-max $v -o /dev/null $B/health/ > "$OUT/tls$v.txt" 2>&1
  check "tls-$v" yes "$(grep -q "SSL connection using TLSv$v" "$OUT/tls$v.txt" && echo yes || echo no)"
done
for p in / /health/ /api/status/ /search/; do check "public $p" 200 "$(code $B$p)"; done
for p in /profile/ /feedback/; do check "anonymous $p" 302 "$(code $B$p)"; done
c -D - -o /dev/null $B/health/ > "$OUT/headers.txt"
for h in 'strict-transport-security: max-age=3600' 'x-frame-options: DENY' 'x-content-type-options: nosniff' 'referrer-policy: same-origin'; do
  check "header ${h%%:*}" yes "$(tr -d '\r' < "$OUT/headers.txt" | grep -qi "^$h$" && echo yes || echo no)"
done

J=/tmp/jar; ue rm -f $J
tok() { ue awk '$6=="csrftoken"{print $7}' $J; }
c -c $J -b $J -o /dev/null $B/accounts/login/
c -c $J -b $J -D - -o /dev/null -H "Referer: $B/accounts/login/" --data-urlencode "csrfmiddlewaretoken=$(tok)" \
  -d username=securityadmin --data-urlencode "password=$LAB_ADMIN_PASSWORD" $B/accounts/login/ > "$OUT/login_headers.txt"
grep -i '^set-cookie' "$OUT/login_headers.txt" | sed -E 's/(sessionid|csrftoken)=[^;]+/\1=<redacted>/' > "$OUT/cookies.txt"
grep -v -i '^set-cookie' "$OUT/login_headers.txt" > "$OUT/l" && mv "$OUT/l" "$OUT/login_headers.txt"
S="$(grep -i 'sessionid=' "$OUT/cookies.txt")"
for a in Secure HttpOnly SameSite=Lax; do check "session-cookie $a" yes "$(grep -qi "$a" <<<"$S" && echo yes || echo no)"; done
check "csrf-cookie Secure" yes "$(grep -i 'csrftoken=' "$OUT/cookies.txt" | grep -qi secure && echo yes || echo no)"
check "authenticated /profile/" 200 "$(code -b $J $B/profile/)"
check "authenticated /feedback/" 200 "$(code -b $J $B/feedback/)"
check "csrf-valid POST" 200 "$(code -b $J -H "Referer: $B/feedback/" --data-urlencode "csrfmiddlewaretoken=$(tok)" -d message=ok $B/feedback/)"
check "csrf-missing POST" 403 "$(code -b $J -H "Referer: $B/feedback/" -d message=ok $B/feedback/)"
ue rm -f $J
CRT=/opt/lab/server.crt; [[ -f $CRT ]] || CRT="$(dirname "$0")/../../secrets/tls/server.crt"
openssl x509 -in "$CRT" -noout -subject -issuer -dates -ext subjectAltName > "$OUT/certificate.txt" 2>/dev/null \
  || c -v -o /dev/null $B/health/ 2>&1 | grep -E 'subject|issuer|date|matched' > "$OUT/certificate.txt"
jq -s '{passed: (map(select(.result=="PASS"))|length), failed: (map(select(.result=="FAIL"))|length), checks: .}' "$OUT/checks.jsonl" > "$OUT/acceptance.json"
exit $FAIL
