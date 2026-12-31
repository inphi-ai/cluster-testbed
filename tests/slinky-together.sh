#!/usr/bin/env bash
# Slurm knows from Topograph which pods share an NVLink domain, and gives a job of that size nodes of one domain.
. "$(dirname "$0")/lib.sh"
slinky_there
n="$(slinky_nodes)"; [ "$DOMAIN_SIZE" -ge 2 ] && [ "$n" -ge $((2 * DOMAIN_SIZE)) ] || skip "it takes two domains with two nodes"
topology() { slinky scontrol show topology; }
known() { [ "$(topology | grep -c 'Nodes=slinky-')" -ge $((n / DOMAIN_SIZE)) ]; }
until_true 240 known || fail "Slurm has no topology from Topograph: $(topology)"
pods="$(kubectl get pods -n slurm -o json)" # a Slurm node is called as its pod's host name
where() { jq -r --arg h "$1" '.items[] | select(.spec.hostname == $h) | .spec.nodeName' <<<"$pods"; }
for s in $(slinky sinfo -h -N -o %N | sort -u); do [ -n "$(domain_of "$(where "$s")")" ] || fail "$s runs on $(where "$s"), which is in no domain"; done
domains() { local s; for s in "$@"; do domain_of "$(where "$s")"; echo; done | sort -u; }
all="$(slinky sinfo -h -N -o %N | sort -u)"
# One node taken, chosen so that the first free ones by name are in different domains: a careless choice would mix them.
busy=""
for b in $all; do
  # shellcheck disable=SC2046
  [ "$(domains $(grep -vx "$b" <<<"$all" | head -"$DOMAIN_SIZE") | wc -l)" = 1 ] || { busy="$b"; break; }
done
[ -n "$busy" ] || skip "whichever node is taken, the next ones by name share a domain"
slinky srun -N1 -w "$busy" --exclusive sleep 60 >/dev/null 2>&1 & trap 'slinky scancel --me >/dev/null 2>&1 || true' EXIT
until_true 30 slinky_idle $((n - 1)) || fail "the first job does not run"
got="$(slinky srun -N "$DOMAIN_SIZE" --exclusive hostname | sort -u | xargs)"
# shellcheck disable=SC2086
[ "$(domains $got | wc -l)" = 1 ] || fail "'$got' are in $(domains $got | xargs)"
# shellcheck disable=SC2086
echo "with $busy taken, $DOMAIN_SIZE nodes in one domain: $got ($(domains $got))"
