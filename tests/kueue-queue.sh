#!/usr/bin/env bash
# Kueue starts a job whole or not at all: with every GPU taken the next one waits, and runs when the first is gone.
. "$(dirname "$0")/lib.sh"
kubectl get crd clusterqueues.kueue.x-k8s.io >/dev/null 2>&1 || skip "no Kueue"
n="$(gpu_nodes | wc -l)"; each="$(kubectl get node "$(gpu_nodes | head -1)" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
k8s_test kueue-queue
kubectl apply -n "$NS" -f - <<<'{"apiVersion": "kueue.x-k8s.io/v1beta2", "kind": "LocalQueue", "metadata": {"name": "queue"}, "spec": {"clusterQueue": "cluster-queue"}}'
q=kueue.x-k8s.io/queue-name=queue
gpu_job first "$n" "$each" 600 $q
until_true 150 n_running first "$n" || fail "the first job ($n x $each GPUs) does not run: $(kubectl get workloads -n "$NS" -o json | jq -c '.items[].status.conditions')"
gpu_job second 2 1 5 $q
none_placed() { [ "$(placed second)" = 0 ]; }
stays_true 10 none_placed || fail "the second job got pods, and there was no GPU for them"
suspended() { [ "$(kubectl get job second -n "$NS" -o jsonpath='{.spec.suspend}')" = true ]; }
suspended || fail "Kueue does not hold the second job"
kubectl delete job first -n "$NS" --cascade=foreground >/dev/null
until_true 120 kubectl wait -n "$NS" job/second --for=condition=Complete --timeout=1s || fail "the second job did not run after the first"
echo "$n pods with $each GPUs each ran together; the next job waited for them, then ran"
