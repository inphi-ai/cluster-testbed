# shellcheck shell=bash
# common.sh - words on the screen, and reading a stamp.

say()  { printf '%s\n' "$*" >&2; }
step() { printf '\n== %s\n' "$*" >&2; }
die()  { printf 'testbed: %s\n' "$*" >&2; exit 1; }

# quietly CMD...: its words go to the log of this cluster; when it fails, the last ones come here too.
quietly() {
  local from=0 rc=0
  [ ! -e "$STATE/log" ] || from="$(wc -c <"$STATE/log")"
  echo "+ $*" >>"$STATE/log"
  "$@" >>"$STATE/log" 2>&1 </dev/null || rc=$?
  [ "$rc" = 0 ] || { tail -c "+$((from + 1))" "$STATE/log" | tail -30 | sed 's/^/  | /' >&2; say "(all of it: $STATE/log)"; }
  return "$rc"
}

# retry N SECONDS CMD...: for what is not there yet. The last try's words are shown if none works.
retry() {
  local n="$1" pause="$2" out i; shift 2
  for ((i = 1; i <= n; i++)); do
    if out="$("$@" 2>&1)"; then return 0; fi
    [ "$i" = "$n" ] || sleep "$pause"
  done
  printf '%s\n' "$out" >&2
  return 1
}

# load_stamp NAME: its settings over the defaults, and the names everything of this copy carries.
load_stamp() {
  STAMP="$1"
  STAMP_DIR="$ROOT/stamps/$STAMP"
  [ -r "$STAMP_DIR/stamp.env" ] || die "there is no stamp '$STAMP' (./testbed list)"
  # Every setting a stamp can have, with its default. docs/stamps.md explains them.
  ABOUT="" KUBERNETES=kind WORKERS=4 KUBECONFIG_FROM=""
  # (SL_, because Slurm's own commands read SLURM_NODES, SLURM_GPUS and the like from the environment)
  GPUS=mock GPUS_PER_WORKER=8 GPU_MODEL=h100 DOMAIN_SIZE=2
  SLURM=none SL_NODES=4 SL_GPUS=8 SL_CPUS=16
  HOSTS="" SSH_USER="" SSH_OPTS="" MACHINE_DIR=/opt/testbed MACHINE_DATA=/var/lib/testbed MACHINE_MIN_GB=40
  LEASE="" LEASE_NODES="" LEASE_ARGS="" LEASE_TIME=08:00:00
  TESTS="" TEST_TIMEOUT=300
  # shellcheck source=/dev/null
  . "$ROOT/versions.env"
  # shellcheck source=/dev/null
  . "$STAMP_DIR/stamp.env"
  # What only one person's machine knows (host names, users) stays out of the repository.
  # shellcheck source=/dev/null
  [ ! -r "$STAMP_DIR/local.env" ] || . "$STAMP_DIR/local.env"
  case "$KUBERNETES" in kind|machines|existing|none) ;; *) die "$STAMP: KUBERNETES=$KUBERNETES (kind, machines, existing or none)" ;; esac
  case "$GPUS" in mock|count|real|none) ;; *) die "$STAMP: GPUS=$GPUS (mock, count, real or none)" ;; esac
  case "$SLURM" in containers|none) ;; *) die "$STAMP: SLURM=$SLURM (containers or none)" ;; esac
  [ "$GPUS" != mock ] || [ "$KUBERNETES" = kind ] || [ "$KUBERNETES" = none ] ||
    die "$STAMP: GPUS=mock replaces driver files on a node, which is for throwaway nodes (kind) alone; use GPUS=count"
  CLUSTER="tb-$STAMP${TESTBED_ID:+-$TESTBED_ID}"
  [[ "$CLUSTER" =~ ^[a-z0-9-]{1,40}$ ]] || die "TESTBED_ID: lower-case letters, digits and dashes, and short ('$CLUSTER')"
  STATE="${TESTBED_STATE:-$ROOT/.state}/$CLUSTER"
  export STAMP STAMP_DIR CLUSTER STATE KUBERNETES WORKERS GPUS GPUS_PER_WORKER DOMAIN_SIZE SLURM SL_NODES SL_GPUS SL_CPUS TEST_IMAGE
  export KUBECONFIG="$STATE/kubeconfig" # never the one of the person who runs this
}

need_up() { [ -e "$STATE/up" ] || die "$CLUSTER is not up: ./testbed up $STAMP"; }

# One command at a time for one cluster. `run` starts the others itself and holds the lock for them.
lock_state() {
  mkdir -p "$STATE"
  case "$1" in env|slurm) return 0 ;; esac
  [ "${TESTBED_LOCKED:-}" != "$CLUSTER" ] || return 0
  exec 9>"$STATE/busy"
  flock -n 9 || die "another testbed command works on $CLUSTER"
  export TESTBED_LOCKED="$CLUSTER"
}
