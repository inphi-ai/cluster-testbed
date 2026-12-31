# shellcheck shell=bash
# gpus.sh - GPUs for a cluster that has none.
#   mock   NVIDIA's stand-in for the driver on every worker, with NVIDIA's own device plugin reading it: pods are given
#          device IDs as on a real node. Nothing computes.
#   count  each worker only says how many GPUs it has. Enough for a scheduler, and it touches no file on the machine.
#   real   the machines have GPUs and a driver; aicr's bundle brings the GPU operator (switch it on in aicr.yaml).

gpus_up() {
  [ "$KUBERNETES" != none ] || return 0
  case "$GPUS" in
    mock) gpus_mock ;;
    count) gpus_count ;;
    real|none) return 0 ;;
  esac
  say "waiting for $GPUS_PER_WORKER GPUs on every worker"
  retry 40 3 gpus_there || {
    [ "$GPUS" != mock ] || kubectl -n kube-system logs -l app=testbed-device-plugin --tail=3 --prefix >&2 || true
    die "the workers do not offer $GPUS_PER_WORKER GPUs each (above)"
  }
}

gpus_there() {
  local nodes n got rc=0
  nodes="$(workers)" || return 1
  for n in $nodes; do
    got="$(kubectl get node "$n" -o jsonpath='{.status.allocatable.nvidia\.com/gpu}')"
    [ "$got" = "$GPUS_PER_WORKER" ] || { echo "$n offers '${got:-no}' GPUs"; rc=1; }
  done
  return "$rc"
}

gpus_mock() {
  local nodes n
  nodes="$(workers)"
  for n in $nodes; do quietly kubectl label node "$n" --overwrite testbed/gpus=mock; done
  say "simulated GPUs: NVIDIA's stand-in driver and device plugin"
  # Off: what would reach past the node into this machine's kernel (modules), and what only GPU programs need.
  quietly helm upgrade --install nvml-mock "$NVML_MOCK_CHART" -n nvml-mock --create-namespace \
    --set "gpu.profile=$GPU_MODEL" --set "gpu.count=$GPUS_PER_WORKER" --set "image.digest=$NVML_MOCK_IMAGE_DIGEST" \
    --set nodeAgent.rdmaModules.load=false --set nodeAgent.containerRuntime.enabled=false --set nri.enabled=false \
    --set-string 'nodeSelector.testbed/gpus=mock' --wait --timeout 300s
  sed "s|@@IMAGE@@|$DEVICE_PLUGIN_IMAGE|" "$ROOT/lib/device-plugin.yaml" >"$STATE/device-plugin.yaml"
  quietly kubectl apply -f "$STATE/device-plugin.yaml"
  quietly kubectl -n kube-system rollout status daemonset/testbed-device-plugin --timeout=300s
}

gpus_count() {
  local nodes n
  nodes="$(workers)"
  for n in $nodes; do
    quietly kubectl patch node "$n" --subresource=status --type=merge \
      -p "{\"status\":{\"capacity\":{\"nvidia.com/gpu\":\"$GPUS_PER_WORKER\"}}}"
  done
}
