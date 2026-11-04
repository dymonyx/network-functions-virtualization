#!/bin/bash
set -e

: "${STUDENT:?Не задана переменная STUDENT}"
: "${N:?Не задана переменная N}"

export ODL=http://10.104.$N.100:8181

put_flow() {
  curl -s -u admin:admin -X PUT -H "Content-Type: application/json" -d @"$3" \
    -o /dev/null -w "PUT $2: %{http_code}\n" \
    "$ODL/rests/data/opendaylight-inventory:nodes/node=openflow%3A$1/flow-node-inventory:table=0/flow=$2"
}

for file in flows/*.json; do
  name=$(basename "$file" .json)
  id="$STUDENT-$name"

  case "$name" in
    s1-*|acl-*) switch=1 ;;
    s2-*) switch=2 ;;
    *)
      echo "Не удалось определить коммутатор для $file"
      exit 1
      ;;
  esac

  put_flow "$switch" "$id" "$file"
done
