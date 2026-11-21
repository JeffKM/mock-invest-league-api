#!/bin/bash
# 46단계: 장 중 틱 방송을 흉내 낸다. 서버 /opt/league 에서 돌린다(장 밖에도 푸시 서버에 방송 부하를 거는 용도).
#   ./p12-push-load.sh [초=600] [간격초=1] [대회=999999]
# 본 API 가 보내는 것과 같은 채널(league:v1:push:contest:<대회>)에 약 2KB 메시지를 간격마다 PUBLISH 한다.
# 실제 틱(5분)보다 훨씬 잦게 보내 짧은 시간에 방송을 많이 쌓는다. 대회 번호는 실제 대회와 겹치지 않게 999999.
# 메시지의 id·sentAt 으로 노트북 sse_clients.py 가 받은 수와 지연을 센다.
set -uo pipefail
cd "$(dirname "$0")"   # .env 에서 Redis 비밀번호를 읽는다(46단계)
DUR="${1:-600}"
GAP="${2:-1}"
CONTEST="${3:-999999}"
PAD=$(printf 'x%.0s' $(seq 1 1900))   # 순위 20명·가격 묶음과 비슷한 크기
end=$(( $(date +%s) + DUR ))
i=0
# redis-cli 하나에 명령을 줄로 흘려 보낸다(매번 docker exec 를 띄우지 않게). 줄마다 받은 Redis 구독자 수가 돌아온다(SSE 연결 수가 아니라 푸시 서버 수 = 1)
while [ "$(date +%s)" -lt "$end" ]; do
  i=$((i + 1))
  printf "PUBLISH league:v1:push:contest:%s '{\"id\":%d,\"sentAt\":%s,\"pad\":\"%s\"}'\n" "$CONTEST" "$i" "$(date +%s%3N)" "$PAD"
  sleep "$GAP"
done | docker exec -i -e REDISCLI_AUTH="$(sed -n "s/^REDIS_PASSWORD=//p" .env)" league-redis redis-cli | awk '{n++; s=$1} n % 30 == 0 {print strftime("%H:%M:%S", systime(), 1), "방송", n, "번째, Redis 구독자(푸시 서버 수)", s}'
echo "끝"
