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
gpu_job toobig 1 $((each + 1)) 60
for want in $(printf '%s\n' 1 "$each" | sort -u); do # one after the other: there may be one node only
  gpu_job "gets-$want" 1 "$want" 600
  until_true 120 n_running "gets-$want" 1 || fail "a pod with $want GPUs does not run: $(kubectl get events -n "$NS" | tail -3)"
  if [ "$GPUS" = mock ]; then # there a device plugin hands out IDs
    ids="$(kubectl exec -n "$NS" "job/gets-$want" -- printenv NVIDIA_VISIBLE_DEVICES)"
    [ "$(tr , '\n' <<<"$ids" | sort -u | wc -l)" = "$want" ] || fail "a pod that asks for $want GPUs was given '$ids'"
  fi
  kubectl delete job "gets-$want" -n "$NS" --cascade=foreground >/dev/null
done
not_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 5 not_placed || fail "a pod with $((each + 1)) GPUs was placed, and no node has that many"
echo "$(wc -w <<<"$nodes") nodes with $each GPUs; a pod gets the 1 or $each it asks for, and $((each + 1)) are not to be had"
