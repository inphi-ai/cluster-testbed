# shellcheck shell=bash
# slurm.sh - a Slurm in containers on this machine: real slurmctld, slurmd, munge and jobs. The GPUs exist in Slurm's
# books only. (Slurm on top of Kubernetes is the stamp `slinky`; that one comes from aicr.)

slurm_up() {
  [ "$SLURM" = containers ] || return 0
  local d="$STATE/slurm" c i nodes
  mkdir -p "$d"
  [ -s "$d/munge.key" ] || (umask 077; head -c 1024 /dev/urandom >"$d/munge.key")
  slurm_conf >"$d/slurm.conf"; slurm_topology >"$d/topology.conf"
  echo "NodeName=n[1-$SL_NODES] Name=gpu File=/run/gpus/gpu[0-$((SL_GPUS - 1))]" >"$d/gres.conf"
  # Slurm limits nothing here and tracks processes itself, but loads a cgroup plugin all the same; v1's is the one that
  # asks nothing of a container that may not touch the machine's cgroups.
  echo "CgroupPlugin=cgroup/v1" >"$d/cgroup.conf"
  # The image's name holds what it is made of: a change in slurm/ or in the pins makes another one.
  local image; image="testbed-slurm:$(cat "$ROOT"/slurm/{Dockerfile,entry.sh} <(echo "$UBUNTU_IMAGE $UBUNTU_SNAPSHOT") | sha256sum | cut -c1-12)"
  docker image inspect "$image" >/dev/null 2>&1 || {
    say "building $image"
    docker build -t "$image" --build-arg "BASE=$UBUNTU_IMAGE" --build-arg "SNAPSHOT=$UBUNTU_SNAPSHOT" "$ROOT/slurm" >"$d/build.log" 2>&1 ||
      { tail -20 "$d/build.log" >&2; die "the Slurm image was not built"; }
  }
  docker network inspect "$CLUSTER-slurm" >/dev/null 2>&1 || docker network create "$CLUSTER-slurm" >/dev/null
  docker volume create "$CLUSTER-slurm-home" >/dev/null # one home for all nodes, as jobs expect
  nodes="$(seq -f 'n%g' 1 "$SL_NODES")"
  for c in $nodes ctl; do # the controller last: it looks the nodes' names up as it starts
    docker rm -f "$CLUSTER-slurm-$c" >/dev/null 2>&1 || true
    docker run -d --name "$CLUSTER-slurm-$c" --hostname "$c" --network "$CLUSTER-slurm" --network-alias "$c" --init \
      --label "testbed=$CLUSTER" -v "$d:/testbed:ro" -v "$CLUSTER-slurm-home:/home/user" "$image" "$([ "$c" = ctl ] && echo ctl || echo node)" "$SL_GPUS" >/dev/null
  done
  slurm_idle() { [ "$(slurm_exec sinfo -h -N -o '%N %T' | sort -u | grep -c ' idle$')" = "$SL_NODES" ]; }
  for i in $(seq 1 60); do
    ! slurm_idle 2>/dev/null || break
    [ "$(docker ps -q --filter "label=testbed=$CLUSTER" | wc -l)" = $((SL_NODES + 1)) ] || { sleep 1; break; } # one of them ended
    sleep 1
  done
  slurm_idle || { for c in n1 ctl; do docker logs --tail 12 "$CLUSTER-slurm-$c" >&2 || true; done; die "Slurm's $SL_NODES nodes did not come up"; }
  slurm_exec sinfo >&2
}

slurm_conf() {
  cat <<C
# written by testbed for $CLUSTER
ClusterName=$CLUSTER
SlurmctldHost=ctl
SlurmUser=slurm
AuthType=auth/munge
StateSaveLocation=/var/spool/slurmctld
SlurmdSpoolDir=/var/spool/slurmd
ProctrackType=proctrack/linuxproc
TaskPlugin=task/none
MpiDefault=none
SelectType=select/cons_tres
SelectTypeParameters=CR_Core
GresTypes=gpu
TopologyPlugin=topology/tree
PriorityType=priority/basic
PreemptType=preempt/partition_prio
PreemptMode=REQUEUE
SlurmdParameters=config_overrides
ReturnToService=2
SchedulerParameters=bf_interval=5,sched_interval=5
NodeName=n[1-$SL_NODES] CPUs=$SL_CPUS RealMemory=4096 Gres=gpu:$SL_GPUS State=UNKNOWN
C
  if [ -r "$STAMP_DIR/slurm.conf" ]; then
    sed "s/@@NODES@@/n[1-$SL_NODES]/g" "$STAMP_DIR/slurm.conf" # the stamp's own partitions, limits and so on
  else
    echo "PartitionName=batch Nodes=n[1-$SL_NODES] Default=YES MaxTime=INFINITE PriorityTier=1 State=UP"
    echo "PartitionName=urgent Nodes=n[1-$SL_NODES] MaxTime=INFINITE PriorityTier=10 State=UP"
  fi
}

slurm_topology() { # DOMAIN_SIZE nodes on each leaf switch
  local i last s=0
  for ((i = 1; i <= SL_NODES; i += DOMAIN_SIZE)); do
    last=$((i + DOMAIN_SIZE - 1)); [ "$last" -le "$SL_NODES" ] || last=$SL_NODES
    echo "SwitchName=leaf$s Nodes=n[$i-$last]"; s=$((s + 1))
  done
  echo "SwitchName=top Switches=leaf[0-$((s - 1))]"
}

# As an ordinary user on the controller; TESTBED_SLURM_USER=root for scontrol update and the like.
slurm_exec() {
  [ "$SLURM" = containers ] || die "$STAMP has no Slurm in containers; for Slurm on Kubernetes use kubectl exec into the login pod"
  docker exec -i -u "${TESTBED_SLURM_USER:-user}" -w /home/user -e HOME=/home/user "$CLUSTER-slurm-ctl" "$@"
}

slurm_down() {
  [ "$SLURM" = containers ] || return 0
  local all c rc=0
  all="$(docker ps -aq --filter "label=testbed=$CLUSTER")" || { say "Docker does not answer"; return 1; }
  for c in $all; do docker rm -f -v "$c" >/dev/null || rc=1; done
  ! docker network inspect "$CLUSTER-slurm" >/dev/null 2>&1 || docker network rm "$CLUSTER-slurm" >/dev/null || rc=1
  ! docker volume inspect "$CLUSTER-slurm-home" >/dev/null 2>&1 || docker volume rm "$CLUSTER-slurm-home" >/dev/null || rc=1
  return "$rc"
}

slurm_logs() {
  [ "$SLURM" = containers ] || return 0
  local c
  for c in $(docker ps -a --filter "label=testbed=$CLUSTER" --format '{{.Names}}'); do docker logs "$c" >"$1/$c.txt" 2>&1; done
  { slurm_exec sinfo -N -l; slurm_exec squeue -l; slurm_exec scontrol show node; } >"$1/slurm.txt" 2>&1
}
