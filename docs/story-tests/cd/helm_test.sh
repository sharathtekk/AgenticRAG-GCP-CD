#!/usr/bin/env bash
# Stories 4.4, 6.1, 6.4 and B.2. Destination: tests/helm_test.sh. Renders the charts and checks their safety rules.
source "$(git rev-parse --show-toplevel)/tests/lib.sh"
app() { helm template app "$REPO/helm/app" --set image.registry=reg --set image.tag=abc "$@" 2>&1; }
data() { helm template data "$REPO/helm/data" "$@" 2>&1; }
has() { grep -qE -- "$1" <<<"$out"; }
lacks() { ! has "$1"; }
count() { [ "$(grep -cE -- "$1" <<<"$out")" = "$2" ]; }
fails() { ! "$@" >/dev/null; }

out="$(app)"
check "private by default: no gateway" lacks '^kind: (Gateway|HTTPRoute|Ingress)'
check "private by default: no public service" lacks 'type: (LoadBalancer|NodePort)'
check "the Telegram bot is off" has 'TELEGRAM__ENABLED: "false"'
check "all images use the requested tag" lacks 'image: reg/.*:[^a]'
check "an image tag is required" fails helm template app "$REPO/helm/app" --set image.registry=reg
check "tracing on: Langfuse keys are passed" has 'LANGFUSE__PUBLIC_KEY'
out="$(app --set langfuse.enabled=false)"; check "tracing off: no Langfuse keys" lacks 'LANGFUSE__PUBLIC_KEY'

edge=(--set edge.enabled=true --set edge.domain=example.com)
check "public access is refused without a sign-in client" fails app "${edge[@]}"
out="$(app "${edge[@]}" --set edge.iapClientId=id)"
check "both public services require sign-in" count '^ +clientID: id' 2
check "traffic stays blocked until allowed" lacks 'name: allow-load-balancer'
out="$(app "${edge[@]}" --set edge.iapClientId=id --set edge.allowTraffic=true)"
check "traffic can then be allowed" has 'name: allow-load-balancer'

out="$(data)"
check "inbound traffic is denied by default" has 'name: default-deny-ingress'
check "no database has a public service" lacks 'type: (LoadBalancer|NodePort)'
check "backups stay off without a bucket" lacks '^kind: CronJob'
out="$(data --set backup.bucket=b)"; check "backups run with a bucket" has '^kind: CronJob'
finish
