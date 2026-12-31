#!/bin/bash
# lease.sbatch - hold these nodes until the job is cancelled. Submitted by lib/machines.sh; it needs no shared folder.
# k3s runs under systemd, outside this job, so each node takes it away itself when the job ends. That runs under
# systemd too, because Slurm gives a cancelled job only a few seconds. (The file is named, not its text handed over:
# systemd would replace what looks like a variable in it.)
srun --kill-on-bad-exit=0 bash -c '
  end() {
    trap - TERM INT EXIT
    [ ! -e "$TB_DIR/cluster" ] || sudo -n systemd-run --quiet --collect --setenv=CLUSTER="$TB_CLUSTER" --setenv=DIR="$TB_DIR" --setenv=DATA="$TB_DATA" \
      bash "$TB_DIR/remove.sh"
    exit 0
  }
  trap end TERM INT EXIT
  echo "$(hostname -s) is held"
  while :; do sleep 3600 & wait $!; done'
