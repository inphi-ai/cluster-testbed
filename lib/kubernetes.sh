# shellcheck shell=bash
# kubernetes.sh - the Kubernetes of a stamp: kind (containers on this machine), machines (k3s over ssh, machines.sh) or none.

kubernetes_up() {
  case "$KUBERNETES" in
    kind) kind_up ;;
    machines) machines_up ;;
    none) return 0 ;;
  esac
  quietly kubectl wait --for=condition=Ready node --all --timeout=300s
  label_domains
}

kubernetes_down() {
  case "$KUBERNETES" in
    kind) kind_down ;;
    machines) machines_down ;;
    none) ;;
  esac
}

# The nodes that carry work, one per line, always in the same order. No answer, or no node, is a failure.
workers() {
  local all some
  all="$(kubectl get nodes -o json)" || return 1
  some="$(jq -r '[.items[] | select(.metadata.labels["node-role.kubernetes.io/control-plane"] == null) | .metadata.name][]' <<<"$all" | sort -V)"
  # A cluster of one machine: the control plane does the work too.
  [ -n "$some" ] || some="$(jq -r '.items[].metadata.name' <<<"$all" | sort -V)"
  [ -n "$some" ] || { echo "the cluster has no nodes" >&2; return 1; }
  printf '%s\n' "$some"
}

# Which nodes sit together, so that placement can be tested: DOMAIN_SIZE workers share one NVLink domain, written as the
# label NVIDIA's GPU feature discovery uses. Real GPUs bring their own labels.
label_domains() {
  [ "$GPUS" != real ] && [ "$GPUS" != none ] || return 0
  local nodes n i=0 d
  nodes="$(workers)"
  for n in $nodes; do
    d="domain-$((i / DOMAIN_SIZE))"; i=$((i + 1))
    quietly kubectl label node "$n" --overwrite "nvidia.com/gpu.clique=$d" nvidia.com/gpu.present=true "nvidia.com/gpu.product=simulated-$GPU_MODEL"
    # Topograph (aicr's topology service) wants to know an instance and a region of each node.
    quietly kubectl annotate node "$n" --overwrite "topograph.run/instance=$n" topograph.run/region=testbed
  done
}

# --- kind ---------------------------------------------------------------------------------------------------------
kind_there() { # 0 yes, 1 no; anything else ends the command, because "no" would leave a cluster behind
  local all
  all="$(kind get clusters 2>&1)" || die "kind does not answer: $all"
  grep -qx -- "$CLUSTER" <<<"$all"
}

kind_up() {
  if kind_there; then
    say "$CLUSTER is there already; using it"
    # A start that was broken off leaves fewer nodes than the stamp says, and tests on them would show something else.
    [ -s "$KUBECONFIG" ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" = $((WORKERS + 1)) ] || die "$CLUSTER is only half made: ./testbed down $STAMP first"
  else
    # Each cluster takes about 200 of these from the kernel, and root's programs share one limit. When they are used up,
    # pods fail with "too many open files", those of another cluster on this machine too.
    local have need; have="$(cat /proc/sys/fs/inotify/max_user_instances)"; need=$((512 + 256 * $(kind get clusters 2>/dev/null | wc -l)))
    [ "$have" -ge "$need" ] || say "warning: this kernel gives out $have file watchers, and $need would be safe with what runs here already: sudo sysctl -w fs.inotify.max_user_instances=$need"
    { echo "kind: Cluster"; echo "apiVersion: kind.x-k8s.io/v1alpha4"; echo "nodes:"; echo "- role: control-plane"
      local i; for ((i = 0; i < WORKERS; i++)); do echo "- role: worker"; done; } >"$STATE/kind.yaml"
    say "kind: a control plane and $WORKERS workers"
    quietly kind create cluster --name "$CLUSTER" --image "$KIND_NODE_IMAGE" --config "$STATE/kind.yaml" --kubeconfig "$KUBECONFIG" --wait 300s
  fi
  [ "$GPUS" = real ] || kind_hide_gpus
}

# A machine with a real GPU shows its device files in every kind node. A test cluster must not reach that GPU, and the
# simulated ones do not appear beside it. The files go from the node's own /dev (a tmpfs of the container, checked);
# the machine's stay.
kind_hide_gpus() {
  local nodes n
  nodes="$(kind get nodes --name "$CLUSTER" 2>/dev/null)" && [ -n "$nodes" ] || die "kind does not name the nodes of $CLUSTER"
  for n in $nodes; do
    docker exec "$n" sh -c 'ls /dev/nvidia* >/dev/null 2>&1 || exit 0
      [ "$(stat -f -c %T /dev)" = tmpfs ] && [ "$(stat -c %d /dev)" != "$1" ] || { echo "/dev is not the own one of this node"; exit 1; }
      ! grep " /dev/nvidia" /proc/self/mounts || { echo "GPU files are mounted into this node"; exit 1; }
      rm -rf /dev/nvidia*' sh "$(stat -c %d /dev)" >&2 || die "cannot hide the real GPU from $n"
  done
}

kind_down() {
  local all
  all="$(kind get clusters 2>&1)" || { say "kind does not answer: $all"; return 1; }
  ! grep -qx -- "$CLUSTER" <<<"$all" || quietly kind delete cluster --name "$CLUSTER" --kubeconfig "$KUBECONFIG"
}

kubernetes_logs() {
  [ "$KUBERNETES" != none ] && [ -r "$KUBECONFIG" ] || return 0
  local d="$1" ns pod
  kubectl get nodes -o wide >"$d/nodes.txt" 2>&1
  kubectl describe nodes >"$d/nodes-describe.txt" 2>&1
  kubectl get pods -A -o wide >"$d/pods.txt" 2>&1
  kubectl get events -A --sort-by=.lastTimestamp >"$d/events.txt" 2>&1
  # The pods that are not well: what they are, and their last words.
  kubectl get pods -A -o json 2>/dev/null | jq -r '.items[]
    | select(.status.phase != "Succeeded")
    | select(.status.phase != "Running" or ([.status.containerStatuses[]? | select(.ready | not)] | length > 0))
    | "\(.metadata.namespace) \(.metadata.name)"' | head -20 | while read -r ns pod; do
    { kubectl describe pod -n "$ns" "$pod"; kubectl logs -n "$ns" "$pod" --all-containers --prefix --tail=100; } >"$d/pod-$ns-$pod.txt" 2>&1 </dev/null
  done
}
