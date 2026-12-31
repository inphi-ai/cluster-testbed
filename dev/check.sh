#!/usr/bin/env bash
# check.sh - everything that can be checked without a cluster: shell syntax and shellcheck, stamps that load, lock files
# that match, versions that are pinned, and with stand-ins for kubectl and squeue what is hard to see live: that no answer
# is never taken for a good one.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
bad=0; tmp="$(mktemp -d)"; trap 'rm -r "$tmp"' EXIT
ok() { echo "ok    $1"; }
no() { echo "FAIL  $1"; bad=1; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1: got '$2', want '$3'"; fi; }

mapfile -t sh < <(git ls-files -co --exclude-standard | grep -E '\.(sh|sbatch)$|^testbed$')
for f in "${sh[@]}"; do bash -n "$f" || no "$f"; done; ok "syntax of ${#sh[@]} scripts"
( ROOT=$PWD; . versions.env; . lib/common.sh; . lib/tools.sh; mkdir -p .tools
  tool shellcheck "$SHELLCHECK_VERSION" "https://github.com/koalaman/shellcheck/releases/download/v$SHELLCHECK_VERSION/shellcheck-v$SHELLCHECK_VERSION.linux.$(uname -m).tar.gz" "shellcheck-v$SHELLCHECK_VERSION/shellcheck" )
# SC2034: a setting is read in another file than the one that gives it a value.
if .tools/bin/shellcheck -x -S warning -e SC2034 "${sh[@]}"; then ok shellcheck; else no shellcheck; fi
for f in tests/*.sh stamps/*/tests/*.sh; do
  [ -e "$f" ] && [ "$f" != tests/lib.sh ] || continue
  [ -x "$f" ] || no "$f is not executable, so it would not run"
done

one_stamp() { # in a state folder of its own, so that a cluster of this stamp that is up is not disturbed
  if TESTBED_STATE="$tmp/state" ./testbed lock "$1" --check >"$tmp/out.$1" 2>&1; then ok "stamp $1: aicr.lock is what aicr makes"
  else no "stamp $1: $(tail -12 "$tmp/out.$1")"; fi
  ( ROOT=$PWD; . lib/common.sh; load_stamp "$1"
    for t in $TESTS; do [ -x "tests/$t.sh" ] || [ -x "stamps/$1/tests/$t.sh" ] || no "stamp $1 names the test $t, which is not there"; done; exit "$bad" ) || bad=1
  return "$bad"
}
pids=(); for d in stamps/*/; do one_stamp "$(basename "$d")" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p" || bad=1; done

# Every image and chart by its digest or version, every download by its sum.
grep -E '^[A-Z_]*IMAGE=' versions.env | grep -v '@sha256:' && no "an image without a digest" || ok "images by digest"

( # functions; the subshell's own trap is empty, so that it does not remove $tmp
  trap - EXIT
  export ROOT=$PWD; . lib/common.sh; . lib/tools.sh; . lib/kubernetes.sh; . lib/gpus.sh; . lib/slurm.sh; . lib/machines.sh; . lib/checks.sh
  export PATH="$PWD/.tools/bin:$PATH"
  SL_NODES=5 DOMAIN_SIZE=2 STATE="$tmp/s" CLUSTER=tb-x MACHINE_DIR=/opt/x MACHINE_DATA=/var/x; mkdir -p "$STATE"
  is "switches of 5 nodes, 2 on each" "$(slurm_topology | xargs)" "SwitchName=leaf0 Nodes=n[1-2] SwitchName=leaf1 Nodes=n[3-4] SwitchName=leaf2 Nodes=n[5-5] SwitchName=top Switches=leaf[0-2]"
  is "retry gives up" "$(retry 2 0 false 2>/dev/null && echo yes || echo no)" no
  t="$tmp/f"; mkdir "$t"; echo a >"$t/a"
  is "a download with the wrong sum is refused and not kept" "$( (fetch "file://$t/a" 0000 "$t/b") >/dev/null 2>&1 && echo taken || echo refused)$(cd "$t" && echo *)" "refuseda"
  is "one with the right sum is taken" "$( (fetch "file://$t/a" "$(sha256sum "$t/a" | cut -d' ' -f1)" "$t/b") && cat "$t/b")" a
  h=0; side_by_side false one two 2>/dev/null || h=1; is "one failed machine fails the step" "$h" 1

  # remove.sh: not a machine without the mark of this cluster, no odd folders.
  mkdir -p "$t/dir/x"; echo other >"$t/dir/cluster"
  removal() { CLUSTER=mine DIR="$1" DATA="$2" bash <(sed "s|/run/testbed-machine|$tmp/lock|" machines/remove.sh) >/dev/null; echo $?; }
  is "remove.sh leaves another cluster's machine alone" "$(removal "$t/dir" "$t/data")$(cd "$t/dir" && echo *)" "1cluster x"
  is "remove.sh refuses /" "$(removal / /)" 1
  is "remove.sh refuses /opt" "$(removal /opt /var)" 1
  is "remove.sh refuses .." "$(removal /opt/../etc /var/x)" 1
  is "a machine that says it is clean is" "$( (on_machine() { echo "x"; echo "clean"; }; m_remove x >/dev/null && echo clean || echo no) )" clean
  is "a machine that says nothing is not clean" "$( (on_machine() { return 0; }; m_remove x >/dev/null && echo clean || echo no) )" no
  is "a machine that stops half way is not clean" "$( (on_machine() { echo "k3s-uninstall.sh: exit code 1"; }; m_remove x >/dev/null && echo clean || echo no) )" no

  # The lease: only Slurm's own word ends it.
  echo 7 >"$STATE/lease"
  lease() { (f="$1"; squeue() { eval "$f"; }; lease_state); }
  # Nobody else's: a cluster of the same name from another folder is neither used nor taken away.
  (
    kind() { [ "$1 $2" != "get clusters" ] || echo tb-x; echo "$*" >>"$tmp/called"; }; docker() { [ "$1" != ps ] || echo c1; echo "$*" >>"$tmp/called"; }
    squeue() { printf '%s\n' "11 testbed:$(hostname):/somewhere/else" "10 testbed:other-machine:$STATE" "12 testbed:$(hostname):$STATE" "13 testbed:$(hostname):$STATE"; }; scancel() { echo "scancel $1" >>"$tmp/called"; }
    eval "$(sed -n '/^nobody_elses() {/,/^}/p' testbed)"; rm -f "$STATE/lease" "$tmp/called"
    is "another folder's kind cluster stops up" "$( (KUBERNETES=kind SLURM=none; nobody_elses) >/dev/null 2>&1 && echo up || echo stop)" stop
    is "another folder's Slurm stops up" "$( (KUBERNETES=none SLURM=containers; nobody_elses) >/dev/null 2>&1 && echo up || echo stop)" stop
    is "and nothing was removed" "$(grep -cE 'delete|rm' "$tmp/called")" 0
    is "a half-made cluster is not used" "$( (WORKERS=4 KUBECONFIG="$tmp/none"; kind_up) >/dev/null 2>&1 && echo used || echo stop)" stop
    lease_state() { echo gone; }; lease_down 2>/dev/null
    is "a folder without notes finds its own jobs only" "$(grep scancel "$tmp/called" | xargs)" "scancel 12 scancel 13"
    exit "$bad"
  ) || bad=1
  echo 7 >"$STATE/lease"
  is "lease: runs" "$(lease 'echo RUNNING')" RUNNING
  is "lease: no such job" "$(lease 'echo "slurm_load_jobs error: Invalid job id specified"; return 1')" gone
  is "lease: over" "$(lease true)" gone
  is "lease: Slurm does not answer" "$(lease 'echo "Unable to contact slurm controller"; return 1')" unknown

  # A cluster that does not answer.
  mkdir "$tmp/bin"; printf '#!/bin/sh\necho "connection refused" >&2; exit 1\n' >"$tmp/bin/kubectl"; chmod +x "$tmp/bin/kubectl"
  export GPUS=mock SLURM=none TEST_IMAGE=x STAMP=x
  for n in nodes gpus kueue-queue kueue-together kai-gang metrics slinky-job slinky-together slinky-accounting; do
    rc=0; PATH="$tmp/bin:$PATH" timeout 20 "tests/$n.sh" >/dev/null 2>&1 || rc=$?
    case "$rc" in 0|77|124) no "test $n says $rc about a cluster that does not answer" ;; *) ok "test $n is red without a cluster" ;; esac
  done
  is "no nodes is not enough GPUs" "$( (PATH="$tmp/bin:$PATH"; gpus_there >/dev/null 2>&1 && echo there || echo no) )" no

  # A run in which every test is skipped, or one cannot run.
  STAMP_DIR="$tmp/stamp" TESTS=""; mkdir -p "$STAMP_DIR/tests"; printf '#!/bin/sh\nexit 77\n' >"$STAMP_DIR/tests/a.sh"
  is "a test that is not executable stops the run" "$( (checks_run) >/dev/null 2>&1 && echo passed || echo no)" no
  chmod +x "$STAMP_DIR/tests/a.sh"
  is "only skipped tests are no pass" "$( (TEST_TIMEOUT=9; checks_run) >/dev/null 2>&1 && echo passed || echo no)" no
  printf '#!/bin/sh\necho "a < b & c"\n' >"$STAMP_DIR/tests/b.sh"; chmod +x "$STAMP_DIR/tests/b.sh"
  is "one that passes is" "$( (TEST_TIMEOUT=9; checks_run) >/dev/null 2>&1 && echo passed || echo no)" passed
  is "junit.xml can be read" "$(python3 -c 'import sys, xml.dom.minidom as m; print(m.parse(sys.argv[1]).documentElement.getAttribute("tests"))' "$STATE/results/junit.xml" 2>&1)" 2
  exit "$bad"
) || bad=1
exit "$bad"
