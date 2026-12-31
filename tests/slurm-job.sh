#!/usr/bin/env bash
# A job over all nodes runs on each of them, and its exit code comes back.
. "$(dirname "$0")/lib.sh"
[ "$SLURM" = containers ] || skip "no Slurm in containers"
slurm_test
got="$(in_slurm srun -N "$SL_NODES" --ntasks-per-node=1 hostname | sort -V | xargs)"
want="$(seq -f 'n%g' 1 "$SL_NODES" | xargs)"
[ "$got" = "$want" ] || fail "srun ran on '$got', not on '$want'"
rc=0; in_slurm srun -N1 sh -c 'exit 7' || rc=$?
[ "$rc" = 7 ] || fail "a job that ends with 7 came back as $rc"
echo "$SL_NODES nodes ran it; exit codes come back"
