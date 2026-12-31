#!/usr/bin/env bash
# Every Slurm node (a pod) registers, a job over all of them runs on each, and its exit code comes back.
. "$(dirname "$0")/lib.sh"
slinky_there
n="$(slinky_nodes)"
got="$(slinky srun -N "$n" --ntasks-per-node=1 hostname | sort -u | wc -l)"
[ "$got" = "$n" ] || fail "srun over $n nodes ran on $got"
rc=0; slinky srun -N1 sh -c 'exit 7' || rc=$?
[ "$rc" = 7 ] || fail "a job that ends with 7 came back as $rc"
echo "$n Slurm nodes ran it, each a pod; exit codes come back"
