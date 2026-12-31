#!/usr/bin/env bash
# A job in the urgent partition takes the place of one in the ordinary partition, which goes back to the queue.
. "$(dirname "$0")/lib.sh"
slurm_test
parts="$(in_slurm sinfo -h -o %R)"
grep -qx urgent <<<"$parts" || skip "this stamp's Slurm has no partition 'urgent'"
low="$(submit -N "$SL_NODES" --exclusive --requeue --wrap 'sleep 600')"
until_true 30 is_state "$low" RUNNING || fail "the ordinary job is $(job_state "$low")"
high="$(submit -p urgent -N1 --exclusive --wrap 'sleep 5')"
until_true 60 is_state "$high" RUNNING || until_true 1 is_state "$high" COMPLETED || fail "the urgent job is $(job_state "$high")"
[ "$(in_slurm scontrol show job "$low" | sed -n 's/.*Restarts=\([0-9]*\).*/\1/p')" -ge 1 ] || is_state "$low" PENDING || fail "the ordinary job is $(job_state "$low"), and was not put back"
echo "the urgent job ran at once; the ordinary one went back to the queue"
