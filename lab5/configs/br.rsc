# 2026-11-19 19:40:49 by RouterOS 7.23.8
# system id = OyXzlfAYvWE
#
/interface ethernet set [ find default-name=ether1 ] disable-running-check=no
/interface ethernet set [ find default-name=ether2 ] disable-running-check=no
/interface ethernet set [ find default-name=ether3 ] disable-running-check=no
/interface wireguard add listen-port=13084 mtu=1420 name=wg-hq
/interface wireguard peers add allowed-address=10.84.254.1/32,10.84.100.0/24 endpoint-address=100.64.1.2 endpoint-port=13084 interface=wg-hq name=peer1 persistent-keepalive=25s public-key="+7YooYsQLLaNCiSdqUM7iKuAYXNv4HqgrTPX01LTQBA="
/ip address add address=100.64.2.2/30 comment=WAN interface=ether2 network=100.64.2.0
/ip address add address=10.84.200.1/24 comment=LAN interface=ether3 network=10.84.200.0
/ip address add address=10.84.254.2/30 interface=wg-hq network=10.84.254.0
/ip firewall nat add action=masquerade chain=srcnat comment="branch -> Internet" out-interface=ether2
/ip route add comment=ISP dst-address=0.0.0.0/0 gateway=100.64.2.1
/ip route add dst-address=10.84.100.0/24 gateway=wg-hq
/system identity set name=br-lapshina
