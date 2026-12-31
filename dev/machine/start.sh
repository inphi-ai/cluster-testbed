#!/bin/bash
# start.sh: put the files of dev/machines.sh in place, then hand over to systemd.
set -e
install -d -o user -m 0700 /home/user/.ssh
install -o user -m 0600 /shared/key /home/user/.ssh/id_ed25519
install -o user -m 0600 /shared/key.pub /home/user/.ssh/authorized_keys
install -o munge -g munge -m 0400 /shared/munge.key /etc/munge/munge.key
install -d /etc/slurm; install -m 0644 /shared/{slurm,cgroup}.conf /etc/slurm/
install -d -o slurm -g slurm /var/spool/slurmctld
rm -rf /dev/nvidia* # this container's own /dev; the machine's real GPU is not for tests
systemctl enable munge "$([ "$(hostname)" = login ] && echo slurmctld || echo slurmd)" >/dev/null 2>&1
exec /sbin/init
