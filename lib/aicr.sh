# shellcheck shell=bash
# aicr.sh - the tools of a stamp: a recipe and a bundle from NVIDIA aicr, held to the stamp's lock file, then the
# stamp's own apps/.

# aicr_render: recipe.yaml and bundle/ in the state folder. Needs no cluster. The charts are packed into the bundle, so
# that the lock covers what is in them and not only their version. The same input gives the same bytes, on every machine.
aicr_render() {
  [ -r "$STAMP_DIR/aicr.yaml" ] || { say "$STAMP has no aicr.yaml: no tools from aicr"; return 0; }
  mkdir -p "$STATE"
  rm -rf "$STATE/bundle" "$STATE/recipe.yaml" "$STATE/aicr.lock"
  # From the stamp's folder, so that a file named in aicr.yaml is found beside it.
  (cd "$STAMP_DIR" && aicr recipe --config aicr.yaml --output "$STATE/recipe.yaml") >"$STATE/aicr.log" 2>&1 ||
    { cat "$STATE/aicr.log" >&2; die "aicr made no recipe for $STAMP (above)"; }
  retry 3 10 aicr_bundle || die "aicr made no bundle for $STAMP (above)" # again, because it downloads
  (cd "$STATE/bundle" && sha256sum -c --quiet checksums.txt) >&2
  aicr_lock >"$STATE/aicr.lock"
}
aicr_bundle() {
  rm -rf "$STATE/bundle"
  cd "$STAMP_DIR" && aicr bundle --config aicr.yaml --recipe "$STATE/recipe.yaml" --deployer helm --vendor-charts --output "$STATE/bundle"
}

# What is in the bundle, for people (chart, version, where from) and for the machine (one sum over all of it).
aicr_lock() {
  echo "# What aicr installs for the stamp '$STAMP'. Written by ./testbed lock; a run stops when it would install something else."
  echo "aicr $AICR_VERSION"
  awk '/^- chart:/ {c=$3} /^  repository:/ {r=$2} /^  sha256:/ {s=substr($2, 1, 12)} /^  version:/ {print c, $2, r, "sha256:" s}' "$STATE/bundle/provenance.yaml"
  echo "bundle sha256:$(sha256sum "$STATE/bundle/checksums.txt" | cut -d' ' -f1)"
}

aicr_lock_write() { # with --check: only say whether it is the same
  [ -r "$STATE/aicr.lock" ] || return 0
  if diff -u "$STAMP_DIR/aicr.lock" "$STATE/aicr.lock" >&2 2>/dev/null; then say "$STAMP: nothing changed"; return 0; fi
  [ "${1:-}" != --check ] || die "stamps/$STAMP/aicr.lock is not what aicr makes (above); ./testbed lock $STAMP writes it"
  cp "$STATE/aicr.lock" "$STAMP_DIR/aicr.lock"
  say "wrote stamps/$STAMP/aicr.lock; commit it with the change"
}

aicr_install() {
  aicr_render
  [ -d "$STATE/bundle" ] || return 0
  if [ ! -r "$STAMP_DIR/aicr.lock" ]; then
    say "warning: $STAMP has no aicr.lock, so the next run may install other versions: ./testbed lock $STAMP"
  elif ! diff -u "$STAMP_DIR/aicr.lock" "$STATE/aicr.lock" >&2; then
    die "aicr would install something else than stamps/$STAMP/aicr.lock says (above). If that is meant: ./testbed lock $STAMP"
  fi
  # A line for each tool here, everything in the log.
  { rc=0; (cd "$STATE/bundle" && exec bash ./deploy.sh) 2>&1 </dev/null || rc=$?; echo "$rc" >"$STATE/deploy.rc"; } |
    tee "$STATE/deploy.log" | sed -un '/└─/p' >&2
  [ "$(cat "$STATE/deploy.rc")" = 0 ] || { tail -40 "$STATE/deploy.log" | sed 's/^/  | /' >&2; die "aicr's bundle was not installed (all of it: $STATE/deploy.log)"; }
}

# apps/NN-name/: chart.env (CHART, VERSION, NAMESPACE, maybe REPO) with values.yaml, or install.sh, or *.yaml. In order.
apps_install() {
  local d name
  [ "$KUBERNETES" != none ] || return 0
  for d in "$STAMP_DIR"/apps/*/; do
    [ -d "$d" ] || continue
    d="${d%/}"; name="$(basename "$d")"
    say "app: $name"
    if [ -e "$d/chart.env" ]; then
      ( CHART="" VERSION="" REPO="" NAMESPACE="" values=()
        # shellcheck source=/dev/null
        . "$d/chart.env"
        case "$CHART" in ./*) CHART="$d/$CHART" ;; *) [ -n "$VERSION" ] || die "apps/$name/chart.env: VERSION is missing; without it no two runs are the same" ;; esac
        [ -n "$NAMESPACE" ] || die "apps/$name/chart.env: NAMESPACE is missing"
        [ ! -e "$d/values.yaml" ] || values=(-f "$d/values.yaml")
        quietly helm upgrade --install "${name#[0-9]*-}" "$CHART" ${REPO:+--repo "$REPO"} ${VERSION:+--version "$VERSION"} \
          -n "$NAMESPACE" --create-namespace "${values[@]}" --wait --timeout 10m ) || die "apps/$name was not installed"
    elif [ -e "$d/install.sh" ]; then
      [ -x "$d/install.sh" ] || die "apps/$name/install.sh is not executable"
      (cd "$d" && ./install.sh) >&2 </dev/null || die "apps/$name/install.sh failed"
    else quietly kubectl apply -f "$d" || die "apps/$name was not applied"; fi
  done
}
