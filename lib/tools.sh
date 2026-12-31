# shellcheck shell=bash
# tools.sh - the pinned tools, checked against their sums, in .tools/ of this folder.

TOOLS="$ROOT/.tools/bin"

arch() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) echo amd64 ;;
    Linux-aarch64|Linux-arm64) echo arm64 ;;
    *) die "runs on Linux, x86-64 or arm64; this is $(uname -s) $(uname -m)" ;;
  esac
}

# fetch URL SHA256 FILE: download once, and never leave a file that is not the pinned one.
fetch() {
  local url="$1" sum="$2" file="$3"
  if [ -r "$file" ] && echo "$sum  $file" | sha256sum -c --quiet - >/dev/null 2>&1; then return 0; fi
  mkdir -p "$(dirname "$file")"
  curl -fsSL --retry 5 --retry-all-errors -o "$file.part" "$url" || die "download failed: $url"
  echo "$sum  $file.part" | sha256sum -c --quiet - >/dev/null 2>&1 || { rm -f "$file.part"; die "$url is not the pinned file (sha256)"; }
  mv "$file.part" "$file"
}

# tool NAME VERSION URL [FILE IN THE ARCHIVE]
tool() {
  local name="$1" version="$2" url="$3" inside="${4:-}" a sum dl
  a="$(arch)"
  local var; var="$(echo "$name" | tr a-z A-Z)_SHA256_$a"; sum="${!var}"
  dl="$ROOT/.tools/download/$name-$version-$a"
  [ ! -x "$TOOLS/$name" ] || [ "$(cat "$TOOLS/.$name" 2>/dev/null)" != "$sum" ] || return 0
  say "tool: $name $version"
  fetch "$url" "$sum" "$dl"
  mkdir -p "$TOOLS"
  if [ -n "$inside" ]; then
    local tmp; tmp="$(mktemp -d "$ROOT/.tools/x.XXXXXX")"
    tar -xzf "$dl" -C "$tmp" "$inside"
    install -m 0755 "$tmp/$inside" "$TOOLS/$name"
    rm -r "$tmp"
  else install -m 0755 "$dl" "$TOOLS/$name"; fi
  echo "$sum" >"$TOOLS/.$name"
}

tools_up() {
  local a t; a="$(arch)"
  for t in curl tar sha256sum flock timeout setsid pkill; do command -v "$t" >/dev/null || die "$t is needed"; done
  mkdir -p "$ROOT/.tools"
  exec 8>"$ROOT/.tools/busy"; flock 8 # two runs side by side share the tools
  tool jq "$JQ_VERSION" "https://github.com/jqlang/jq/releases/download/jq-$JQ_VERSION/jq-linux-$a"
  if [ "$KUBERNETES" != none ]; then
    tool kubectl "$KUBECTL_VERSION" "https://dl.k8s.io/release/v$KUBECTL_VERSION/bin/linux/$a/kubectl"
    tool helm "$HELM_VERSION" "https://get.helm.sh/helm-v$HELM_VERSION-linux-$a.tar.gz" "linux-$a/helm"
    tool aicr "$AICR_VERSION" "https://github.com/NVIDIA/aicr/releases/download/v$AICR_VERSION/aicr_${AICR_VERSION}_linux_$a.tar.gz" aicr
  fi
  [ "$KUBERNETES" != kind ] || tool kind "$KIND_VERSION" "https://github.com/kubernetes-sigs/kind/releases/download/v$KIND_VERSION/kind-linux-$a"
  if [ "$KUBERNETES" = kind ] || [ "$SLURM" = containers ]; then docker_there; fi
  exec 8>&-
  export PATH="$TOOLS:$PATH"
}

# Docker as this user, or through sudo where that needs no password: then a small `docker` in .tools does it, for kind too.
docker_there() {
  local real shim="$ROOT/.tools/shim"
  real="$(PATH="${PATH//$shim:/}" command -v docker)" || die "Docker is needed (https://docs.docker.com/engine/install/)"
  if "$real" info >/dev/null 2>&1; then return 0; fi
  sudo -n "$real" info >/dev/null 2>&1 || die "Docker does not answer: is it running, and may you use it (group docker, or sudo without a password)?"
  mkdir -p "$shim"
  printf '#!/bin/sh\nexec sudo -n %s "$@"\n' "$real" >"$shim/docker.$$"; chmod +x "$shim/docker.$$"; mv "$shim/docker.$$" "$shim/docker"
  export PATH="$shim:$PATH"
}
