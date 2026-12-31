# shellcheck shell=bash
# machines.sh - k3s on machines reached over ssh: the ones in HOSTS, or the ones a Slurm job holds for us (LEASE=slurm).
# The first is the control plane. A machine that has a Kubernetes, or anything of one, is refused and left as it is.
# What is installed is under MACHINE_DIR and MACHINE_DATA and carries this cluster's name; down removes only that.

m_ssh() { # m_ssh HOST CMD...; ssh's words only when it fails to connect
  local h="$1"; shift
  # shellcheck disable=SC2086
  ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR $SSH_OPTS "${SSH_USER:+$SSH_USER@}$h" "$@"
}

# on_machine HOST SCRIPT [NAME=VALUE...]: a script of machines/ as root there. The values go in through stdin, not argv,
# so that the join token is in no process list.
on_machine() {
  local h="$1" script="$2" v; shift 2
  { for v in "$@"; do printf '%s=%q\n' "${v%%=*}" "${v#*=}"; done; cat "$ROOT/machines/$script"; } | m_ssh "$h" 'sudo -n bash -s'
}

# side_by_side FUNCTION HOST...: on all of them at once, each one's words with its name in front; fails if one fails.
side_by_side() {
  local f="$1" h rc=0 pids=() ; shift
  for h in "$@"; do ( set -o pipefail; "$f" "$h" 2>&1 | sed "s/^/$h: /" >&2 ) & pids+=($!); done
  for h in "${pids[@]}"; do wait "$h" || rc=1; done
  return "$rc"
}

machines_up() {
  local HOSTS="$HOSTS"
  if [ "$LEASE" = slurm ]; then lease_up; HOSTS="$(cat "$STATE/hosts")"; fi
  if [ -s "$STATE/machines" ]; then
    say "k3s was put on these machines before; ./testbed down $STAMP first, if it is not whole"
    retry 5 2 m_all_joined || die "not all machines are in the cluster"
    return 0
  fi
  [ -n "$HOSTS" ] || die "$STAMP: name the machines in stamps/$STAMP/local.env (HOSTS=\"a b c\"), or LEASE=slurm"
  # shellcheck disable=SC2206
  local all=($HOSTS) first a url
  first="${all[0]}"; url="https://github.com/k3s-io/k3s"
  printf '%s\n' "${all[@]}" | sort | uniq -d | grep . >&2 && die "$STAMP: a machine is named twice"
  say "checking ${#all[@]} machines"
  side_by_side m_check "${all[@]}" || {
    [ "$LEASE" = slurm ] || rm -f "$STATE/up" "$STATE/settings" # nothing was made, and the list can be corrected
    die "nothing was installed; see above"
  }
  # Only now is anything put there, and from here on `down` has something to look at.
  printf '%s\n' "${all[@]}" >"$STATE/machines"
  for a in $(cat "$STATE"/arch.* | sort -u); do
    local sum="K3S_SHA256_$a" name=k3s; [ "$a" = amd64 ] || name="k3s-$a"
    fetch "$url/releases/download/${K3S_VERSION/+/%2B}/$name" "${!sum}" "$ROOT/.tools/download/k3s-$K3S_VERSION-$a"
  done
  fetch "https://raw.githubusercontent.com/k3s-io/k3s/${K3S_VERSION/+/%2B}/install.sh" "$K3S_INSTALL_SHA256" "$ROOT/.tools/download/k3s-install-$K3S_VERSION.sh"
  side_by_side m_copy "${all[@]}" || die "copying k3s failed"
  on_machine "$first" install.sh ROLE=server CLUSTER="$CLUSTER" DIR="$MACHINE_DIR" DATA="$MACHINE_DATA" ALONE="$([ ${#all[@]} = 1 ] && echo 1)" \
    2>&1 | sed "s/^/$first: /" >&2 || die "the control plane did not come up"
  local ip; ip="$(cat "$STATE/ip.$first")"
  (umask 077
   m_ssh "$first" 'sudo -n cat /etc/rancher/k3s/k3s.yaml' | sed "s|https://127.0.0.1:6443|https://$ip:6443|" >"$KUBECONFIG"
   m_ssh "$first" "sudo -n cat $MACHINE_DATA/k3s/server/node-token" >"$STATE/token")
  local rc=0
  [ ${#all[@]} = 1 ] || side_by_side m_join "${all[@]:1}" || rc=1
  rm -f "$STATE/token"
  [ "$rc" = 0 ] || die "not all machines joined; ./testbed down $STAMP takes back what there is"
  retry 60 2 m_all_joined || die "not all machines are in the cluster"
  # The job may have ended meanwhile, and its nodes had nothing to clean up yet when they were asked to.
  local held=RUNNING i
  if [ "$LEASE" = slurm ]; then for i in 1 2 3 4 5; do held="$(lease_state)"; [ "$held" = unknown ] || break; sleep 2; done; fi
  [ "$held" = RUNNING ] || [ "$held" = unknown ] || die "the Slurm job that held these nodes is over: ./testbed down $STAMP, now, they are somebody else's"
}

m_all_joined() { [ "$(kubectl get nodes --no-headers | grep -c .)" = "$(wc -l <"$STATE/machines")" ]; }

m_check() {
  local h="$1" out rc=0
  out="$(on_machine "$h" check.sh CLUSTER="$CLUSTER" DIR="$MACHINE_DIR" DATA="$MACHINE_DATA" MIN_GB="$MACHINE_MIN_GB" \
    NAME="$([ "$LEASE" != slurm ] || echo "$h")" GPUS="$GPUS")" || rc=$?
  printf '%s\n' "$out" | grep -v '^= '
  [ "$rc" = 0 ] || return 1
  sed -n 's/^= arch //p' <<<"$out" >"$STATE/arch.$h"; sed -n 's/^= ip //p' <<<"$out" >"$STATE/ip.$h"
}

m_copy() {
  local h="$1" a; a="$(cat "$STATE/arch.$h")"
  m_ssh "$h" "sudo -n mkdir -p $MACHINE_DIR/bin && echo $CLUSTER | sudo -n tee $MACHINE_DIR/cluster >/dev/null" &&
    m_ssh "$h" "sudo -n tee $MACHINE_DIR/remove.sh >/dev/null" <"$ROOT/machines/remove.sh" &&
    m_ssh "$h" "sudo -n tee $MACHINE_DIR/k3s-install.sh >/dev/null" <"$ROOT/.tools/download/k3s-install-$K3S_VERSION.sh" &&
    m_ssh "$h" "sudo -n tee $MACHINE_DIR/bin/k3s >/dev/null && sudo -n chmod 0755 $MACHINE_DIR/bin/k3s" <"$ROOT/.tools/download/k3s-$K3S_VERSION-$a" &&
    echo "k3s $K3S_VERSION is there"
}

m_join() {
  local first; first="$(head -1 "$STATE/machines")"
  on_machine "$1" install.sh ROLE=agent CLUSTER="$CLUSTER" DIR="$MACHINE_DIR" DATA="$MACHINE_DATA" \
    URL="https://$(cat "$STATE/ip.$first"):6443" TOKEN="$(cat "$STATE/token")"
}

m_remove() {
  local out rc=0
  out="$(on_machine "$1" remove.sh CLUSTER="$CLUSTER" DIR="$MACHINE_DIR" DATA="$MACHINE_DATA")" || rc=$?
  printf '%s\n' "$out"
  if [ "$rc" = 255 ] && [ -n "${lease_over:-}" ]; then echo "cannot log in any more. The job is over, and a node cleans itself when its job ends; ask its owner if in doubt"; return 0; fi
  [ "$rc" = 0 ] && [[ "${out##*$'\n'}" =~ ^(clean|nothing\ of) ]] # it came to its end, and says so
}

machines_down() {
  local rc=0 lease_over="" # many sites let you log in to a node only while you have a job there
  [ "$LEASE" != slurm ] || [ ! -s "$STATE/lease" ] || [ "$(lease_state)" != gone ] || lease_over=1
  if [ -r "$STATE/machines" ]; then
    # shellcheck disable=SC2046
    if side_by_side m_remove $(tac "$STATE/machines"); then rm -f "$STATE/machines" "$STATE"/arch.* "$STATE"/ip.* "$STATE/token"
    else say "not every machine is clean; a Slurm job that holds them is kept, so that you can look"; return 1; fi
  else say "this folder knows of no machine with $CLUSTER on it. (If another folder made it: run down there.)"; fi
  [ "$LEASE" != slurm ] || lease_down || rc=1
  return "$rc"
}

# --- machines from a Slurm cluster ---------------------------------------------------------------------------------
# An ordinary job holds the nodes, so that Slurm gives them to nobody else and the use is in its books. When the job is
# cancelled or reaches its time limit, each node removes this cluster from itself. A node that crashes or reboots cannot;
# k3s does not start again there, and its files stay until `down`.
lease_up() {
  command -v sbatch >/dev/null || die "LEASE=slurm needs sbatch: run this on a login node of the Slurm cluster"
  [ -n "$LEASE_NODES" ] || die "$STAMP: LEASE_NODES says how many nodes to ask for"
  local job state i
  if [ -s "$STATE/lease" ]; then say "job $(cat "$STATE/lease") was started before; using it"
  else
    # shellcheck disable=SC2086
    job="$(sbatch --parsable --job-name="$CLUSTER" --comment="testbed:$(hostname):$STATE" --nodes="$LEASE_NODES" --ntasks-per-node=1 --exclusive --no-requeue \
      --time="$LEASE_TIME" --signal=TERM@120 --chdir=/tmp --output=/tmp/%x-%j.log $LEASE_ARGS \
      --export="PATH=$PATH,TB_CLUSTER=$CLUSTER,TB_DIR=$MACHINE_DIR,TB_DATA=$MACHINE_DATA" "$ROOT/machines/lease.sbatch")" || die "sbatch refused the job"
    echo "${job%%;*}" >"$STATE/lease"
  fi
  job="$(cat "$STATE/lease")"
  say "job $job: waiting for $LEASE_NODES nodes"
  for ((i = 0; i < LEASE_WAIT; i += 2)); do
    state="$(lease_state)"
    case "$state" in
      RUNNING) break ;;
      gone) rm -f "$STATE/lease"; die "job $job is over already; its words are in /tmp/$CLUSTER-$job.log on its first node" ;;
      *) sleep 2 ;; # waiting, or Slurm did not answer
    esac
  done
  [ "$state" = RUNNING ] || die "job $job is '$state' after $LEASE_WAIT s (LEASE_WAIT): $(squeue -h -j "$job" -o %r 2>&1). ./testbed down $STAMP cancels it"
  scontrol show hostnames "$(squeue -h -j "$job" -o %N)" | tr '\n' ' ' >"$STATE/hosts"
}

# The job's state; `gone` only if Slurm says that there is no such job, `unknown` if it does not answer.
lease_state() {
  local out
  if out="$(squeue -h -j "$(cat "$STATE/lease")" -o %T 2>&1)"; then echo "${out:-gone}"
  elif [[ "$out" == *"Invalid job id"* ]]; then echo gone
  else echo unknown; fi
}

lease_down() {
  local all job what i
  if [ ! -s "$STATE/lease" ]; then
    # The folder may have lost its notes. Its jobs carry its name; those of another folder are not touched.
    all="$(squeue -h --user "$(id -un)" --name "$CLUSTER" -o '%A %k')" || { say "Slurm does not answer; look for a job called $CLUSTER: squeue --me"; return 1; }
    while read -r job what; do
      [ "$what" != "testbed:$(hostname):$STATE" ] || { echo "$job" >"$STATE/lease"; lease_down || return 1; }
    done <<<"$all"
    return 0
  fi
  job="$(cat "$STATE/lease")"
  scancel "$job" 2>/dev/null || true
  for ((i = 0; i < 90; i++)); do
    if [ "$(lease_state)" = gone ]; then rm -f "$STATE/lease" "$STATE/hosts"; say "job $job is over; its nodes are back in Slurm"; return 0; fi
    [ $((i % 15)) != 14 ] || scancel "$job" 2>/dev/null || true
    sleep 1
  done
  say "job $job is still '$(lease_state)': scancel $job"; return 1
}
