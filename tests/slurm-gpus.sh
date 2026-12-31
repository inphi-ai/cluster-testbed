#!/usr/bin/env bash
# GPUs are counted: a job gets the number it asks for, the next waits while they are taken, too many are refused.
. "$(dirname "$0")/lib.sh"
slurm_test
got="$(in_slurm srun -N1 --gres=gpu:2 sh -c 'echo $CUDA_VISIBLE_DEVICES')"
[ "$got" = 0,1 ] || fail "a job with 2 GPUs sees '$got'"
all="$(submit -N "$SL_NODES" --gres="gpu:$SL_GPUS" --wrap 'sleep 600')"
until_true 30 is_state "$all" RUNNING || fail "a job with every GPU is $(job_state "$all")"
next="$(submit -N1 --gres=gpu:1 --wrap 'sleep 1')"
stays_true 8 is_state "$next" PENDING || fail "a job got a GPU, and all were taken"
in_slurm scancel "$all"
until_true 60 is_state "$next" COMPLETED || fail "the waiting job is $(job_state "$next") after the GPUs are free"
if words="$(submit -N1 --gres="gpu:$((SL_GPUS + 1))" --wrap true 2>&1)"; then fail "a job with more GPUs than a node has was taken"; fi
[[ "$words" == *"node configuration is not available"* ]] || fail "sbatch failed, and not because of the GPUs: $words"
echo "2 GPUs are 2 GPUs; with all $((SL_NODES * SL_GPUS)) taken a job waits, then runs; $((SL_GPUS + 1)) on one node are refused"
