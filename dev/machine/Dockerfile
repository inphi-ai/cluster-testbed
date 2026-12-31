# A container that behaves like a machine: systemd, ssh, sudo, and the Slurm of ../../slurm. For trying the stamp `machines` without machines (dev/machines.sh).
ARG BASE=ubuntu:24.04
FROM ${BASE}
ARG SNAPSHOT
RUN apt-get update -q && apt-get install -y -q --no-install-recommends ca-certificates \
 && apt-get update -q --snapshot "$SNAPSHOT" \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends --snapshot "$SNAPSHOT" \
      systemd systemd-sysv dbus openssh-server openssh-client sudo iptables iproute2 procps curl kmod \
      slurmctld slurmd slurm-client slurm-wlm-basic-plugins munge \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --create-home --shell /bin/bash user && echo 'user ALL=(ALL) NOPASSWD:ALL' >/etc/sudoers.d/user \
 # What would reach through to the kernel of the machine these run on.
 && systemctl mask systemd-udevd.service systemd-udev-trigger.service systemd-udevd-kernel.socket systemd-udevd-control.socket \
      systemd-modules-load.service systemd-sysctl.service systemd-binfmt.service proc-sys-fs-binfmt_misc.automount \
      sys-kernel-debug.mount sys-kernel-tracing.mount sys-kernel-config.mount sys-fs-fuse-connections.mount \
      systemd-logind.service systemd-timesyncd.service systemd-resolved.service systemd-networkd.service getty.target console-getty.service \
 && systemctl disable slurmctld slurmd munge && systemctl enable ssh
COPY start.sh /start.sh
STOPSIGNAL SIGRTMIN+3
CMD ["/bin/bash", "/start.sh"]
