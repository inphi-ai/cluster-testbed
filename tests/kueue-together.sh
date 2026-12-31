#!/usr/bin/env bash
# Kueue's topology: a job that must stay in one NVLink domain does, and one that is too big for any domain waits, though
# the cluster as a whole has room for it.
. "$(dirname "$0")/lib.sh"
kubectl get crd topologies.kueue.x-k8s.io >/dev/null 2>&1 || skip "no Kueue with topologies"
each="$(kubectl get node "$(gpu_nodes | head -1)" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
size="$(for n in $(gpu_nodes); do domain_of "$n"; echo; done | sort | uniq -c | sort -rn | awk 'NR==1{print $1}')"
[ "$size" -ge 2 ] && [ "$(gpu_nodes | wc -l)" -gt "$size" ] || skip "it takes two domains, one of them with two nodes"
level=accelerator.topograph.run/domain
labelled() { [ "$(kubectl get nodes -l "$level" -o name | wc -l)" = "$(gpu_nodes | wc -l)" ]; }
until_true 180 labelled || fail "Topograph did not label the nodes with $level"
k8s_test kueue-together
kubectl apply -n "$NS" -f - <<<'{"apiVersion": "kueue.x-k8s.io/v1beta2", "kind": "LocalQueue", "metadata": {"name": "queue"}, "spec": {"clusterQueue": "cluster-queue"}}'
export ANNOTATION="kueue.x-k8s.io/podset-required-topology: $level"
q=kueue.x-k8s.io/queue-name=queue; gpus=$((each / 2 + 1)) # more than half a node, so that each pod needs its own
gpu_job fits "$size" "$gpus" 600 $q
until_true 150 n_running fits "$size" || fail "a job for one domain does not run: $(kubectl get workloads -n "$NS" -o json | jq -c '.items[].status.conditions')"
[ "$(domains_of fits | wc -l)" = 1 ] || fail "its pods are in $(domains_of fits | xargs)"
at="$(domains_of fits)"
kubectl delete job fits -n "$NS" --cascade=foreground >/dev/null
gpu_job toobig $((size + 1)) "$gpus" 5 $q
none_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 15 none_placed || fail "a job of $((size + 1)) nodes was started, and no domain has more than $size"
unset ANNOTATION
gpu_job anywhere $((size + 1)) "$gpus" 1 $q
until_true 120 kubectl wait -n "$NS" job/anywhere --for=condition=Complete --timeout=1s || fail "the same job without the condition does not run either, so the wait above proves nothing"
echo "$size nodes together in $at; $((size + 1)) nodes wait, and run when they may be apart"
