#!/usr/bin/env bash
# Every node is ready and every pod is well.
. "$(dirname "$0")/lib.sh"
nodes="$(kubectl get nodes -o json)" # a cluster that does not answer ends the test here
n="$(jq '.items | length' <<<"$nodes")"; [ "$n" -gt 0 ] || fail "the cluster has no nodes"
bad="$(jq -r '.items[] | select([.status.conditions[] | select(.type == "Ready" and .status == "True")] == []) | .metadata.name' <<<"$nodes")"
[ -z "$bad" ] || fail "not ready: $bad"
look() { pods="$(kubectl get pods -A -o json)" && unwell="$(jq -r '.items[] | select(.status.phase != "Succeeded")
  | select(.status.phase != "Running" or ([.status.containerStatuses[]? | select(.ready | not)] | length > 0))
  | "\(.metadata.namespace)/\(.metadata.name) \(.status.phase) \([.status.containerStatuses[]?.state.waiting.reason // empty] | join(","))"' <<<"$pods")"; }
all_well() { look && [ -z "$unwell" ]; }
until_true 240 all_well || fail "pods that are not well: ${unwell:-the cluster does not answer}"
echo "$n nodes ready, $(jq '.items | length' <<<"$pods") pods well"
