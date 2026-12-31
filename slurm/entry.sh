#!/bin/bash
# entry.sh ctl|node GPUS: munge, then the daemon of this container in the foreground.
set -e
install -o munge -g munge -m 0400 /testbed/munge.key /etc/munge/munge.key
install -d -o munge -g munge -m 0755 /run/munge
install -d /etc/slurm /var/spool/slurmd
install -m 0644 /testbed/{slurm,gres,cgroup,topology}.conf /etc/slurm/
su -s /bin/sh munge -c /usr/sbin/munged
case "$1" in
  ctl)
    chown user:user /home/user
    install -d -o slurm -g slurm /var/spool/slurmctld /var/log/slurm
    exec /usr/sbin/slurmctld -D ;;
  node)
    # Slurm wants a device file for each GPU it hands out: these are all /dev/null under another name.
    install -d /run/gpus; for ((i = 0; i < $2; i++)); do mknod -m 0666 "/run/gpus/gpu$i" c 1 3; done
    exec /usr/sbin/slurmd -D -N "$(hostname -s)" ;;
esac
