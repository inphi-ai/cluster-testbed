# shellcheck shell=bash
# common.sh - words on the screen, reading a stamp, and keeping one cluster to one command.

say()  { printf '%s\n' "$*" >&2; }
step() { printf '\n== %s\n' "$*" >&2; }
die()  { printf 'testbed: %s\n' "$*" >&2; exit 1; }

# quietly CMD...: its words go to the log of this cluster; when it fails, the last ones come here too.
quietly() {
  local from=0 rc=0
  mkdir -p "$STATE"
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

# What describes the cluster itself. `up` writes these down, and every later command goes by what was made, not by what
# stamp.env says by then: otherwise `down` would look in the wrong place, and leave something.
# (SL_, because Slurm's own commands read SLURM_NODES, SLURM_GPUS and the like from the environment.)
SETTINGS=(KUBERNETES WORKERS GPUS GPUS_PER_WORKER GPU_MODEL DOMAIN_SIZE SLURM SL_NODES SL_GPUS SL_CPUS
  HOSTS SSH_USER SSH_OPTS MACHINE_DIR MACHINE_DATA MACHINE_MIN_GB LEASE LEASE_NODES LEASE_ARGS LEASE_TIME)

# load_stamp NAME: its settings over the defaults, and the names everything of this copy carries.
load_stamp() {
  STAMP="$1"
  STAMP_DIR="$ROOT/stamps/$STAMP"
  [ -r "$STAMP_DIR/stamp.env" ] || die "there is no stamp '$STAMP' (./testbed list)"
  # Every setting a stamp can have, with its default. docs/stamps.md explains them.
  ABOUT="" KUBERNETES=kind WORKERS=4
  GPUS=mock GPUS_PER_WORKER=8 GPU_MODEL=h100 DOMAIN_SIZE=2
  SLURM=none SL_NODES=4 SL_GPUS=8 SL_CPUS=16
  HOSTS="" SSH_USER="" SSH_OPTS="" MACHINE_DIR=/opt/testbed MACHINE_DATA=/var/lib/testbed MACHINE_MIN_GB=40
  LEASE="" LEASE_NODES="" LEASE_ARGS="" LEASE_TIME=08:00:00 LEASE_WAIT=600
  TESTS="" TEST_TIMEOUT=600
  # shellcheck source=/dev/null
  . "$ROOT/versions.env"
  # shellcheck source=/dev/null
  . "$STAMP_DIR/stamp.env"
  # What only one person's machine knows (host names, users) stays out of the repository.
  # shellcheck source=/dev/null
  [ ! -r "$STAMP_DIR/local.env" ] || . "$STAMP_DIR/local.env"
  CLUSTER="tb-$STAMP${TESTBED_ID:+-$TESTBED_ID}"
  [[ "$CLUSTER" =~ ^[a-z0-9-]{1,40}$ ]] || die "TESTBED_ID: lower-case letters, digits and dashes, and short ('$CLUSTER')"
  STATE="${TESTBED_STATE:-$ROOT/.state}/$CLUSTER"
  if [ -r "$STATE/settings" ]; then
    [ "$(settings)" = "$(cat "$STATE/settings")" ] ||
      say "note: the settings of $STAMP have changed since its cluster was made; the cluster is still the old one, until down and up"
    # shellcheck source=/dev/null
    . "$STATE/settings"
  fi
  case "$KUBERNETES" in kind|machines|none) ;; *) die "$STAMP: KUBERNETES=$KUBERNETES (kind, machines or none)" ;; esac
  case "$GPUS" in mock|count|real|none) ;; *) die "$STAMP: GPUS=$GPUS (mock, count, real or none)" ;; esac
  case "$SLURM" in containers|none) ;; *) die "$STAMP: SLURM=$SLURM (containers or none)" ;; esac
  case "$LEASE" in slurm|"") ;; *) die "$STAMP: LEASE=$LEASE (slurm, or empty)" ;; esac
  [ "$GPUS" != mock ] || [ "$KUBERNETES" != machines ] ||
    die "$STAMP: GPUS=mock replaces driver files on a node, which is for throwaway nodes (kind) alone; use GPUS=count"
  local d
  for d in "$MACHINE_DIR" "$MACHINE_DATA"; do
    # shellcheck disable=SC2015
    [[ "$d" =~ ^/[A-Za-z0-9_-]+(/[A-Za-z0-9._-]+)+$ ]] && [[ "$d" != *..* ]] || die "$STAMP: '$d' is no folder of its own (MACHINE_DIR, MACHINE_DATA)"
  done
  export STAMP STAMP_DIR CLUSTER STATE KUBERNETES WORKERS GPUS GPUS_PER_WORKER DOMAIN_SIZE SLURM SL_NODES SL_GPUS SL_CPUS TEST_IMAGE
  export KUBECONFIG="$STATE/kubeconfig" # never the one of the person who runs this
}

settings() { local s; for s in "${SETTINGS[@]}"; do printf '%s=%q\n' "$s" "${!s}"; done; }

need_up() { [ -e "$STATE/up" ] || die "$CLUSTER is not up: ./testbed up $STAMP"; }

# One command at a time for one cluster. `run` starts the others itself and holds the lock for them.
lock_state() {
  case "$1" in env|slurm|logs) return 0 ;; esac
  mkdir -p "$STATE"
  [ "${TESTBED_LOCKED:-}" != "$CLUSTER" ] || return 0
  exec 9>"$STATE/busy"
  if ! flock -n 9; then
    [ "$1" = down ] || die "another testbed command works on $CLUSTER"
    say "another testbed command works on $CLUSTER; waiting for it to end"
    flock -w 600 9 || die "it did not end in 10 minutes; stop it first"
  fi
  export TESTBED_LOCKED="$CLUSTER"
}
