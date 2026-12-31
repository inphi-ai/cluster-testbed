#!/usr/bin/env bash
# The KAI scheduler places a group of pods whole or not at all.
. "$(dirname "$0")/lib.sh"
kubectl get crd podgroups.scheduling.run.ai >/dev/null 2>&1 || skip "no KAI scheduler"
n="$(gpu_nodes | wc -l)"; each="$(kubectl get node "$(gpu_nodes | head -1)" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
k8s_test kai-gang
kubectl apply -f - <<Q
apiVersion: scheduling.run.ai/v2
kind: Queue
metadata: {name: testbed}
spec:
  resources: &all
    cpu: {quota: -1, limit: -1, overQuotaWeight: 1}
    memory: {quota: -1, limit: -1, overQuotaWeight: 1}
    gpu: {quota: -1, limit: -1, overQuotaWeight: 1}
Q
trap 'kubectl delete namespace "$NS" --wait=false >/dev/null 2>&1; kubectl delete queues.scheduling.run.ai testbed --wait=false >/dev/null 2>&1 || true' EXIT
group() { # group NAME PODS: that many pods, one whole node each, all or none
  kubectl apply -n "$NS" -f - <<G
apiVersion: scheduling.run.ai/v2alpha2
kind: PodGroup
metadata: {name: $1}
spec: {minMember: $2, queue: testbed}
G
  local i
  for i in $(seq 1 "$2"); do kubectl apply -n "$NS" -f - <<P
apiVersion: v1
kind: Pod
metadata: {name: $1-$i, labels: {job-name: $1, "kai.scheduler/queue": testbed}, annotations: {pod-group-name: $1}}
spec:
  schedulerName: kai-scheduler
  restartPolicy: Never
  terminationGracePeriodSeconds: 1
  containers: [{name: work, image: "$TEST_IMAGE", command: [sleep, "600"], resources: {limits: {nvidia.com/gpu: $each}}}]
P
  done; }
group toobig $((n + 1))
none_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 15 none_placed || fail "$(placed toobig) of $((n + 1)) pods were placed; the group does not fit and none should be"
kubectl delete pod -n "$NS" -l job-name=toobig --wait=true >/dev/null
group fits "$n"
until_true 90 n_running fits "$n" || fail "$(running fits) of $n pods run, and there is room for all: $(kubectl get events -n "$NS" | tail -3)"
echo "$n pods with a whole node each run together; of $((n + 1)) none was placed"
