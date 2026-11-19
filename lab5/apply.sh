#!/usr/bin/env bash
set -e

STUDENT=${STUDENT:-lapshina}
N=${N:-84}

HQ=clab-${STUDENT}-l5-hq
BR=clab-${STUDENT}-l5-br
DC1=clab-${STUDENT}-l5-dc1
PCB=clab-${STUDENT}-l5-pcb

ros() {
    sshpass -p admin ssh -F /dev/null -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR admin@$1 "$2"
}

echo "Ожидание MikroTik"
sleep "${WAIT:-90}"

HQ_KEY=$(ros "$HQ" ':put [/interface wireguard get wg-br public-key]' | tr -d '\r\n')
BR_KEY=$(ros "$BR" ':put [/interface wireguard get wg-hq public-key]' | tr -d '\r\n')

ros "$HQ" "/interface wireguard peers set [find interface=wg-br] public-key=\"$BR_KEY\""
ros "$BR" "/interface wireguard peers set [find interface=wg-hq] public-key=\"$HQ_KEY\""

docker exec "$DC1" supervisorctl start zebra mgmtd staticd bgpd >/dev/null 2>&1 || true
docker exec "$DC1" sudo config interface startup Ethernet0 >/dev/null
docker exec "$DC1" sudo config interface startup Ethernet4 >/dev/null
docker exec "$DC1" sudo config interface ip add Ethernet0 10.${N}.100.1/24 >/dev/null 2>&1 || true
docker exec "$DC1" sudo config interface ip add Ethernet4 10.${N}.1.1/30 >/dev/null 2>&1 || true
docker exec "$DC1" ip route del default dev eth0 2>/dev/null || true

docker exec "$DC1" vtysh \
  -c "configure terminal" \
  -c "router bgp 650${N}" \
  -c "bgp router-id 10.${N}.1.1" \
  -c "no bgp ebgp-requires-policy" \
  -c "neighbor 10.${N}.1.2 remote-as 651${N}" \
  -c "address-family ipv4 unicast" \
  -c "network 10.${N}.100.0/24" \
  -c "exit-address-family" \
  -c "end"

echo "Ожидание BGP и WireGuard"
sleep 20

docker exec "$DC1" vtysh -c "show ip bgp summary"
docker exec "$PCB" ping -c 3 10.${N}.100.10
