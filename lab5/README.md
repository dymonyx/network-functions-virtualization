# Лабораторная работа №5. Мультивендорная корпоративная сеть с MikroTik CHR как vCPE

## Персональные данные

| Параметр | Значение |
| --- | --- |
| Номер ИСУ | 408984 |
| Студент | Лапшина Юлия Сергеевна |
| Группа | К3421 |
| `STUDENT` | `lapshina` |
| `N` | `84` |
| Сеть ЦОД | `10.84.100.0/24` |
| Сеть филиала | `10.84.200.0/24` |
| Канал dc1–hq | `10.84.1.0/30` |
| Туннель WireGuard | `10.84.254.0/30` |
| Порт WireGuard | `13084` |
| AS dc1 / AS hq | `65084` / `65184` |

## Введение

Цель работы – собрать мультивендорную корпоративную сеть, в которой SONiC и MikroTik RouterOS обмениваются маршрутами по eBGP, а MikroTik CHR выполняет функции виртуального пограничного маршрутизатора. В ходе работы необходимо настроить адресацию, NAT, межсетевой экран, туннель WireGuard, REST API и выгрузку конфигурации в Git.

## Схема топологии

```mermaid
flowchart LR
    SRV["srv1<br/>10.84.100.10"]
    DC["dc1, SONiC и FRR<br/>10.84.100.1<br/>10.84.1.1<br/>AS 65084"]
    HQ["hq-lapshina, MikroTik CHR<br/>10.84.1.2<br/>100.64.1.2<br/>AS 65184"]
    ISP["isp<br/>100.64.1.1<br/>100.64.2.1<br/>198.51.100.1"]
    BR["br-lapshina, MikroTik CHR<br/>100.64.2.2<br/>10.84.200.1"]
    PCB["pcb<br/>10.84.200.10"]

    SRV <-->|"10.84.100.0/24"| DC
    DC <-->|"eBGP, 10.84.1.0/30"| HQ
    HQ <-->|"100.64.1.0/30"| ISP
    ISP <-->|"100.64.2.0/30"| BR
    BR <-->|"10.84.200.0/24"| PCB
    HQ <-. "WireGuard, 10.84.254.0/30, UDP 13084" .-> BR
```

## Этап 1. Топология и доступ

### Задание 1.1. Создание и запуск топологии

Сначала я собрала все нужные образы и подняла стенд с помощью файла [`lab5.clab.yml`](lab5.clab.yml), где уже были описаны узлы `dc1`, `hq`, `br`, `srv1`, `pcb` и `isp`.

```bash
export STUDENT=lapshina
export N=84
cd ~/vscode/network-functions-virtualization/lab5
containerlab deploy -t lab5.clab.yml
containerlab inspect -t lab5.clab.yml
```

В результате были запущены два MikroTik CHR, коммутатор SONiC, два конечных узла и Linux маршрутизатор `isp`, а все интерфейсы были соединены в соответствии со схемой.

### Задание 1.2. Подключение к MikroTik

После запуска я подключилась к `hq` и `br` по SSH, задала персональные имена устройств и проверила ресурсы, лицензию и интерфейсы.

```bash
ssh admin@clab-$STUDENT-l5-hq
```

```routeros
/system identity set name=hq-lapshina
/system identity print
/system resource print
/system license print
/interface print
```

```bash
ssh admin@clab-$STUDENT-l5-br
```

```routeros
/system identity set name=br-lapshina
/system identity print
/system resource print
/system license print
/interface print
```

CHR запускается как полноценная виртуальная машина RouterOS внутри QEMU, поэтому аппаратная виртуализация нужна для нормальной производительности. SONiC запускает сетевые процессы в контейнере и отдельную гостевую систему не создает. Бесплатная лицензия CHR не ограничена по времени, но ограничивает исходящую скорость до 1 Мбит в секунду на интерфейс, поэтому измерения пропускной способности будут упираться в этот предел.

## Этап 2. Адресация

### Задание 2.1. Настройка адресов MikroTik

На `hq` я настроила канал к ЦОД и внешний канал к провайдеру, а на `br` настроила внешний канал и локальную сеть филиала. На обоих маршрутизаторах был добавлен маршрут по умолчанию через `isp`.

На `hq`.

```routeros
/ip address add address=10.84.1.2/30 interface=ether2 comment="to DC"
/ip address add address=100.64.1.2/30 interface=ether3 comment="WAN"
/ip route add dst-address=0.0.0.0/0 gateway=100.64.1.1 comment="ISP"
/ip address print
/ip route print
```

На `br`.

```routeros
/ip address add address=100.64.2.2/30 interface=ether2 comment="WAN"
/ip address add address=10.84.200.1/24 interface=ether3 comment="LAN"
/ip route add dst-address=0.0.0.0/0 gateway=100.64.2.1 comment="ISP"
/ip address print
/ip route print
```

### Задание 2.2. Настройка SONiC

На `dc1` я запустила процессы FRR, включила интерфейсы `Ethernet0` и `Ethernet4`, затем назначила адрес сети ЦОД и адрес канала до `hq`. После настройки я проверила прямую связность между `dc1` и `hq`.

```bash
docker exec -it clab-$STUDENT-l5-dc1 bash
supervisorctl start zebra mgmtd staticd bgpd
sudo config interface startup Ethernet0
sudo config interface startup Ethernet4
sudo config interface ip add Ethernet0 10.84.100.1/24
sudo config interface ip add Ethernet4 10.84.1.1/30
ping -c 3 10.84.1.2
```

### Задание 2.3. Проверка связности с провайдером

Затем я проверила доступность провайдера с обоих маршрутизаторов. `hq` достучался до `100.64.1.1`, а `br` до `100.64.2.1` без потерь.

На `hq`.

```routeros
/ping 100.64.1.1 count=3
```

На `br`.

```routeros
/ping 100.64.2.1 count=3
```

## Этап 3. eBGP между SONiC и MikroTik

### Задание 3.1. Удаление management-маршрута на dc1

Перед настройкой BGP я проверила маршрут по умолчанию на `dc1` и удалила маршрут через management интерфейс `eth0`. Это необходимо, чтобы маршрут по умолчанию, полученный от `hq` по eBGP, заработал.

```bash
ip route show default
ip route del default dev eth0
vtysh -c "show ip route"
```

Маршрут ядра через management интерфейс имеет административное расстояние `0`, а маршрут eBGP имеет административное расстояние `20`, поэтому без удаления маршрут ядра выбирается первым.

### Задание 3.2. Настройка FRR на dc1

На `dc1` я настроила BGP с номером AS `65084`, указала `hq` как соседа с номером AS `65184` и добавила сеть ЦОД `10.84.100.0/24` в анонсирование.

```bash
vtysh
```

```text
configure terminal
router bgp 65084
 bgp router-id 10.84.1.1
 no bgp ebgp-requires-policy
 neighbor 10.84.1.2 remote-as 65184
 address-family ipv4 unicast
  network 10.84.100.0/24
 exit-address-family
end
write memory
```

### Задание 3.3. Настройка BGP на hq

На `hq` я создала BGP instance с номером AS `65184` и соединение с `dc1`.

```routeros
/routing/bgp/instance add name=hq as=65184
/routing/bgp/connection add name=to-dc instance=hq remote.address=10.84.1.1 remote.as=65084 local.role=ebgp output.default-originate=if-installed
/routing/bgp/session print
/ip route print where bgp
```

### Задание 3.4. Проверка обмена маршрутами

После настройки я проверила состояние BGP на `dc1`.

```bash
docker exec clab-$STUDENT-l5-dc1 vtysh -c "show bgp summary"
docker exec clab-$STUDENT-l5-dc1 vtysh -c "show ip route"
```

Режим `if-installed` надежнее режима `always`, потому что `hq` прекращает анонс маршрута по умолчанию при потере собственного выхода к провайдеру. Режим `always` продолжил бы анонсировать недоступный путь и создавал бы черную дыру для трафика.

## Этап 4. NAT и межсетевой экран vCPE

### Задание 4.1. Настройка NAT на hq

На `hq` я добавила NAT для трафика, который выходит из сети ЦОД через `ether3`. После этого запрос от `srv1` стал возвращать код `200`, а в журнале `isp` источником запроса стал внешний адрес `hq` `100.64.1.2`.

```routeros
/ip firewall nat add chain=srcnat out-interface=ether3 action=masquerade comment="inside -> Internet"
```

```bash
docker exec clab-$STUDENT-l5-srv1 curl -s -o /dev/null +  -w "%{http_code}\n" http://198.51.100.1/
docker logs --tail 2 clab-$STUDENT-l5-isp
```

### Задание 4.2. Настройка межсетевого экрана

Затем на `hq` я настроила межсетевой экран по принципу запрета всего, что не разрешено. Разрешаются установленные соединения, ICMP, управление через `ether1` и BGP через `ether2` по порту `179`. Для транзитного трафика разрешён выход из ЦОД через `ether2` в интернет через `ether3`, а все остальные соединения блокируются.

```routeros
/ip firewall filter
add chain=input action=accept connection-state=established,related comment="input: established"
add chain=input action=drop connection-state=invalid
add chain=input action=accept protocol=icmp
add chain=input action=accept in-interface=ether1 comment="mgmt (containerlab)"
add chain=input action=accept in-interface=ether2 protocol=tcp dst-port=179 comment="BGP from DC"
add chain=input action=drop in-interface=ether3 comment="drop other from WAN"
add chain=forward action=accept connection-state=established,related comment="forward: established"
add chain=forward action=drop connection-state=invalid
add chain=forward action=accept in-interface=ether2 out-interface=ether3 comment="DC -> Internet"
add chain=forward action=drop comment="default deny"
```

### Задание 4.3. Проверка политики

Я проверила, что запрос из `srv1` в интернет проходит, а входящий ping со стороны `isp` блокируется. После проверки счетчик правила `default deny` увеличился.

```bash
docker exec clab-$STUDENT-l5-srv1 curl -s -o /dev/null +  -w "%{http_code}\n" http://198.51.100.1/
docker exec clab-$STUDENT-l5-isp ip route replace 10.84.0.0/16 via 100.64.1.2
docker exec clab-$STUDENT-l5-isp ping -c 2 -W 1 10.84.100.10
```

```routeros
/ip firewall filter print stats
```

Ответы от `198.51.100.1` проходят без отдельного правила `ether3 -> ether2`, потому что их соединение уже в состоянии `established`, а первое разрешающее правило цепочки `forward` пропускает обратный трафик уже установленного соединения.

## Этап 5. Филиал через WireGuard

### Задание 5.1. Создание интерфейсов и ключей

На `hq` и `br` я создала интерфейсы WireGuard с персональным портом `13084` и назначила им адреса туннельной сети. После создания я получила публичные ключи, которые нужны для настройки противоположных пиров.

На `hq`.

```routeros
/interface wireguard add name=wg-br listen-port=13084
/ip address add address=10.84.254.1/30 interface=wg-br
:put [/interface wireguard get wg-br public-key]
```

На `br`.

```routeros
/interface wireguard add name=wg-hq listen-port=13084
/ip address add address=10.84.254.2/30 interface=wg-hq
:put [/interface wireguard get wg-hq public-key]
```

Полученные публичные ключи.

```text
br  13u2HtupQIe/XBuFPMZsHLUdDnhWD3vzETaO3BiqWSA=
hq +7YooYsQLLaNCiSdqUM7iKuAYXNv4HqgrTPX01LTQBA=
```

### Задание 5.2. Настройка пиров и маршрутов

На `hq` я настроила пир WireGuard для `br`, добавила маршрут к сети филиала `10.84.200.0/24` и разрешила UDP порт `13084`. Также разрешила обмен трафиком между ЦОД и филиалом, разместив эти правила выше общего правила блокировки `default deny`. На `br` я настроила обратный пир, добавила маршрут к сети ЦОД `10.84.100.0/24` и настроила исходящий NAT для выхода филиала в интернет через `ether2`.

На `hq`.

```routeros
/interface wireguard peers add interface=wg-br +    public-key="13u2HtupQIe/XBuFPMZsHLUdDnhWD3vzETaO3BiqWSA=" +    endpoint-address=100.64.2.2 endpoint-port=13084 +    allowed-address=10.84.254.2/32,10.84.200.0/24 persistent-keepalive=25s
/ip route add dst-address=10.84.200.0/24 gateway=wg-br
/ip firewall filter add chain=input action=accept protocol=udp dst-port=13084 +    comment="WireGuard" place-before=[find comment="drop other from WAN"]
/ip firewall filter add chain=forward action=accept in-interface=wg-br +    out-interface=ether2 comment="branch -> DC" place-before=[find comment="default deny"]
/ip firewall filter add chain=forward action=accept in-interface=ether2 +    out-interface=wg-br comment="DC -> branch" place-before=[find comment="default deny"]
/ip firewall filter print
```

На `br`.

```routeros
/interface wireguard peers add interface=wg-hq +    public-key="+7YooYsQLLaNCiSdqUM7iKuAYXNv4HqgrTPX01LTQBA=" +    endpoint-address=100.64.1.2 endpoint-port=13084 +    allowed-address=10.84.254.1/32,10.84.100.0/24 persistent-keepalive=25s
/ip route add dst-address=10.84.100.0/24 gateway=wg-hq
/ip firewall nat add chain=srcnat out-interface=ether2 +    action=masquerade comment="branch -> Internet"
```

### Задание 5.3. Анонс сети филиала в ЦОД

Чтобы сеть филиала появилась в ЦОД, я добавила `10.84.200.0/24` в address list `to-dc` и назначила этот список параметру `output.network` соединения BGP.

```routeros
/ip firewall address-list add list=to-dc address=10.84.200.0/24
/routing/bgp/connection set to-dc output.network=to-dc
```

Сеть из `output.network` анонсируется только тогда, когда в таблице маршрутизации есть соответствующий маршрут. В данном случае используется статический маршрут через `wg-br`.

### Задание 5.4. Проверка связности и шифрования

После настройки я проверила маршрут сети филиала на `dc1`, связь от `pcb` до `srv1` и состояние пиров WireGuard. Во время ping на `isp` выполнялся захват UDP пакетов, который позволил увидеть внешний трафик туннеля.

```bash
docker exec clab-$STUDENT-l5-dc1 +  vtysh -c "show ip route 10.84.200.0/24"
docker exec clab-$STUDENT-l5-pcb ping -c 3 10.84.100.10
```

Во втором терминале одновременно с ping.

```bash
docker exec clab-$STUDENT-l5-isp +  timeout 10 tcpdump -nni eth2 -c 6 udp
```

```routeros
/interface wireguard peers print detail
```

Провайдер видит внешние адреса `100.64.1.2` и `100.64.2.2`, и порт `13084`. Внутренние адреса `10.84.100.0/24` и `10.84.200.0/24` ему не видны, потому что они находятся внутри зашифрованного туннеля.

## Этап 6. REST API и конфигурация как код

### Задание 6.1. Включение REST API

На `hq` я проверила список сервисов и включила сервис `www`.

```routeros
/ip service print
/ip service set www disabled=no
```

### Задание 6.2. Работа через REST с хоста

Через REST я получила имя устройства, адреса и состояние BGP, затем создала запись address list методом PUT, изменила ее методом PATCH и удалила методом DELETE.

```bash
HQ=$(docker inspect -f +  '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' +  clab-$STUDENT-l5-hq)

curl -s -u admin:admin http://$HQ/rest/system/identity | jq
curl -s -u admin:admin http://$HQ/rest/ip/address |
  jq -r '.[] | "\(.address)\t\(.interface)"'
curl -s -u admin:admin http://$HQ/rest/routing/bgp/session | jq

curl -s -u admin:admin -X PUT +  http://$HQ/rest/ip/firewall/address-list +  -H "content-type: application/json" +  -d '{"list":"lab","address":"192.0.2.84","comment":"lapshina"}' | jq

ID=$(curl -s -u admin:admin +  "http://$HQ/rest/ip/firewall/address-list?list=lab" |
  jq -r '.[0].".id"')

curl -s -u admin:admin -X PATCH +  http://$HQ/rest/ip/firewall/address-list/$ID +  -H "content-type: application/json" +  -d '{"comment":"patched by REST"}' | jq

curl -s -u admin:admin -X DELETE +  http://$HQ/rest/ip/firewall/address-list/$ID +  -w "%{http_code}\n"
```

### Задание 6.3. Выгрузка конфигурации в Git

После настройки я выгрузила конфигурации `hq`, `br` и FRR.

```bash
mkdir -p configs
ssh admin@clab-$STUDENT-l5-hq "/export terse" > configs/hq.rsc
ssh admin@clab-$STUDENT-l5-br "/export terse" > configs/br.rsc
docker exec clab-$STUDENT-l5-dc1 +  vtysh -c "show running-config" > configs/dc1-frr.conf
```

Приватный ключ WireGuard не входит в обычный export, потому что он дает доступ к защищенному туннелю. Такие секреты нужно хранить вне репозитория, например в менеджере секретов по типу Vault, а при случайной публикации ключ необходимо заменить.

Также для получения дополнительного балла я сделала лабораторию воспроизводимой, написав скрипт [`apply.sh`](apply.sh) и подключив выгруженные конфигурации `.rsc` у узлов `hq` и `br`.

```yaml
hq:
  kind: mikrotik_ros
  startup-config: configs/hq.rsc

br:
  kind: mikrotik_ros
  startup-config: configs/br.rsc
```

```bash
containerlab destroy -t lab5.clab.yml --cleanup
containerlab deploy -t lab5.clab.yml
./apply.sh
docker exec clab-$STUDENT-l5-pcb ping -c 3 10.84.100.10
```

Ключевой особенностью является динамическая настройка WireGuard. Поскольку эмулятор vrnetlab при каждом старте генерирует новую пару ключей для интерфейсов MikroTik, скрипт считывает актуальные публичные ключи через SSH и записывает их в существующие пиры, что обеспечивает успешный handshake туннеля.

## Этап 7. Финальный артефакт

Перед выполнением итоговой команды я повторно проверила BGP, WireGuard, маршруты, связь филиала с ЦОД и доступ `srv1` к интернет сервису. Финальный вывод должен содержать персональное имя `hq`, установленную BGP сессию, свежий handshake, два маршрута BGP, успешный ping и код HTTP `200`.

```bash
echo "========================================" && \
echo "ЛР5 завершена: $(date '+%d.%m.%Y %H:%M:%S')" && \
echo "Студент: $(whoami)@$(hostname), STUDENT=$STUDENT, N=$N" && \
echo "========================================" && \
ssh admin@clab-lapshina-l5-hq \
  "/system identity print; /routing/bgp/session print; /interface wireguard peers print" && \
docker exec clab-lapshina-l5-dc1 vtysh -c "show ip route bgp" && \
docker exec clab-lapshina-l5-pcb ping -c 2 10.84.100.10 && \
docker exec clab-lapshina-l5-srv1 curl -s -o /dev/null \
  -w "Internet HTTP: %{http_code}\n" http://198.51.100.1/
```

## Требования к защите

### Имена устройств

Имена `hq-lapshina` и `br-lapshina` проверяются следующими командами.

```routeros
/system identity print
```

### Состояние BGP

BGP сессия на `hq` и сводка на `dc1` проверяются следующими командами.

```routeros
/routing/bgp/session print
```

```bash
docker exec clab-$STUDENT-l5-dc1 vtysh -c "show bgp summary"
docker exec clab-$STUDENT-l5-dc1 vtysh -c "show ip route bgp"
```

### Работа NAT

NAT подтверждается кодом HTTP `200` и адресом `100.64.1.2` в журнале `isp`.

```bash
docker exec clab-$STUDENT-l5-srv1 curl -s -o /dev/null +  -w "%{http_code}\n" http://198.51.100.1/
docker logs --tail 2 clab-$STUDENT-l5-isp
```

### Политика межсетевого экрана

Политика firewall подтверждается заблокированным ping и счетчиками правил.

```routeros
/ip firewall filter print stats
```

### Шифрование WireGuard

Шифрование подтверждается UDP трафиком на порт `13084` без внутренних адресов.

```bash
docker exec clab-$STUDENT-l5-isp timeout 10 tcpdump -nni eth2 -c 6 udp
```

### Работа REST API

REST API подтверждается результатами GET, PUT, PATCH и DELETE из задания 6.2.

### Основные команды для защиты

```routeros
/system identity print
/routing/bgp/session print
/interface wireguard peers print detail
/ip firewall filter print stats
```

```bash
docker logs --tail 2 clab-lapshina-l5-isp
docker exec clab-lapshina-l5-dc1 vtysh -c "show bgp summary"
docker exec clab-lapshina-l5-dc1 vtysh -c "show ip route bgp"
```

## Заключение

В ходе лабораторной работы я собрала мультивендорную корпоративную сеть с SONiC, MikroTik RouterOS и Linux. Я настроила eBGP между `dc1` и `hq`, получила маршрут по умолчанию в ЦОД, реализовала NAT и межсетевой экран с политикой запрета по умолчанию. Затем я связала головной офис и филиал туннелем WireGuard и передала сеть филиала в ЦОД через BGP.

Также я проверила управление `hq` через REST API и подготовила выгрузку конфигурации в Git. В результате были изучены основные функции vCPE, работа динамической маршрутизации между разными сетевыми платформами, stateful фильтрация, шифрование межофисного трафика и хранение конфигурации как кода.
