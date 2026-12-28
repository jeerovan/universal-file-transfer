#!/bin/bash
# Run only in a fresh, isolated user/network namespace. No changes to host links.
set -eu
if [[ $(readlink /proc/self/ns/net) == "$(readlink /proc/1/ns/net)" ]] || [[ -n $(ip -o link show | grep -v '^[0-9]*: lo:') ]]; then
  echo "Requires a new unshare -Urn environment" >&2
  exit 2
fi
unshare -n sleep 14400 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for i in $(seq 1 50); do
  if [[ $(readlink /proc/self/ns/net) != "$(readlink /proc/$pid/ns/net)" ]]; then break; fi
  sleep 0.02
done
[[ $(readlink /proc/self/ns/net) != "$(readlink /proc/$pid/ns/net)" ]]
ip link set lo up
ip link add local1 type veth peer name local2
ip link set local2 netns "$pid"
ip address add 192.168.202.4/24 dev local1
ip link set local1 up
nsenter -t "$pid" -n ip link set lo up
nsenter -t "$pid" -n ip address add 192.168.202.5/24 dev local2
nsenter -t "$pid" -n ip link set local2 up
if ip route get 1.1.1.1 >/dev/null 2>&1 || nsenter -t "$pid" -n ip route get 1.1.1.1 >/dev/null 2>&1; then exit 3; fi
echo '["offline","two namespaces, connected veth only, no public route"]'
export UFT_PEER_NS=$pid
python3 -I -B tool/bench.py "$@"
