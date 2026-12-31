#!/usr/bin/env bash
# The workers offer their GPUs, a pod gets the number it asks for, and one that asks for more than a node has waits.
. "$(dirname "$0")/lib.sh"
[ "$GPUS" != none ] || skip "GPUS=none"
nodes="$(gpu_nodes)"; [ -n "$nodes" ] || fail "no node says it has GPUs"
each="$(kubectl get node "$(head -1 <<<"$nodes")" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
for n in $nodes; do
  got="$(kubectl get node "$n" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
  [ "${got:-0}" -gt 0 ] || fail "$n offers no GPU"
done
k8s_test gpus
gpu_job fits 1 "$each" 60; gpu_job toobig 1 $((each + 1)) 60
until_true 120 n_running fits 1 || fail "a pod with $each GPUs does not run: $(kubectl get events -n "$NS" | tail -3)"
not_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 5 not_placed || fail "a pod with $((each + 1)) GPUs was placed, and no node has that many"
echo "$(wc -w <<<"$nodes") nodes with $each GPUs; a whole node can be had, more than a node cannot"
