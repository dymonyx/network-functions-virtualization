# Лабораторная работа №6. Цепочка сервисных функций и жизненный цикл VNF

## Персональные данные

| Параметр | Значение |
| --- | --- |
| Студент, группа | Лапшина Юлия Сергеевна, К3421 |
| ИСУ | 408984 |
| `STUDENT`, `N` | `lapshina`, `84` |
| Сеть управления | `10.106.84.0/24` |
| Сеть данных | `10.84.6.0/24` |
| Запрещённый порт | TCP 8084 |
| Скорость шейпера | 14 Мбит/с |
| Цепочки | `lapshina-c1`, `lapshina-c2` |

## Введение

Цель работы — настроить цепочку из межсетевого экрана и шейпера под управлением OpenDaylight и восстановить связь после отказа межсетевого экрана.

## Схема топологии

```mermaid
flowchart LR
    C1["client1<br/>10.84.6.11/24"]
    C2["client2<br/>10.84.6.12/24"]
    OVS["sw, Open vSwitch<br/>10.106.84.10"]
    ODL["odl, OpenDaylight<br/>10.106.84.100"]
    FW1["fw1, nftables"]
    FW2["fw2, nftables"]
    SH["shaper1, tc"]
    SRV["server<br/>10.84.6.100/24"]

    C1 ---|"1"| OVS
    C2 ---|"2"| OVS
    ODL -. "OpenFlow 1.3, TCP 6653" .-> OVS
    OVS ---|"3 / 4"| FW1
    OVS ---|"5 / 6"| FW2
    OVS ---|"7 / 8"| SH
    OVS ---|"9"| SRV
```

- Соответствие компонентов работы архитектуре ETSI:

| ETSI NFV | В этой работе |
| --- | --- |
| NFVI | Сервер, Docker, OVS (userspace datapath) |
| VIM | Docker + containerlab (создание контейнеров и каналов) |
| SDN-контроллер / WIM | OpenDaylight (OpenFlow Plugin) |
| VNFM | `vnfm.sh` |
| NFVO | `nfvo.py` |
| VNFD / VNFFGD | `descriptors/*.yaml` / `vnffg.yaml` |

## Этап 1. NFVI и контроллер

### Задание 1.1. Запуск топологии

Я подняла стенд и запустила на сервере `iperf3` и HTTP на порту 8084.

```bash
export STUDENT=lapshina N=84
cd ~/vscode/network-functions-virtualization/lab6
containerlab deploy -t lab6.clab.yml
docker exec -d clab-$STUDENT-l6-server iperf3 -s
docker exec -d clab-$STUDENT-l6-server python3 -m http.server $((8000 + N))
```

### Задание 1.2. Контроллер и коммутатор

Я подключила OVS к OpenDaylight по OpenFlow 1.3.

```bash
sleep 30
docker exec -t clab-$STUDENT-l6-odl /opt/odl/bin/client \
  "feature:install odl-openflowplugin-flow-services-rest odl-openflowplugin-app-table-miss-enforcer"
docker exec -i -e ODL_IP=10.106.$N.100 clab-$STUDENT-l6-sw sh < scripts/sw-setup.sh
sleep 20 && docker exec clab-$STUDENT-l6-sw ovs-vsctl show | grep -A1 Controller
```

### Задание 1.3. Проверка до установки цепочки

```bash
docker exec clab-$STUDENT-l6-client1 ping -c 2 -W 1 10.$N.6.100
```

## Этап 2. Дескрипторы и настройка VNF

В [`fw-vnfd.yaml`](descriptors/fw-vnfd.yaml) я указала свою фамилию, а в [`shaper-vnfd.yaml`](descriptors/shaper-vnfd.yaml) описала настройку шейпера.

```bash
./vnfm.sh configure fw1 fw
./vnfm.sh configure shaper1 shaper
./vnfm.sh list

docker exec clab-$STUDENT-l6-fw1 nft list ruleset
docker exec clab-$STUDENT-l6-shaper1 tc qdisc show dev eth2
```

## Этап 3. Сервисная цепочка

### Задание 3.1. Применение VNFFG

Перед первым применением я указала в `vnffg.yaml` путь `[fw1, shaper1]` для обеих цепочек.

```bash
python3 nfvo.py apply vnffg.yaml # applied: 24 flows
docker exec clab-$STUDENT-l6-sw ovs-ofctl -O OpenFlow13 dump-flows br0 | grep "priority=300" | sort
```

| Направление `lapshina-c1` | Порты OVS (вход → выход) |
| --- | --- |
| Клиент → сервер | 1 → 3, 4 → 7, 8 → 9 |
| Сервер → клиент | 9 → 8, 7 → 4, 3 → 1 |

### Задание 3.2. Проверка цепочки

Я проверила ping, HTTP на порту 80, блокировку порта 8084 и скорость в обе стороны.

```bash
# связность и HTTP через цепочку
docker exec clab-$STUDENT-l6-client1 ping -c 3 10.$N.6.100
docker exec clab-$STUDENT-l6-client1 curl -s -o /dev/null -w "%{http_code}\n" http://10.$N.6.100/
# FW: запрещённый порт
docker exec clab-$STUDENT-l6-client1 curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.$N.6.100:$((8000 + N))/
docker exec clab-$STUDENT-l6-fw1 nft list ruleset | grep counter
# Shaper: скорость в сторону сервера ограничена, обратно — нет
docker exec clab-$STUDENT-l6-client1 iperf3 -c 10.$N.6.100 -t 5
docker exec clab-$STUDENT-l6-client1 iperf3 -c 10.$N.6.100 -t 5 -R
python3 nfvo.py show vnffg.yaml
```

## Этап 4. Scale-out

### Задание 4.1. Создание fw2

```bash
./vnfm.sh instantiate fw2 fw 5 6
./vnfm.sh list
docker exec clab-$STUDENT-l6-sw ovs-ofctl -O OpenFlow13 show br0 | grep -E "^ [56]\("
```

### Задание 4.2. Перенос цепочки второго клиента

Я перевела `lapshina-c2` на `[fw2, shaper1]`, а `lapshina-c1` оставила на `fw1`. После HTTP-запроса с `client2` счётчик на `fw2` вырос с 6 до 12 пакетов.

```bash
python3 nfvo.py apply vnffg.yaml
docker exec clab-$STUDENT-l6-client2 curl -s -o /dev/null -w "%{http_code}\n" http://10.$N.6.100/
docker exec clab-$STUDENT-l6-fw2 nft list ruleset | grep "allow http"     # счётчик растёт только на fw2
docker exec clab-$STUDENT-l6-fw1 nft list ruleset | grep "allow http"
```

## Этап 5. Отказ и восстановление

### Задание 5.1. Остановка fw1

```bash
docker stop clab-$STUDENT-l6-fw1
docker exec clab-$STUDENT-l6-client1 ping -c 2 -W 1 10.$N.6.100     # цепочка c1 разорвана
docker exec clab-$STUDENT-l6-client2 ping -c 2 10.$N.6.100          # c2 работает через fw2
```

### Задание 5.2. Восстановление связи

Я перевела `lapshina-c1` на `[fw2, shaper1]` и после проверки ping удалила `fw1`. Изменения путей сохранены в отдельных коммитах `lab6: chain c2 -> fw2` и `lab6: heal c1 -> fw2`.

```bash
python3 nfvo.py apply vnffg.yaml
docker exec clab-$STUDENT-l6-client1 ping -c 3 10.$N.6.100
./vnfm.sh terminate fw1 3 4
./vnfm.sh list
```

## Этап 6. Производительность

Я измерила обратную скорость с четырьмя потоками и посмотрела загрузку OVS в `top`.

```bash
docker exec clab-$STUDENT-l6-client1 iperf3 -c 10.$N.6.100 -t 10 -R -P 4
docker exec clab-$STUDENT-l6-sw sh -c "top -b -n 1 | head -15"
```

| Тест `iperf3` | Скорость по `receiver` |
| --- | --- |
| Клиент → сервер, 5 с | 13,9 Мбит/с |
| Сервер → клиент, 5 с | 1,60 Гбит/с |
| Сервер → клиент, 10 с, 4 потока | 2,64 Гбит/с |

## Этап 7. Финальный артефакт

```bash
echo "========================================" && \
echo "ЛР6 завершена: $(date '+%d.%m.%Y %H:%M:%S')" && \
echo "Студент: $(whoami)@$(hostname), STUDENT=$STUDENT, N=$N" && \
echo "========================================" && \
./vnfm.sh list && \
python3 nfvo.py show vnffg.yaml | head -12 && \
docker exec clab-$STUDENT-l6-fw2 nft list ruleset | grep counter && \
docker exec clab-$STUDENT-l6-client1 curl -s -o /dev/null -w "client1 HTTP: %{http_code}\n" http://10.$N.6.100/ && \
docker exec clab-$STUDENT-l6-client1 iperf3 -c 10.$N.6.100 -t 3 | tail -3
```

## Заключение

Я настроила цепочку из межсетевого экрана и шейпера, проверила фильтрацию и ограничение скорости, а после отказа `fw1` восстановила связь через `fw2`.
