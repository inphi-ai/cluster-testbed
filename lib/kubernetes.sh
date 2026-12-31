# shellcheck shell=bash
# kubernetes.sh - the Kubernetes of a stamp: kind (containers on this machine), machines (k3s over ssh, machines.sh),
# existing (a cluster that is there and stays), or none.

kubernetes_up() {
  case "$KUBERNETES" in
    kind) kind_up ;;
    machines) machines_up ;;
    existing) existing_up ;;
    none) return 0 ;;
  esac
  quietly kubectl wait --for=condition=Ready node --all --timeout=300s
  label_domains
}

kubernetes_down() {
  case "$KUBERNETES" in
    kind) kind_down ;;
    machines) machines_down ;;
    existing) existing_down ;;
    none) ;;
  esac
}

# The nodes that carry work, one per line, always in the same order.
workers() {
  local all some
  all="$(kubectl get nodes -o json)"
  some="$(jq -r '[.items[] | select(.metadata.labels["node-role.kubernetes.io/control-plane"] == null) | .metadata.name][]' <<<"$all" | sort -V)"
  # A cluster of one machine: the control plane does the work too.
  [ -n "$some" ] || some="$(jq -r '.items[].metadata.name' <<<"$all" | sort -V)"
  printf '%s\n' "$some"
}

# Which nodes sit together, so that placement can be tested: DOMAIN_SIZE workers share one NVLink domain, written as the
# label NVIDIA's GPU feature discovery uses. Real GPUs bring their own labels.
label_domains() {
  [ "$KUBERNETES" != existing ] && [ "$GPUS" != real ] && [ "$GPUS" != none ] || return 0
  local n i=0 d
  for n in $(workers); do
    d="domain-$((i / DOMAIN_SIZE))"; i=$((i + 1))
    quietly kubectl label node "$n" --overwrite "nvidia.com/gpu.clique=$d" nvidia.com/gpu.present=true "nvidia.com/gpu.product=simulated-$GPU_MODEL"
    # Topograph (aicr's topology service) wants to know an instance and a region of each node.
    quietly kubectl annotate node "$n" --overwrite "topograph.run/instance=$n" topograph.run/region=testbed
  done
}

# --- kind ---------------------------------------------------------------------------------------------------------
kind_there() { kind get clusters 2>/dev/null | grep -qx -- "$CLUSTER"; }

kind_up() {
  if kind_there; then
    say "$CLUSTER is there already; using it"
    kind export kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG" >&2
    return 0
  fi
  # Each cluster takes about 200 of these from the kernel, and root's programs share one limit. When they are used up, pods
  # fail with "too many open files", those of another cluster on this machine too.
  local have need; have="$(cat /proc/sys/fs/inotify/max_user_instances)"; need=$((512 + 256 * $(kind get clusters 2>/dev/null | wc -l)))
  [ "$have" -ge "$need" ] || say "warning: this kernel gives out $have file watchers, and $need would be safe with what runs here already: sudo sysctl -w fs.inotify.max_user_instances=$need"
  { echo "kind: Cluster"; echo "apiVersion: kind.x-k8s.io/v1alpha4"; echo "nodes:"; echo "- role: control-plane"
    local i; for ((i = 0; i < WORKERS; i++)); do echo "- role: worker"; done; } >"$STATE/kind.yaml"
  say "kind: a control plane and $WORKERS workers"
  quietly kind create cluster --name "$CLUSTER" --image "$KIND_NODE_IMAGE" --config "$STATE/kind.yaml" --kubeconfig "$KUBECONFIG" --wait 300s
  [ "$GPUS" = real ] || kind_hide_gpus
}

# A machine with a real GPU shows its device files in every kind node. A test cluster must not reach that GPU, and the
# simulated ones do not appear beside it. The files go from the node's own /dev (a tmpfs of the container, checked);
# the machine's stay.
kind_hide_gpus() {
  local n
  for n in $(kind get nodes --name "$CLUSTER"); do
    docker exec "$n" sh -c '[ "$(stat -f -c %T /dev)" = tmpfs ] && [ "$(stat -c %d /dev)" != "$1" ] || { ls /dev/nvidia* >/dev/null 2>&1 || exit 0; echo "/dev is not the own one of this node"; exit 1; }
      rm -rf /dev/nvidia*' sh "$(stat -c %d /dev)" >&2 || die "cannot hide the real GPU from $n"
  done
}

kind_down() { ! kind_there || quietly kind delete cluster --name "$CLUSTER" --kubeconfig "$KUBECONFIG"; }

# --- a cluster that is there --------------------------------------------------------------------------------------
existing_up() {
  local from="${KUBECONFIG_FROM:-}"
  [ -n "$from" ] || die "$STAMP: set KUBECONFIG_FROM in stamps/$STAMP/local.env to the kubeconfig of the cluster"
  [ -r "$from" ] || die "$STAMP: cannot read $from"
  (umask 077; KUBECONFIG="$from" kubectl config view --raw --minify --flatten >"$KUBECONFIG")
  say "using the cluster $(kubectl config view -o jsonpath='{.clusters[0].cluster.server}'); this stamp installs into it"
}

# Only what the bundle installed goes; the cluster stays.
existing_down() {
  [ -r "$STATE/releases" ] || return 0
  local ns name rc=0
  while read -r ns name; do
    helm uninstall "$name" -n "$ns" --wait --timeout 5m --ignore-not-found >&2 || rc=1
  done < <(tac "$STATE/releases")
  [ "$rc" != 0 ] || rm -f "$STATE/releases"
  say "the releases are gone; their namespaces, volumes and custom resource definitions stay, look at them before you delete them"
  return "$rc"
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
