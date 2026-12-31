# shellcheck shell=bash disable=SC2154
# install.sh - k3s as server or agent, from the files lib/machines.sh copied here. Run as root through ssh, which puts
# ROLE, CLUSTER, DIR, DATA and for an agent URL and TOKEN in front. Nothing goes to /usr/local/bin, and nothing starts
# again after a reboot: a borrowed machine that comes back belongs to its owner.
set -eu
exec 9>/run/testbed-machine; flock 9 # remove.sh waits for this
[ "$(cat "$DIR/cluster" 2>/dev/null)" = "$CLUSTER" ] || { echo "this machine is not marked as part of $CLUSTER"; exit 1; }
# What the machine was like, for remove.sh.
[ -e /run/containerd ] || touch "$DIR/no-containerd-before"
[ -e "$DIR/sysctl-before" ] || sysctl -a 2>/dev/null | grep -E '^(vm\.(overcommit_memory|panic_on_oom)|kernel\.(panic|panic_on_oops|keys\.root_max(keys|bytes))|net\.ipv[46]\.(ip_forward|conf\.[^ ]+\.(forwarding|accept_redirects|route_localnet|rp_filter))|net\.bridge\..*|net\.netfilter\.nf_conntrack_(max|tcp_timeout_(established|close_wait))) = ' >"$DIR/sysctl-before" || true
install -d -m 0755 /etc/rancher/k3s; install -d -m 0711 "$DATA"
umask 077
{ echo "data-dir: $DATA/k3s"
  if [ "$ROLE" = server ]; then
    echo "disable: [traefik, servicelb]"
    # Work goes to the other machines, if there are any.
    [ -n "${ALONE:-}" ] || echo 'node-taint: ["node-role.kubernetes.io/control-plane=:NoSchedule"]'
  else
    echo "$TOKEN" >"$DIR/token"
    echo "server: $URL"; echo "token-file: $DIR/token"
  fi; } >/etc/rancher/k3s/config.yaml
umask 022
name=k3s; [ "$ROLE" = server ] || name=k3s-agent
if ! INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_BIN_DIR="$DIR/bin" INSTALL_K3S_SYMLINK=skip INSTALL_K3S_SKIP_SELINUX_RPM=true \
     INSTALL_K3S_SKIP_ENABLE=true INSTALL_K3S_EXEC="$ROLE" sh "$DIR/k3s-install.sh" >"$DIR/install.log" 2>&1 </dev/null ||
   ! systemctl start "$name" </dev/null; then
  tail -5 "$DIR/install.log"; journalctl -u "$name" --no-pager -n 25 -o cat; exit 1
fi
if [ "$ROLE" = server ]; then
  i=0; until "$DIR/bin/k3s" kubectl get --raw=/readyz >/dev/null 2>&1 </dev/null; do
    i=$((i + 1)); [ "$i" -lt 90 ] || { journalctl -u k3s --no-pager -n 25 -o cat; exit 1; }; sleep 1
  done
fi
systemctl is-active --quiet "$name"
echo "$name runs"
