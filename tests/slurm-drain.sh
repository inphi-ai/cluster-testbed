#!/usr/bin/env bash
# A drained node gets no jobs, the others do; and it is used again after it is resumed.
. "$(dirname "$0")/lib.sh"
[ "$SLURM" = containers ] || skip "no Slurm in containers"
slurm_test
trap 'as_admin scontrol update nodename=n1 state=resume >/dev/null 2>&1 || true; in_slurm scancel --user=user || true' EXIT
as_admin scontrol update nodename=n1 state=drain reason=test
got="$(in_slurm srun -N $((SL_NODES - 1)) hostname | sort -V | xargs)"
[[ " $got " != *" n1 "* ]] || fail "the drained node n1 got a job"
all="$(submit -N "$SL_NODES" --wrap true)"
stays_true 8 is_state "$all" PENDING || fail "a job over all nodes is $(job_state "$all") with one of them drained"
as_admin scontrol update nodename=n1 state=resume
until_true 60 is_state "$all" COMPLETED || fail "after the resume the job is $(job_state "$all")"
echo "n1 drained: jobs ran on $got; resumed: a job over all nodes ran"
