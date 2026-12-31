#!/usr/bin/env bash
# Every node is ready and every pod is well.
. "$(dirname "$0")/lib.sh"
bad="$(kubectl get nodes -o json | jq -r '.items[] | select([.status.conditions[] | select(.type == "Ready" and .status == "True")] == []) | .metadata.name')"
[ -z "$bad" ] || fail "not ready: $bad"
unwell() { kubectl get pods -A -o json | jq -r '.items[] | select(.status.phase != "Succeeded")
  | select(.status.phase != "Running" or ([.status.containerStatuses[]? | select(.ready | not)] | length > 0))
  | "\(.metadata.namespace)/\(.metadata.name) \(.status.phase) \([.status.containerStatuses[]?.state.waiting.reason // empty] | join(","))"'; }
all_well() { [ -z "$(unwell)" ]; }
until_true 240 all_well || fail "pods that are not well: $(unwell)"
echo "$(kubectl get nodes --no-headers | wc -l) nodes ready, $(kubectl get pods -A --no-headers | wc -l) pods well"
