#!/usr/bin/env bash
# What ran is in the accounting database, with its exit code.
. "$(dirname "$0")/lib.sh"
slinky_there
[ "$(kubectl get accountings.slinky.slurm.net -n slurm -o name 2>/dev/null | wc -l)" -gt 0 ] || skip "this stamp's Slurm has no accounting"
name="testbed-$RANDOM"
slinky srun -N1 -J "$name" sh -c 'exit 3' || true
recorded() { slinky sacct -n -X -P --name="$name" -o State,ExitCode | grep -q '^FAILED|3:0$'; }
until_true 60 recorded || fail "sacct says: $(slinky sacct -X --name="$name" -o JobID,State,ExitCode)"
echo "sacct has the job, as FAILED with exit code 3"
