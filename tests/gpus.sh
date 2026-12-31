#!/usr/bin/env bash
# The workers offer their GPUs, a pod gets as many as it asks for, and one that asks for more than a node has waits.
. "$(dirname "$0")/lib.sh"
[ "$GPUS" != none ] || fail "GPUS=none"
nodes="$(gpu_nodes)"; [ -n "$nodes" ] || fail "no node says it has GPUs"
each="$(kubectl get node "$(head -1 <<<"$nodes")" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
for n in $nodes; do
  got="$(kubectl get node "$n" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
  [ "${got:-0}" -gt 0 ] || fail "$n offers no GPU"
done
k8s_test gpus
gpu_job fits 1 "$each" 120; gpu_job toobig 1 $((each + 1)) 60; gpu_job two 1 2 120
until_true 120 n_running fits 1 || fail "a pod with $each GPUs does not run: $(kubectl get events -n "$NS" | tail -3)"
until_true 120 n_running two 1 || fail "a pod with 2 GPUs does not run"
if [ "$GPUS" = mock ]; then # there a device plugin hands out IDs
  for j in "fits $each" "two 2"; do
    read -r job want <<<"$j"
    ids="$(kubectl exec -n "$NS" "job/$job" -- printenv NVIDIA_VISIBLE_DEVICES)"
    [ "$(tr , '\n' <<<"$ids" | sort -u | wc -l)" = "$want" ] || fail "a pod that asks for $want GPUs was given '$ids'"
  done
fi
not_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 5 not_placed || fail "a pod with $((each + 1)) GPUs was placed, and no node has that many"
echo "$(wc -w <<<"$nodes") nodes with $each GPUs; a pod gets the 2 or $each it asks for, and $((each + 1)) are not to be had"
