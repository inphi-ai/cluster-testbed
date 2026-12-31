# shellcheck shell=bash
# lib.sh - what the tests share. A test says what it found in its last line; `fail` is what makes it red.
set -euo pipefail
fail() { echo "FAIL: $*"; exit 1; }
skip() { echo "does not apply: $*"; exit 77; }
# until_true SECONDS CMD...: true as soon as the command is
until_true() { local end=$((SECONDS + $1)); shift; until "$@" >/dev/null 2>&1; do [ $SECONDS -lt $end ] || return 1; sleep 1; done; }
# stays_true SECONDS CMD...: for what must NOT happen; a moment is not enough to see that it does not
stays_true() { local end=$((SECONDS + $1)); shift; while [ $SECONDS -lt $end ]; do "$@" >/dev/null 2>&1 || return 1; sleep 1; done; }

# need_crd NAME WHAT: the stamp names a test because its tool is there. If it is not, that is a failure and no "does not apply";
# and a cluster that does not answer is not one without the tool.
need_crd() {
  local crd; crd="$(kubectl get crd "$1" --ignore-not-found -o name)" || fail "the cluster does not answer"
  [ -n "$crd" ] || fail "$2 is not installed"
}

# --- Kubernetes: jobs in a namespace of the test's own, which goes when the test ends.
k8s_test() {
  NS="testbed-$1"
  kubectl delete namespace "$NS" --ignore-not-found --timeout=120s >/dev/null
  kubectl create namespace "$NS" >/dev/null
  trap 'kubectl delete namespace "$NS" --wait=false >/dev/null 2>&1 || true' EXIT
}
# gpu_job NAME PODS GPUS_EACH SECONDS [LABEL...] - with ANNOTATION (one, for the pods) and SCHEDULER from outside
gpu_job() {
  local name="$1" pods="$2" gpus="$3" secs="$4" l labels=""; shift 4
  for l in "$@"; do labels="$labels${labels:+, }${l%%=*}: \"${l#*=}\""; done
  kubectl apply -n "$NS" -f - <<J
apiVersion: batch/v1
kind: Job
metadata: {name: $name, labels: {$labels}}
spec:
  parallelism: $pods
  completions: $pods
  completionMode: Indexed
  backoffLimit: 0
  template:
    metadata: {labels: {$labels}, annotations: {${ANNOTATION:-}}}
    spec:
      restartPolicy: Never
      terminationGracePeriodSeconds: 1
      ${SCHEDULER:+schedulerName: $SCHEDULER}
      containers:
        - name: work
          image: $TEST_IMAGE
          command: [sleep, "$secs"]
          resources: {limits: {nvidia.com/gpu: $gpus}}
J
}
pods_of() { kubectl get pods -n "$NS" -l "job-name=$1" -o json; }
placed() { pods_of "$1" | jq -r '[.items[] | select(.spec.nodeName)] | length'; }       # pods that have a node
running() { pods_of "$1" | jq -r '[.items[] | select(.status.phase == "Running")] | length'; }
n_running() { [ "$(running "$1")" = "$2" ]; }
domain_of() { kubectl get node "$1" -o jsonpath='{.metadata.labels.nvidia\.com/gpu\.clique}'; }
domains_of() { local n; for n in $(pods_of "$1" | jq -r '.items[].spec.nodeName' | sort -u); do domain_of "$n"; echo; done | sort -u; }
gpu_nodes() { kubectl get nodes -l nvidia.com/gpu.present=true -o name | cut -d/ -f2 | sort -V; }

# --- Slurm in containers
in_slurm() { "$ROOT/testbed" slurm "$STAMP" "$@"; }
as_admin() { TESTBED_SLURM_USER=root in_slurm "$@"; }
job_state() { in_slurm scontrol show job "$1" 2>/dev/null | sed -n 's/.*JobState=\([A-Z_]*\).*/\1/p'; }
is_state() { [ "$(job_state "$1")" = "$2" ]; }
submit() { in_slurm sbatch --parsable --output=/dev/null "$@"; }
slurm_test() {
  [ "$SLURM" = containers ] || fail "this stamp has no Slurm in containers"
  in_slurm scancel --user=user
  until_true 30 no_jobs || fail "old jobs do not end"
  trap 'in_slurm scancel --user=user || true' EXIT
}
no_jobs() { [ -z "$(in_slurm squeue -h -t R,PD,CG)" ]; }

# --- Slurm on Kubernetes (Slinky): commands run in the login pod
slinky_there() {
  need_crd nodesets.slinky.slurm.net Slinky
  # An upgrade replaces Slurm's nodes one by one, and helm does not wait for that.
  until_true 400 slinky_settled || fail "not every Slurm node is new and idle: $(slinky sinfo -h -N -o '%N %T, %E' | sort -u | xargs)"
}
slinky_settled() {
  kubectl get nodesets.slinky.slurm.net -n slurm -o json | jq -e '[.items[] | .status.observedGeneration == .metadata.generation
    and .status.updatedReplicas == .spec.replicas and .status.availableReplicas == .spec.replicas] | all' && slinky_idle "$(slinky_nodes)"
}
slinky() { kubectl exec -i -n slurm deploy/slinky-slurm-login-slinky -c login -- "$@"; }
slinky_idle() { [ "$(slinky sinfo -h -N -o '%N %T' | sort -u | grep -c ' idle$')" = "$1" ]; }
slinky_nodes() { kubectl get nodesets.slinky.slurm.net -n slurm -o json | jq '[.items[].spec.replicas] | add'; }
