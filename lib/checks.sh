# shellcheck shell=bash
# checks.sh - run a stamp's tests: programs of their own, exit code 0 = pass, 77 = does not apply to a cluster of this
# shape, else = fail. A run in which no test applies has shown nothing, and fails.
# Results: a table, .state/CLUSTER/results/*.log, and junit.xml for CI.

check_file() { # the stamp's own tests come first, so that a stamp can replace a common one
  local f
  for f in "$STAMP_DIR/tests/$1.sh" "$ROOT/tests/$1.sh"; do [ ! -x "$f" ] || { echo "$f"; return 0; }; done
  return 1
}

checks_run() {
  local names=("$@") own t f rc t0 dt bad=0 good=0 log verdict out="$STATE/results"
  if [ ${#names[@]} = 0 ]; then
    # shellcheck disable=SC2206
    names=($TESTS)
    for own in "$STAMP_DIR"/tests/*.sh; do
      [ -e "$own" ] || continue
      t="$(basename "$own" .sh)"
      [ -x "$own" ] || die "$own is not executable, so it would not run"
      [[ " ${names[*]} " == *" $t "* ]] || names+=("$t")
    done
  fi
  [ ${#names[@]} -gt 0 ] || die "$STAMP has no tests"
  for t in "${names[@]}"; do check_file "$t" >/dev/null || die "there is no test '$t' (tests/$t.sh, stamps/$STAMP/tests/$t.sh, executable)"; done
  step "$CLUSTER: tests"
  rm -rf "$out"; mkdir -p "$out"; : >"$out/cases"
  for t in "${names[@]}"; do
    f="$(check_file "$t")"; log="$out/$t.log"; t0=$SECONDS; rc=0
    timeout --kill-after=20 "$TEST_TIMEOUT" "$f" >"$log" 2>&1 </dev/null 9>&- || rc=$? # 9: the lock is not for what a test may leave running
    dt=$((SECONDS - t0))
    case "$rc" in 0) verdict=PASS; good=$((good + 1)) ;; 77) verdict=SKIP ;; 124|137) verdict=FAIL; echo "stopped after $TEST_TIMEOUT s (TEST_TIMEOUT)" >>"$log" ;; *) verdict=FAIL ;; esac
    [ "$verdict" != FAIL ] || bad=$((bad + 1))
    printf '%-5s %-22s %4ss  %s\n' "$verdict" "$t" "$dt" "$(grep -v '^[[:space:]]*$' "$log" | tail -1 | cut -c1-110)" >&2
    [ "$verdict" != FAIL ] || { tail -25 "$log" | sed 's/^/      | /' >&2; }
    echo "$verdict $t $dt" >>"$out/cases"
  done
  junit >"$out/junit.xml"
  say "results: $out"
  [ "$good" -gt 0 ] || say "no test passed"
  [ "$bad" = 0 ] && [ "$good" -gt 0 ]
}

# results_failed STAGE SECONDS: what CI is shown when it did not come to the tests.
results_failed() {
  local out="$STATE/results"
  mkdir -p "$out"
  { tail -60 "$STATE/log"; tail -60 "$STATE/deploy.log"; echo "$1 failed"; } >"$out/$1.log" 2>/dev/null || true
  echo "FAIL $1 $2" >"$out/cases"
  junit >"$out/junit.xml"
}

junit() {
  local v t dt
  xml() { tr -d '\000-\010\013\014\016-\037' | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'; }
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo "<testsuite name=\"$STAMP\" tests=\"$(wc -l <"$STATE/results/cases")\" failures=\"$(grep -c ^FAIL "$STATE/results/cases")\" skipped=\"$(grep -c ^SKIP "$STATE/results/cases")\">"
  while read -r v t dt; do
    echo "<testcase classname=\"$STAMP\" name=\"$t\" time=\"$dt\">"
    [ "$v" != SKIP ] || echo "<skipped/>"
    [ "$v" != FAIL ] || echo "<failure message=\"$(tail -1 "$STATE/results/$t.log" | xml)\"/>"
    echo "<system-out>$(tail -200 "$STATE/results/$t.log" | xml)</system-out></testcase>"
  done <"$STATE/results/cases"
  echo "</testsuite>"
}
