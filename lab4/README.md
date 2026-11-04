# Лабораторная работа №4. SDN: OpenFlow 1.3, Open vSwitch и контроллер OpenDaylight

## Персональные данные
Персональные параметры:

| Параметр | Как определить | Ваше значение |
| --- | --- | --- |
| Номер ИСУ | Можно взять из ЛК | 408984 |
| `STUDENT` | Фамилия латиницей в нижнем регистре | lapshina |
| `N` | Последние 2 цифры ИСУ без ведущего нуля | 84 |
| Management-подсеть / адрес ODL | `10.104.N.0/24` / `10.104.N.100` | `10.104.84.0/24` / `10.104.84.100` |
| Хосты h1, h2, h3 | `10.N.4.1`, `10.N.4.2`, `10.N.4.3` (/24) | `10.84.4.1`, `10.84.4.2`, `10.84.4.3` (/24) |
| Префикс ID потоков | `<фамилия>-` (например, `ivanov-s1-fwd`) | lapshina- |
| Приоритет ACL | `500 + N` | 584 |

## Цель работы

1. Развернуть контроллер OpenDaylight и подключить к нему два OVS по OpenFlow 1.3.
2. Изучить инвентарь коммутаторов через RESTCONF (RFC 8040).
3. Проактивно запрограммировать пересылку потоками и проверить связность.
4. Реализовать ACL потоком с высоким приоритетом и посмотреть статистику.
5. Изучить поведение сети при отказе контроллера (`secure` и `standalone`).

## Этап 1. Топология и контроллер

Перед началом работы я собрала образы, необходимые для запуска лабораторного стенда:

```bash
cd ~/vscode/network-functions-virtualization/labs/images
sudo docker build -t lab-tools:1.0 ./lab-tools
sudo docker build -t ovs-lab:latest ./ovs-lab
sudo docker build -t odl:chromium ./odl
```

![Сборка образов](img/image.png)

### Задание 1.1 - Создайте `lab4/lab4.clab.yml`

Я создала `lab4.clab.yml` и подняла стенд containerlab:

```bash
export STUDENT=lapshina
export N=84
cd ~/vscode/network-functions-virtualization/lab4
sudo env STUDENT="$STUDENT" N="$N" containerlab deploy -t lab4.clab.yml
```

В результате были созданы и запущены контейнеры контроллера OpenDaylight, коммутаторов Open vSwitch `s1` и `s2`, а также конечных хостов `h1`, `h2` и `h3`. Все узлы были объединены в соответствии со схемой лабораторной работы и подключены к отдельной сети управления.

![Развёрнутая топология Containerlab](img/image-1.png)

Коммутаторы подключены к контроллеру по схеме **out-of-band (OOB)**, то есть через отдельную management-сеть, изолированную от сети передачи пользовательского трафика. В production-среде такую схему предпочитают in-band-управлению, поскольку доступ к контроллеру и сетевым устройствам сохраняется при сбоях основной сети, ошибках маршрутизации и некорректных правилах OpenFlow. Управляющий трафик не конкурирует с пользовательским и может быть защищён отдельными правилами доступа.

## Схема топологии

Получилась вот такая схема топологии:

```mermaid
flowchart LR
    ODL["OpenDaylight<br/>eth0: 10.104.84.100"]
    H1["h1<br/>10.84.4.1"]
    S1["s1 — Open vSwitch<br/>DPID: 1"]
    S2["s2 — Open vSwitch<br/>DPID: 2"]
    H2["h2<br/>10.84.4.2"]
    H3["h3<br/>10.84.4.3"]

    ODL -. "eth0, OpenFlow 1.3<br/>TCP 6653" .-> S1
    ODL -. "eth0, OpenFlow 1.3<br/>TCP 6653" .-> S2
    H1 <-->|"eth1 — OF-порт 1"| S1
    S1 <-->|"OF-порт 2 — OF-порт 2"| S2
    S2 <-->|"OF-порт 1 — eth1"| H2
    S2 <-->|"OF-порт 3 — eth1"| H3
```
Пунктирными линиями показана сеть управления, сплошными - соединения плоскости данных. Контроллер взаимодействует с коммутаторами через отдельную management-сеть `10.104.84.0/24`. Пользовательский трафик передаётся через порты данных OpenFlow.

### Задание 1.2 - Установите приложения OpenDaylight

После развёртывания топологии я дождалась полного запуска контроллера OpenDaylight. Затем через консоль Karaf установила компоненты, необходимые для работы с коммутаторами по протоколу OpenFlow 1.3 и управления потоками через RESTCONF.

```bash
docker exec -t clab-$STUDENT-l4-odl /opt/odl/bin/client \
  "feature:install odl-openflowplugin-flow-services-rest odl-openflowplugin-app-table-miss-enforcer odl-restconf-openapi"
docker exec -t clab-$STUDENT-l4-odl /opt/odl/bin/client "feature:list -i" | grep -E "openflowplugin-flow-services-rest|table-miss|restconf-openapi"
docker exec clab-$STUDENT-l4-odl bash -c 'for p in 6653 8181; do (echo > /dev/tcp/127.0.0.1/$p) 2>/dev/null && echo "$p open" || echo "$p closed"; done'
```

После установки я проверила наличие компонентов в списке активных функций OpenDaylight, а также убедилась, что порты `6653` и `8181` открыты.

![Установка приложений OpenDaylight](img/image-2.png)

`table-miss-enforcer` устанавливает в таблицу OpenFlow правило с минимальным приоритетом, которое срабатывает, если пакет не соответствует ни одному другому потоку. Такой пакет отправляется контроллеру для дальнейшей обработки. Это необходимо, чтобы неизвестные пакеты не отбрасывались коммутатором без уведомления контроллера. Само правило не обеспечивает передачу пакета до получателя: для реактивной обработки требуется отдельное приложение контроллера.

### Задание 1.3 - Подготовьте переменные и функции для REST

Я задала адрес контроллера OpenDaylight и подготовила функции для выполнения GET-, PUT- и DELETE-запросов через RESTCONF. Эти функции нужны для просмотра данных контроллера, добавления и удаления потоков OpenFlow.

```bash
export ODL=http://10.104.$N.100:8181
odl_get() { curl -s -u admin:admin "$ODL/rests/data/$1" | jq .; }
put_flow() { # put_flow <номер коммутатора> <id потока> <файл.json>
  curl -s -u admin:admin -X PUT -H "Content-Type: application/json" -d @"$3" \
    -o /dev/null -w "PUT $2: %{http_code}\n" \
    "$ODL/rests/data/opendaylight-inventory:nodes/node=openflow%3A$1/flow-node-inventory:table=0/flow=$2"
}
del_flow() { # del_flow <номер коммутатора> <id потока>
  curl -s -u admin:admin -X DELETE -o /dev/null -w "DELETE $2: %{http_code}\n" \
    "$ODL/rests/data/opendaylight-inventory:nodes/node=openflow%3A$1/flow-node-inventory:table=0/flow=$2"
}
```

![Подготовка функций RESTCONF](img/image-3.png)

## Этап 2. Подключение коммутаторов

### Задание 2.1 - Настройте OVS скриптом `scripts/ovs-setup.sh`

Я создала скрипт [`scripts/ovs-setup.sh`](scripts/ovs-setup.sh) для настройки Open vSwitch:

```sh
#!/bin/sh
# Использование: docker exec -i -e DPID=1 -e ODL_IP=10.104.N.100 <контейнер> sh < scripts/ovs-setup.sh
set -e
ovs-vsctl --may-exist add-br br0 -- set bridge br0 datapath_type=netdev protocols=OpenFlow13 \
  fail-mode=secure other-config:datapath-id=$(printf '%016x' "$DPID") other-config:disable-in-band=true
for i in 1 2 3; do
  ip link show "eth$i" >/dev/null 2>&1 || continue
  ethtool -K "eth$i" tx off >/dev/null 2>&1 || true
  ovs-vsctl --may-exist add-port br0 "eth$i" -- set interface "eth$i" ofport_request=$i
done
ovs-vsctl set-controller br0 "tcp:${ODL_IP}:6653"
ovs-vsctl show
```

Скрипт был выполнен на коммутаторах `s1` и `s2`:

```bash
docker exec -i -e DPID=1 -e ODL_IP=10.104.$N.100 clab-$STUDENT-l4-s1 sh < scripts/ovs-setup.sh
docker exec -i -e DPID=2 -e ODL_IP=10.104.$N.100 clab-$STUDENT-l4-s2 sh < scripts/ovs-setup.sh
```

На каждом коммутаторе был создан мост `br0` с поддержкой OpenFlow 1.3, назначены идентификаторы DPID и настроено подключение к контроллеру OpenDaylight. Коммутаторы работают в режиме `secure`, поэтому пересылка трафика выполняется только по установленным потокам.

![Настройка OVS](img/image-4.png)

### Задание 2.2 - Проверьте подключение

```bash
docker exec clab-$STUDENT-l4-s1 ovs-vsctl show | grep -A1 Controller   # is_connected: true
docker exec clab-$STUDENT-l4-s1 ovs-ofctl -O OpenFlow13 show br0       # порты и их номера
docker exec clab-$STUDENT-l4-s1 ovs-ofctl -O OpenFlow13 dump-flows br0 # поток table-miss -> CONTROLLER
odl_get "opendaylight-inventory:nodes?content=nonconfig&depth=3" | jq '."opendaylight-inventory:nodes".node[].id'
```

В инвентаре OpenDaylight были обнаружены оба коммутатора с идентификаторами `openflow:1` и `openflow:2`.

![Инвентарь OpenDaylight](img/image-5.png)

Я проверила подключение коммутатора `s1` к контроллеру. Соединение было успешно установлено, интерфейсам `eth1` и `eth2` были назначены номера портов OpenFlow 1 и 2. В таблице потоков присутствовало правило `table-miss`, которое отправляет неизвестные пакеты контроллеру.

![Проверка портов и table-miss](img/image-6.png)

### Задание 2.3 - Проверьте, что без потоков связи нет

```bash
docker exec clab-$STUDENT-l4-h1 ping -c 2 -W 1 10.$N.4.2
```

![Неуспешный ping без потоков](img/image-7.png)

Ping не прошёл, поскольку на коммутаторах отсутствовали правила пересылки. Пакеты от `h1` поступили на `s1`, попали под правило `table-miss` и были отправлены контроллеру. Контроллер не переслал их и не установил новые потоки, поскольку реактивное приложение коммутации не было установлено.

## Этап 3. Проактивная пересылка

### Задание 3.1 - Потоки на s1 (порт 1 ↔ порт 2)

На коммутаторе `s1` я установила два проактивных потока с приоритетом 200. Первый поток пересылает трафик с порта 1 на порт 2, а второй обеспечивает передачу в обратном направлении.

Файлы потоков: [`flows/s1-1to2.json`](flows/s1-1to2.json) и [`flows/s1-2to1.json`](flows/s1-2to1.json).

```bash
put_flow 1 $STUDENT-s1-1to2 flows/s1-1to2.json # ожидается 201 (или 204 при повторе)
put_flow 1 $STUDENT-s1-2to1 flows/s1-2to1.json
```

![Установка потоков на s1](img/image-8.png)

### Задание 3.2 - Потоки на s2 по адресу получателя

На коммутаторе `s2` я установила потоки для передачи IPv4- и ARP-трафика к хостам `h2` и `h3`. Также я добавила обратные потоки, направляющие трафик от `h2` и `h3` к коммутатору `s1`.

```bash
put_flow 2 $STUDENT-s2-to-h2-ip flows/s2-to-h2-ip.json
put_flow 2 $STUDENT-s2-to-h2-arp flows/s2-to-h2-arp.json
put_flow 2 $STUDENT-s2-to-h3-ip flows/s2-to-h3-ip.json
put_flow 2 $STUDENT-s2-to-h3-arp flows/s2-to-h3-arp.json
put_flow 2 $STUDENT-s2-1to2 flows/s2-1to2.json
put_flow 2 $STUDENT-s2-3to2 flows/s2-3to2.json
```

![Установка потоков на s2](img/image-9.png)

### Задание 3.3 - Проверьте связность и счётчики

```bash
docker exec clab-$STUDENT-l4-h1 ping -c 3 10.$N.4.2
docker exec clab-$STUDENT-l4-h1 ping -c 3 10.$N.4.3
docker exec clab-$STUDENT-l4-s2 ovs-ofctl -O OpenFlow13 dump-flows br0
odl_get "opendaylight-inventory:nodes/node=openflow%3A2/flow-node-inventory:table=0?content=config" | jq '.[][].flow[].id'
```

После установки потоков я проверила связь от `h1` до `h2` и `h3`. Оба хоста стали доступны. Затем я просмотрела таблицу потоков на `s2` и убедилась, что счётчики `n_packets` увеличились. Также я проверила наличие созданных потоков в конфигурационном хранилище OpenDaylight.

![Проверка связности и счётчиков](img/image-10.png)

Config-хранилище содержит желаемую конфигурацию, заданную через RESTCONF, а operational-хранилище отражает фактическое состояние коммутаторов. Если удалить поток непосредственно на коммутаторе через `ovs-ofctl del-flows`, он исчезнет из фактического состояния, но останется в config-хранилище OpenDaylight. Контроллер может восстановить такой поток во время reconciliation, поэтому потоки следует удалять через RESTCONF.

## Этап 4. ACL и статистика

### Задание 4.1 - Запретите ICMP от h1 к h3

На `s1` я установила поток [`flows/acl-icmp-h3.json`](flows/acl-icmp-h3.json) с приоритетом `584`, который блокирует ICMP-трафик от `h1` к `h3`.

```bash
put_flow 1 $STUDENT-acl-icmp-h3 flows/acl-icmp-h3.json
docker exec -d clab-$STUDENT-l4-h3 python3 -m http.server 8080
docker exec clab-$STUDENT-l4-h1 ping -c 2 -W 1 10.$N.4.3 # не проходит
docker exec clab-$STUDENT-l4-h1 curl -s -o /dev/null -w "%{http_code}\n" http://10.$N.4.3:8080/   # 200
docker exec clab-$STUDENT-l4-h1 ping -c 2 10.$N.4.2 # проходит
```

После установки правила ping до `h3` перестал проходить, при этом HTTP-соединение с `h3` и ping до `h2` продолжили работать.

![Проверка ACL](img/image-11.png)

### Задание 4.2 - Статистика через REST

```bash
odl_get "opendaylight-inventory:nodes/node=openflow%3A1/flow-node-inventory:table=0/flow=$STUDENT-acl-icmp-h3/opendaylight-flow-statistics:flow-statistics?content=nonconfig"
docker exec clab-$STUDENT-l4-s1 ovs-ofctl -O OpenFlow13 dump-flows br0 | grep drop
```

Счётчик ACL составил 2 пакета и 196 байт, что соответствует двум ICMP-запросам, отправленным командой `ping -c 2`. HTTP-запрос не учитывался, поскольку ACL соответствует только протоколу ICMP, а ping до `h2` не учитывался из-за другого адреса назначения.

Затем я удалила ACL и проверила восстановление связи:

```bash
del_flow 1 $STUDENT-acl-icmp-h3
docker exec clab-$STUDENT-l4-h1 ping -c 2 10.$N.4.3
```

![Статистика и удаление ACL](img/image-12.png)

## Этап 5. Отказ контроллера

### Задание 5.1 - Режим `secure`

```bash
docker stop clab-$STUDENT-l4-odl
sleep 20
docker exec clab-$STUDENT-l4-s1 ovs-vsctl show | grep -A1 Controller
docker exec clab-$STUDENT-l4-h1 ping -c 3 10.$N.4.2
```

Я остановила контроллер OpenDaylight. Соединение коммутатора с контроллером было потеряно, однако ранее установленные потоки сохранились и связь между `h1` и `h2` продолжила работать.

![Работа в режиме secure](img/image-13.png)

### Задание 5.2 - Режим `standalone`

```bash
docker exec clab-$STUDENT-l4-s1 ovs-vsctl set-fail-mode br0 standalone
docker exec clab-$STUDENT-l4-s2 ovs-vsctl set-fail-mode br0 standalone
sleep 30
docker exec clab-$STUDENT-l4-s2 ovs-ofctl -O OpenFlow13 dump-flows br0
docker exec clab-$STUDENT-l4-h2 ping -c 3 10.$N.4.3 # h2 → h3: для этой пары мы потоков не создавали
```

В режиме `standalone` при отсутствии контроллера OVS самостоятельно выполняет функции обучающего L2-коммутатора. Поэтому связь между `h2` и `h3` появилась без заранее установленных потоков.

![Работа в режиме standalone](img/image-14.png)

### Задание 5.3 - Возврат контроллера

```bash
docker exec clab-$STUDENT-l4-s1 ovs-vsctl set-fail-mode br0 secure
docker exec clab-$STUDENT-l4-s2 ovs-vsctl set-fail-mode br0 secure
docker start clab-$STUDENT-l4-odl && sleep 60
docker exec clab-$STUDENT-l4-s2 ovs-vsctl show | grep -A1 Controller
docker exec clab-$STUDENT-l4-s2 ovs-ofctl -O OpenFlow13 dump-flows br0
```

После остановки OpenDaylight коммутаторы в режиме `secure` потеряли соединение с контроллером, но сохранили ранее установленные потоки, поэтому передача трафика по известным направлениям продолжилась. Новые правила при этом не создавались. После перехода в режим `standalone` OVS начал работать как обычный обучающий L2-коммутатор, благодаря чему появилась связь между `h2` и `h3` без отдельных потоков.

Затем я вернула режим `secure` и запустила OpenDaylight. Контроллер снова подключился к коммутаторам и восстановил все созданные потоки, а их счётчики обнулились. Это подтвердило выполнение reconciliation — согласования конфигурации контроллера с фактическим состоянием коммутаторов. Режим `secure` безопаснее, поскольку не допускает самостоятельную пересылку неизвестного трафика, а `standalone` обеспечивает большую доступность сети при отказе контроллера.

![Возврат контроллера](img/image-15.png)

## Этап 6. Финальный артефакт

После перезапуска контроллера OpenDaylight потоки были установлены заново в процессе reconciliation, поэтому их счётчики пакетов, байтов и времени работы обнулились. Перед выполнением финальной команды я повторно проверила связь от `h1` до `h2` и `h3`. Это создало трафик и позволило получить ненулевые значения счётчиков.

```bash
docker exec clab-$STUDENT-l4-h1 ping -c 3 10.$N.4.2
docker exec clab-$STUDENT-l4-h1 ping -c 3 10.$N.4.3
```

![Повторная проверка связности](img/image-16.png)

После этого я выполнила финальную команду:

```bash
echo "========================================" && \
echo "ЛР4 завершена: $(date '+%d.%m.%Y %H:%M:%S')" && \
echo "Студент: $(whoami)@$(hostname), STUDENT=$STUDENT, N=$N" && \
echo "========================================" && \
docker exec clab-$STUDENT-l4-s2 ovs-vsctl show | grep -E "Bridge|Controller|is_connected|fail_mode" && \
odl_get "opendaylight-inventory:nodes?content=nonconfig&depth=3" | jq -c '[."opendaylight-inventory:nodes".node[].id]' && \
docker exec clab-$STUDENT-l4-s2 ovs-ofctl -O OpenFlow13 dump-flows br0 && \
docker exec clab-$STUDENT-l4-h1 ping -c 2 10.$N.4.3
```

Коммутаторы находились в режиме `secure` и были подключены к контроллеру. В инвентаре OpenDaylight присутствовали узлы `openflow:1` и `openflow:2`, установленные потоки имели ненулевые счётчики, а связь между `h1` и `h3` работала.

![Финальный артефакт](img/image-17.png)

## Таблица потоков

| ID потока | Коммутатор | Приоритет | Условие | Действие |
| --- | --- | ---: | --- | --- |
| `lapshina-s1-1to2` | s1 | 200 | Входной порт 1 | Вывести через порт 2 |
| `lapshina-s1-2to1` | s1 | 200 | Входной порт 2 | Вывести через порт 1 |
| `lapshina-s2-to-h2-ip` | s2 | 200 | Порт 2, IPv4, получатель `10.84.4.2` | Вывести через порт 1 |
| `lapshina-s2-to-h2-arp` | s2 | 200 | Порт 2, ARP-запрос для `10.84.4.2` | Вывести через порт 1 |
| `lapshina-s2-to-h3-ip` | s2 | 200 | Порт 2, IPv4, получатель `10.84.4.3` | Вывести через порт 3 |
| `lapshina-s2-to-h3-arp` | s2 | 200 | Порт 2, ARP-запрос для `10.84.4.3` | Вывести через порт 3 |
| `lapshina-s2-1to2` | s2 | 200 | Входной порт 1 | Вывести через порт 2 |
| `lapshina-s2-3to2` | s2 | 200 | Входной порт 3 | Вывести через порт 2 |
| `lapshina-acl-icmp-h3` | s1 | 584 | Порт 1, IPv4, ICMP, получатель `10.84.4.3` | Отбросить пакет |
| `table-miss` | s1 и s2 | 0 | Пакет не соответствует другим потокам | Отправить контроллеру |

Поток `lapshina-acl-icmp-h3` использовался для проверки ACL и после завершения проверки был удалён через RESTCONF.

## Файлы потоков

- [`flows/s1-1to2.json`](flows/s1-1to2.json)
- [`flows/s1-2to1.json`](flows/s1-2to1.json)
- [`flows/s2-to-h2-ip.json`](flows/s2-to-h2-ip.json)
- [`flows/s2-to-h2-arp.json`](flows/s2-to-h2-arp.json)
- [`flows/s2-to-h3-ip.json`](flows/s2-to-h3-ip.json)
- [`flows/s2-to-h3-arp.json`](flows/s2-to-h3-arp.json)
- [`flows/s2-1to2.json`](flows/s2-1to2.json)
- [`flows/s2-3to2.json`](flows/s2-3to2.json)
- [`flows/acl-icmp-h3.json`](flows/acl-icmp-h3.json)

## Заключение

В ходе лабораторной работы я развернула SDN-топологию с контроллером OpenDaylight и двумя коммутаторами Open vSwitch. Я подключила коммутаторы к контроллеру по протоколу OpenFlow 1.3 и настроила проактивную пересылку трафика с помощью потоков RESTCONF.

Также я создала правило ACL для блокировки ICMP-трафика, проверила его работу и проанализировала счётчики пакетов. При исследовании отказа контроллера я сравнила режимы `secure` и `standalone` и убедилась, что после восстановления соединения OpenDaylight повторно устанавливает потоки в процессе reconciliation. В результате я получила практические навыки настройки и проверки программно-определяемой сети.
