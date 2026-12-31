#!/usr/bin/env bash
# Slurm's topology: a job that asks for one switch gets nodes of one switch.
. "$(dirname "$0")/lib.sh"
[ "$SLURM" = containers ] || skip "no Slurm in containers"
[ "$DOMAIN_SIZE" -ge 2 ] && [ "$SL_NODES" -ge $((2 * DOMAIN_SIZE)) ] || skip "it takes two switches with two nodes"
slurm_test
# One node taken on the first switch: the free ones are spread over both, and a careless choice would mix them.
blocker="$(submit -w n1 --exclusive --wrap 'sleep 600')"
until_true 30 is_state "$blocker" RUNNING || fail "the first job is $(job_state "$blocker")"
got="$(in_slurm srun -N "$DOMAIN_SIZE" --switches=1@60 --exclusive hostname | sort -V | xargs)"
switches="$(for n in $got; do echo $(((${n#n} - 1) / DOMAIN_SIZE)); done | sort -u | wc -l)"
[ "$switches" = 1 ] || fail "'$got' hang on $switches switches"
echo "with n1 taken, $DOMAIN_SIZE nodes on one switch: $got"
