#!/usr/bin/env bash
# DB(PostgreSQL)를 만든다. 한 번만, 대표님 PC의 AWS SSO 로그인으로 실행한다. 월 약 $15가 새로 청구된다.
#   aws sso login --profile <프로필>
#   AWS_PROFILE=<프로필> bash deploy/db-aws.sh
# 하는 일 (서울 ap-northeast-2):
#   1) Lightsail 관리형 PostgreSQL noddot-db (가장 작은 표준 요금제, 공개 접속 끔, 매일 자동 백업)
#   2) 접속 주소를 Secrets Manager noddot/alpha/app-tokens 의 AIP_DATABASE_URL 에 넣기
# 다음 배포(main 병합 또는 deploy 워크플로 수동 실행)부터 서버가 이 DB에 저장한다.
# 이미 있으면 만들지 않고 2)만 다시 한다.
set -euo pipefail

REGION=ap-northeast-2
DB=noddot-db
DBNAME=noddot
DBUSER=noddot
SECRET=noddot/alpha/app-tokens
export AWS_DEFAULT_REGION=$REGION

if ! aws lightsail get-relational-database --relational-database-name "$DB" >/dev/null 2>&1; then
  BLUEPRINT=$(aws lightsail get-relational-database-blueprints \
    --query "sort_by(blueprints[?engine=='postgres' && isEngineDefault], &engineVersion)[-1].blueprintId" --output text)
  BUNDLE=$(aws lightsail get-relational-database-bundles \
    --query "sort_by(bundles[?isActive && !contains(bundleId, '_ha_')], &price)[0].bundleId" --output text)
  PRICE=$(aws lightsail get-relational-database-bundles --query "bundles[?bundleId=='$BUNDLE'].price | [0]" --output text)
  echo "만들 DB: $DB, 엔진 $BLUEPRINT, 요금제 $BUNDLE (월 \$$PRICE)"
  read -r -p "만들까요? (yes 입력) " OK
  [ "$OK" = "yes" ] || { echo "취소"; exit 1; }
  aws lightsail create-relational-database \
    --relational-database-name "$DB" \
    --availability-zone "${REGION}a" \
    --relational-database-blueprint-id "$BLUEPRINT" \
    --relational-database-bundle-id "$BUNDLE" \
    --master-database-name "$DBNAME" \
    --master-username "$DBUSER" \
    --no-publicly-accessible \
    --preferred-backup-window "18:00-18:30" \
    --tags key=project,value=noddot >/dev/null
  echo "DB를 만드는 중입니다 (10~20분)..."
fi

for _ in $(seq 1 90); do
  STATE=$(aws lightsail get-relational-database --relational-database-name "$DB" \
    --query relationalDatabase.state --output text)
  [ "$STATE" = "available" ] && break
  echo "  상태: $STATE"; sleep 20
done
[ "$STATE" = "available" ] || { echo "DB가 아직 준비되지 않았습니다. 잠시 뒤 다시 실행하세요."; exit 1; }

HOST=$(aws lightsail get-relational-database --relational-database-name "$DB" \
  --query relationalDatabase.masterEndpoint.address --output text)
PORT=$(aws lightsail get-relational-database --relational-database-name "$DB" \
  --query relationalDatabase.masterEndpoint.port --output text)
PASS=$(aws lightsail get-relational-database-master-user-password --relational-database-name "$DB" \
  --password-version CURRENT --query masterUserPassword --output text)

umask 077
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
# 비밀 값을 화면에 찍지 않고 기존 비밀(JSON)에 키 하나만 더한다
aws secretsmanager get-secret-value --secret-id "$SECRET" --query SecretString --output text \
  | HOST=$HOST PORT=$PORT PASS=$PASS DBUSER=$DBUSER DBNAME=$DBNAME python3 -c '
import json, os, sys, urllib.parse as u
t = json.load(sys.stdin)
t["AIP_DATABASE_URL"] = "postgresql://{}:{}@{}:{}/{}?sslmode=require".format(
    os.environ["DBUSER"], u.quote(os.environ["PASS"], safe=""), os.environ["HOST"], os.environ["PORT"], os.environ["DBNAME"])
print(json.dumps(t, ensure_ascii=False))' > "$TMP"
aws secretsmanager put-secret-value --secret-id "$SECRET" --secret-string "file://$TMP" >/dev/null
echo "완료: $DB ($HOST). 다음 배포부터 DB에 저장합니다."
echo "DB가 비어 있으면 서버가 첫 시작 때 디스크 파일(/data/state.pkl)의 데이터를 DB로 옮깁니다."
