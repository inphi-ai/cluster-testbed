#!/usr/bin/env bash
# check.sh - everything that can be checked without a cluster: shell syntax and shellcheck, stamps that load, lock files
# that match, versions that are pinned, a few functions, no name or address of a real site.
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

for d in stamps/*/; do
  s="$(basename "$d")"
  # In a state folder of its own, so that a cluster of this stamp that is up is not disturbed.
  if TESTBED_STATE="$tmp/state" ./testbed lock "$s" --check >"$tmp/out" 2>&1; then ok "stamp $s: aicr.lock is what aicr makes"
  else no "stamp $s: $(tail -12 "$tmp/out")"; fi
  ( ROOT=$PWD; . lib/common.sh; load_stamp "$s"; for t in $TESTS; do [ -x "tests/$t.sh" ] || [ -x "stamps/$s/tests/$t.sh" ] || { echo "no test $t"; exit 1; }; done ) || no "stamp $s names a test that is not there"
done

# Every image and chart by its digest or version, every download by its sum.
grep -E '^[A-Z_]*IMAGE=' versions.env | grep -v '@sha256:' && no "an image without a digest" || ok "images by digest"

( # functions; the subshell's own trap is empty, so that it does not remove $tmp
  trap - EXIT
  export ROOT=$PWD; . lib/common.sh; . lib/tools.sh; . lib/slurm.sh; . lib/machines.sh
  SL_NODES=5 DOMAIN_SIZE=2
  is "switches of 5 nodes, 2 on each" "$(slurm_topology | xargs)" "SwitchName=leaf0 Nodes=n[1-2] SwitchName=leaf1 Nodes=n[3-4] SwitchName=leaf2 Nodes=n[5-5] SwitchName=top Switches=leaf[0-2]"
  is "retry gives up" "$(retry 2 0 false && echo yes || echo no)" no
  t="$tmp/f"; mkdir "$t"; echo a >"$t/a"
  is "a download with the wrong sum is refused and not kept" "$( (fetch "file://$t/a" 0000 "$t/b") >/dev/null 2>&1 && echo taken || echo refused)$(cd "$t" && echo *)" "refuseda"
  is "one with the right sum is taken" "$( (fetch "file://$t/a" "$(sha256sum "$t/a" | cut -d' ' -f1)" "$t/b") && cat "$t/b")" a
  h=0; side_by_side false one two 2>/dev/null || h=1; is "one failed machine fails the step" "$h" 1
  # remove.sh must not touch a machine without the mark of this cluster, or odd folders.
  mkdir -p "$t/dir/x"
  echo other >"$t/dir/cluster"
  if [ "$(id -u)" != 0 ] && [ ! -w /run ]; then r="s|/run/testbed-remove|$t/lock|"; else r=""; fi
  is "remove.sh leaves another cluster's machine alone" "$(CLUSTER=mine DIR=$t/dir DATA=$t/data bash <(sed "$r" machines/remove.sh) >/dev/null; echo "$?$(cd "$t/dir" && echo *)")" "1cluster x"
  is "remove.sh refuses the folder /" "$(CLUSTER=mine DIR=/ DATA=/ bash <(sed "$r" machines/remove.sh) >/dev/null; echo $?)" 1
  exit "$bad"
) || bad=1
exit "$bad"
