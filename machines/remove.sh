# shellcheck shell=bash disable=SC2154
# remove.sh - take the test cluster CLUSTER off this machine: k3s's own uninstaller, then what it leaves. Run as root
# through ssh, or by the node itself when its Slurm job ends (lease.sbatch). CLUSTER, DIR and DATA come from outside.
# A machine without this cluster's mark is not touched. The last line is "clean" or "nothing of ...", or it did not work.
set -u
for v in CLUSTER DIR DATA; do eval "[ -n \"\${$v:-}\" ]" || { echo "$v is not set"; exit 1; }; done
case "$DIR:$DATA" in *..*) echo "refusing the folders $DIR and $DATA"; exit 1 ;; /?*/?*:/?*/?*) ;; *) echo "refusing the folders $DIR and $DATA"; exit 1 ;; esac
exec 9>/run/testbed-machine; flock 9 # the job's end, `down` and an install that still runs may all come here
if [ ! -e "$DIR/cluster" ]; then rm -f /run/testbed-machine; echo "nothing of a test cluster here"; exit 0; fi
if [ "$(cat "$DIR/cluster")" != "$CLUSTER" ]; then echo "this machine belongs to $(cat "$DIR/cluster"), not to $CLUSTER: not touched"; exit 1; fi
# Its uninstaller ends the containers of the data folder it is told, and of /var/lib/rancher/k3s if it is told none.
export K3S_DATA_DIR="$DATA/k3s"
# It also takes back the routes this machine advertises in Tailscale, which are not from us.
[ ! -e "$DIR/bin/k3s-killall.sh" ] || sed -i 's/tailscale set --advertise-routes=/:/' "$DIR/bin/k3s-killall.sh"
for u in k3s-uninstall.sh k3s-agent-uninstall.sh; do
  [ ! -x "$DIR/bin/$u" ] || timeout 240 "$DIR/bin/$u" >"$DIR/remove.log" 2>&1 </dev/null || { echo "$u: exit code $?"; tail -3 "$DIR/remove.log"; }
done
ours() { ps -eo pid=,args= | awk -v d="$DATA/k3s/" 'index($2, d) == 1 {print $1}'; } # programs started from the data folder
for p in $(ours); do kill -9 "$p" 2>/dev/null; done
systemctl daemon-reload; systemctl reset-failed 'k3s*' 2>/dev/null
# check.sh found none of these before the install, so they are ours.
for m in $(awk -v d="$DATA" '$2 ~ "^(/run/k3s|/var/lib/kubelet)(/|$)" || index($2, d "/") == 1 {print $2}' /proc/self/mounts | sort -r); do umount -l "$m" 2>/dev/null; done
rm -rf --one-file-system /etc/rancher /var/lib/rancher /var/lib/kubelet /var/lib/cni /etc/cni/net.d /run/k3s /run/flannel /run/containerd/runc/k8s.io "$DATA/k3s"
# The machine's own containerd may have been started for the first time since: then the folder is in use.
if [ -e "$DIR/no-containerd-before" ] && ! systemctl is-active --quiet containerd && ! systemctl is-active --quiet docker; then rm -rf --one-file-system /run/containerd; fi
rmdir "$DATA" /etc/cni 2>/dev/null # if empty
# The kernel settings that k3s changed go back to what they were.
for turn in 1 2; do # twice, because setting one (ip_forward) changes others
  [ -s "$DIR/sysctl-before" ] || break
  while IFS= read -r line; do
    k="${line%% = *}"; v="${line#* = }"
    now="$(sysctl -n "$k" 2>/dev/null)" || continue # its kernel module is gone
    [ "$now" = "$v" ] || sysctl -qw "$k=$v" 2>/dev/null || [ "$turn" = 1 ] || echo "could not set $k back to $v"
  done <"$DIR/sysctl-before"
done
left=""
for p in /etc/rancher /var/lib/kubelet /var/lib/cni /run/k3s "$DATA/k3s" /etc/systemd/system/k3s.service /etc/systemd/system/k3s-agent.service; do [ ! -e "$p" ] || left="$left $p"; done
for i in cni0 flannel.1; do ! ip link show "$i" >/dev/null 2>&1 || left="$left interface:$i"; done
[ -z "$(ours)" ] || left="$left processes:$(ours | xargs | tr ' ' ,)"
! grep -qs '^populated 1' /sys/fs/cgroup/kubepods*/cgroup.events || left="$left containers"
[ -z "$(systemctl list-units --all --no-legend 'k3s*')" ] || left="$left k3s-units"
[ "$( (iptables-save; ip6tables-save) 2>/dev/null | grep -cE 'KUBE-|CNI-|flannel')" = 0 ] || left="$left firewall-rules"
if [ -n "$left" ]; then echo "LEFT:$left"; exit 1; fi
rm -rf --one-file-system "$DIR"; rm -f /run/testbed-machine
echo "clean"
