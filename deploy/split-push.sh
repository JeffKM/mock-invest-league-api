#!/bin/bash
# 46단계: 푸시 서버를 본 API 서버에서 떼어 새 EC2 로 옮긴다. 노트북에서 한 번 돌린다(긴 명령을 붙여 넣다 깨지지 않게).
#   deploy/split-push.sh <본 API 서버 IP> <푸시 서버 IP> <본 API 서버 사설 IP>
# 순서: 푸시 서버 첫 설정 → 본 API 서버 .env 에 Redis 비밀번호(없을 때만, 화면에 안 찍음) → 본 API 재배포(같은 이미지, 기존 푸시가 내려감)
#   → 푸시 서버에 파일·.env(비밀번호는 서버끼리 파이프로 복사) → 푸시 배포 → 방송 한 번 보내 구독자 수 확인
set -euo pipefail
APP="${1:?사용법: deploy/split-push.sh <본 API IP> <푸시 IP> <본 API 사설 IP>}"
PUSH="${2:?푸시 서버 IP}"
PRIV="${3:?본 API 서버 사설 IP}"
KEY="${KEY:-$HOME/.ssh/league.pem}"
DIR="$(cd "$(dirname "$0")" && pwd)"
app() { ssh -i "$KEY" "ec2-user@$APP" "$@"; }
push() { ssh -i "$KEY" "ec2-user@$PUSH" "$@"; }

echo "== 1. 푸시 서버 첫 설정(Docker, compose, 스왑, conntrack)"
scp -i "$KEY" "$DIR/ec2-setup.sh" "ec2-user@$PUSH:~/"
push 'test -d /opt/league-push && echo "이미 설정됨" || sudo bash ~/ec2-setup.sh'

echo "== 2. 본 API 서버: 시계 고정 줄 지우기, Redis 비밀번호(없을 때만)"
app 'cd /opt/league && sed -i "/^LEAGUE_CLOCK_FIXED=/d" .env && (grep -q "^REDIS_PASSWORD=" .env || printf "REDIS_PASSWORD=%s\n" "$(openssl rand -hex 32)" >> .env) && cut -d= -f1 .env | grep -n REDIS'

echo "== 3. 본 API 서버: 새 compose 올리고 같은 이미지로 다시 배포(push 컨테이너는 고아로 지워진다)"
"$DIR/upload.sh" "$APP" "$KEY" > /dev/null
app 'cd /opt/league && ./deploy.sh "$(cat .deployed-image)" 2>&1 | tail -3 && docker ps --format "{{.Names}} {{.Status}} {{.Ports}}"'

echo "== 4. 푸시 서버: 파일 올리고 .env 채우기"
"$DIR/upload.sh" --push "$PUSH" "$KEY" > /dev/null
push "sed -i 's/^REDIS_HOST=.*/REDIS_HOST=$PRIV/' /opt/league-push/.env"
app 'grep "^REDIS_PASSWORD=" /opt/league/.env' | push 'sed -i "/^REDIS_PASSWORD=/d" /opt/league-push/.env && cat >> /opt/league-push/.env && cut -d= -f1 /opt/league-push/.env'

echo "== 5. 푸시 서버 배포(본 API 와 같은 커밋의 -push 이미지)"
IMG="$(app 'cat /opt/league/.deployed-image')"
push "cd /opt/league-push && ./deploy.sh $IMG 2>&1 | tail -3 && docker ps --format '{{.Names}} {{.Status}}'"

echo "== 6. 확인: 바깥에서 SSE 로 붙고, 본 API 서버 Redis 에서 한 번 보낸다"
curl -sN --max-time 8 "http://$PUSH:8081/contests/999999/stream" > /tmp/split-push-sse.txt &
CURL=$!
sleep 3
app 'cd /opt/league && docker exec -e REDISCLI_AUTH="$(sed -n "s/^REDIS_PASSWORD=//p" .env)" league-redis redis-cli PUBLISH league:v1:push:contest:999999 "{\"split\":1}"' | sed 's/^/Redis 구독자 수(1 이어야 함): /'
wait "$CURL" 2> /dev/null || true
grep -A1 '^event:tick' /tmp/split-push-sse.txt || { echo "SSE 로 메시지가 오지 않았습니다" >&2; cat /tmp/split-push-sse.txt; exit 1; }
rm -f /tmp/split-push-sse.txt
echo "완료. 다음: league-app 보안 그룹의 8081 규칙은 이제 지워도 된다"
