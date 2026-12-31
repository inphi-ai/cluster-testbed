#!/usr/bin/env bash
# Prometheus is up, and everything it is told to watch answers. (aicr's Prometheus watches its own namespace and keeps
# only the series that aicr's tools read. Your own are added with `runtimeMetrics` in aicr.yaml.)
. "$(dirname "$0")/lib.sh"
svc="$(kubectl get svc -A -o json | jq -r '[.items[] | select(.metadata.name == "prometheus-operated")][0] // empty | "\(.metadata.namespace) \(.metadata.name)"')"
[ -n "$svc" ] || fail "no Prometheus"
read -r ns name <<<"$svc"
look() { targets="$(kubectl get --raw "/api/v1/namespaces/$ns/services/$name:9090/proxy/api/v1/targets?state=active")" &&
  down="$(jq -r '.data.activeTargets[] | select(.health != "up") | "\(.labels.job): \(.lastError)"' <<<"$targets")" &&
  up="$(jq '[.data.activeTargets[] | select(.health == "up")] | length' <<<"$targets")"; }
all_up() { look && [ -z "$down" ] && [ "$up" -gt 0 ]; }
until_true 180 all_up || fail "${up:-0} targets answer; these do not: ${down:-?}"
echo "$up targets, all answer: $(jq -r '[.data.activeTargets[].labels.job] | unique | join(", ")' <<<"$targets")"
