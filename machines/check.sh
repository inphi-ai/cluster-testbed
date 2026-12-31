# shellcheck shell=bash disable=SC2154
# check.sh - may Kubernetes be put on this machine? Reads only. Run as root through ssh by lib/machines.sh, which puts
# CLUSTER, DIR, DATA, MIN_GB, NAME and GPUS in front. Lines "= key value" are for the caller.
set -u
bad=0
no() { echo "NO: $*"; bad=1; }

# A scheduler's name for a node can lead to another machine (reused addresses). Ours or nobody's.
if [ -n "$NAME" ] && [ "$(hostname -s)" != "${NAME%%.*}" ]; then
  no "this machine calls itself $(hostname -s), not $NAME: somebody else's, it is not touched"
fi
case "$(uname -m)" in x86_64) echo "= arch amd64" ;; aarch64) echo "= arch arm64" ;; *) no "no k3s for $(uname -m)" ;; esac
ip="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')"
[ -n "$ip" ] || ip="$(hostname -I | cut -d' ' -f1)"
echo "= ip $ip"

if [ -r "$DIR/cluster" ] && [ "$(cat "$DIR/cluster")" != "$CLUSTER" ]; then no "it belongs to the test cluster $(cat "$DIR/cluster")"
elif [ -e "$DIR/cluster" ]; then no "it still has a part of $CLUSTER from before: take that down first"
else
  for p in /usr/local/bin/k3s /usr/bin/kubelet /usr/bin/kubeadm /etc/kubernetes /etc/rancher /var/lib/rancher /var/lib/kubelet /etc/cni/net.d /var/lib/cni /run/containerd/runc/k8s.io "$DIR" "$DATA"; do
    [ ! -e "$p" ] || no "$p is there: a Kubernetes, or the rest of one"
  done
fi
for p in 6443 10250 10248 10256; do
  [ -z "$(ss -Hltn "sport = :$p" 2>/dev/null)" ] || no "port $p is in use"
done
[ "$(stat -fc %T /sys/fs/cgroup)" = cgroup2fs ] || no "cgroup v2 is needed"
command -v systemctl >/dev/null || no "systemd is needed"
command -v iptables >/dev/null || command -v nft >/dev/null || no "iptables or nft is needed"
where="$DATA"; while [ ! -d "$where" ]; do where="$(dirname "$where")"; done
free="$(df -BG --output=avail "$where" | tail -1 | tr -dc 0-9)"
[ "$free" -ge "$MIN_GB" ] || no "$free GB free for $DATA, $MIN_GB are asked for (MACHINE_MIN_GB)"
if [ "$GPUS" = real ]; then
  command -v nvidia-smi >/dev/null && nvidia-smi -L || no "GPUS=real, and nvidia-smi finds none"
  command -v nvidia-container-runtime >/dev/null || no "GPUS=real needs the NVIDIA container toolkit"
fi
[ "$bad" = 0 ] && echo "ok: $(uname -m), $(nproc) CPUs, $(awk '/MemTotal/{printf "%.0f", $2/1048576}' /proc/meminfo) GB, $free GB disk"
exit "$bad"
