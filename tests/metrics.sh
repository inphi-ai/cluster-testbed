#!/usr/bin/env bash
# Prometheus is up and its targets answer.
. "$(dirname "$0")/lib.sh"
svc="$(kubectl get svc -A -l app.kubernetes.io/name=prometheus,operated-prometheus=true -o json 2>/dev/null | jq -r '.items[0] // empty | "\(.metadata.namespace) \(.metadata.name)"')"
[ -n "$svc" ] || svc="$(kubectl get svc -A -o json | jq -r '[.items[] | select(.metadata.name | test("prometheus-operated|kube-prometheus-prometheus$"))][0] // empty | "\(.metadata.namespace) \(.metadata.name)"')"
[ -n "$svc" ] || skip "no Prometheus"
read -r ns name <<<"$svc"
targets() { kubectl get --raw "/api/v1/namespaces/$ns/services/$name:9090/proxy/api/v1/targets?state=active"; }
some_up() { [ "$(targets | jq '[.data.activeTargets[] | select(.health == "up")] | length')" -gt 0 ]; }
until_true 180 some_up || fail "Prometheus has no target that answers"
targets | jq -r '.data.activeTargets[] | select(.health != "up") | "down: \(.labels.job) \(.lastError)"' | sort | uniq -c
echo "$(targets | jq -r '[.data.activeTargets[] | select(.health == "up")] | "\(length) targets answer, of \([.[].labels.job] | unique | length) jobs"')"
