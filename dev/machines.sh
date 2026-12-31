#!/usr/bin/env bash
#
# machines.sh - containers that stand in for machines, to try the stamp `machines` without any: a login node with a
# Slurm controller, and N nodes with systemd, ssh and sudo that this Slurm hands out.
#
#   dev/machines.sh up [N]        # default 3; prints what to put into stamps/machines/local.env
#   dev/machines.sh login CMD...  # a command on the login node, as an ordinary user; this folder is there as /testbed
#   dev/machines.sh down
#
# They are privileged containers: for a developer's machine or a CI runner that is thrown away, like kind itself.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/versions.env"
name=tb-machines; dir="$ROOT/.state/machines-dev"
if docker info >/dev/null 2>&1; then d=(docker); else d=(sudo -n docker); fi

down() {
  local c
  for c in $("${d[@]}" ps -aq --filter "label=testbed-dev=$name"); do "${d[@]}" rm -f -v "$c" >/dev/null; done
  ! "${d[@]}" network inspect "$name" >/dev/null 2>&1 || "${d[@]}" network rm "$name" >/dev/null
}

up() {
  local n="$1" c i vol
  mkdir -p "$dir"
  [ -s "$dir/key" ] || ssh-keygen -q -t ed25519 -N '' -C testbed-dev -f "$dir/key"
  [ -s "$dir/munge.key" ] || (umask 077; head -c 1024 /dev/urandom >"$dir/munge.key")
  cat >"$dir/slurm.conf" <<C
ClusterName=testbed-dev
SlurmctldHost=login
SlurmUser=slurm
AuthType=auth/munge
StateSaveLocation=/var/spool/slurmctld
SlurmdSpoolDir=/var/spool/slurmd
ProctrackType=proctrack/linuxproc
TaskPlugin=task/none
MpiDefault=none
SlurmdParameters=config_overrides
ReturnToService=2
NodeName=m[1-$n] CPUs=4 RealMemory=4096 State=UNKNOWN
PartitionName=batch Nodes=m[1-$n] Default=YES MaxTime=INFINITE State=UP
C
  echo "CgroupPlugin=cgroup/v1" >"$dir/cgroup.conf"
  "${d[@]}" build -q -t testbed-machine --build-arg "BASE=$UBUNTU_IMAGE" --build-arg "SNAPSHOT=$UBUNTU_SNAPSHOT" "$ROOT/dev/machine" >/dev/null
  down
  "${d[@]}" network create "$name" >/dev/null
  for i in $(seq 1 "$n") login; do
    c="m$i"; [ "$i" != login ] || c=login
    vol=(); [ "$c" != login ] || vol=(-v "$ROOT:/testbed:ro" -v "$dir/state:/state")
    # A volume for the disk: container images cannot be unpacked on a container's own file system.
    "${d[@]}" run -d --name "$name-$c" --hostname "$c" --network "$name" --network-alias "$c" --label "testbed-dev=$name" \
      --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp -v /var/lib/testbed-disk "${vol[@]}" -v "$dir:/shared:ro" testbed-machine >/dev/null
  done
  for i in $(seq 1 60); do
    [ "$(login sinfo -h -N -o %T 2>/dev/null | grep -c idle)" != "$n" ] || break
    [ "$i" -lt 60 ] || { login sinfo -N -l || true; echo "machines.sh: the $n nodes did not come up" >&2; exit 1; }
    sleep 1
  done
  cat <<T
$n machines are up. For the stamp \`machines\`, stamps/machines/local.env:
  HOSTS="$(for i in $(seq 1 "$n"); do "${d[@]}" inspect -f '{{(index .NetworkSettings.Networks "'$name'").IPAddress}}' "$name-m$i"; done | xargs)"
  SSH_USER=user
  SSH_OPTS="-i $dir/key -o UserKnownHostsFile=$dir/known_hosts"
  MACHINE_DATA=/var/lib/testbed-disk/k8s
T
}
login() { "${d[@]}" exec -i -u user -w /testbed "$name-login" "$@"; }

case "${1:-}" in
  up) up "${2:-3}" ;;
  login) shift; login "$@" ;;
  down) down; rm -rf "$dir" ;;
  *) sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 64 ;;
esac
