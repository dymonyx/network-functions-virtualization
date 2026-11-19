# 2026-11-19 19:40:47 by RouterOS 7.23.8
# system id = VpEbM9MJu9D
#
/interface ethernet set [ find default-name=ether1 ] disable-running-check=no
/interface ethernet set [ find default-name=ether2 ] disable-running-check=no
/interface ethernet set [ find default-name=ether3 ] disable-running-check=no
/interface wireguard add listen-port=13084 mtu=1420 name=wg-br
/routing bgp instance add as=65184 name=hq
/interface wireguard peers add allowed-address=10.84.254.2/32,10.84.200.0/24 endpoint-address=100.64.2.2 endpoint-port=13084 interface=wg-br name=peer1 persistent-keepalive=25s public-key="13u2HtupQIe/XBuFPMZsHLUdDnhWD3vzETaO3BiqWSA="
/ip address add address=10.84.1.2/30 comment="to DC" interface=ether2 network=10.84.1.0
/ip address add address=100.64.1.2/30 comment=WAN interface=ether3 network=100.64.1.0
/ip address add address=10.84.254.1/30 interface=wg-br network=10.84.254.0
/ip firewall address-list add address=10.84.200.0/24 list=to-dc
/ip firewall filter add action=accept chain=input comment="input: established" connection-state=established,related
/ip firewall filter add action=drop chain=input connection-state=invalid
/ip firewall filter add action=accept chain=input protocol=icmp
/ip firewall filter add action=accept chain=input comment="mgmt (containerlab)" in-interface=ether1
/ip firewall filter add action=accept chain=input comment="BGP from DC" dst-port=179 in-interface=ether2 protocol=tcp
/ip firewall filter add action=accept chain=input comment=WireGuard dst-port=13084 protocol=udp
/ip firewall filter add action=drop chain=input comment="drop other from WAN" in-interface=ether3
/ip firewall filter add action=accept chain=forward comment="forward: established" connection-state=established,related
/ip firewall filter add action=drop chain=forward connection-state=invalid
/ip firewall filter add action=accept chain=forward comment="DC -> Internet" in-interface=ether2 out-interface=ether3
/ip firewall filter add action=accept chain=forward comment="branch -> DC" in-interface=wg-br out-interface=ether2
/ip firewall filter add action=accept chain=forward comment="DC -> branch" in-interface=ether2 out-interface=wg-br
/ip firewall filter add action=drop chain=forward comment="default deny"
/ip firewall nat add action=masquerade chain=srcnat comment="inside -> Internet" out-interface=ether3
/ip route add comment=ISP dst-address=0.0.0.0/0 gateway=100.64.1.1
/ip route add dst-address=10.84.200.0/24 gateway=wg-br
/routing bgp connection add instance=hq local.role=ebgp name=to-dc output.default-originate=if-installed .network=to-dc remote.address=10.84.1.1 .as=65084
/system identity set name=hq-lapshina
