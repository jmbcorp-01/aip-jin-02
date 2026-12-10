#!/usr/bin/env bash
# 감시·백업을 켠다. 한 번만, 대표님 PC의 AWS SSO 로그인으로 실행한다. 다시 실행해도 안전하다.
#   aws sso login --profile <프로필>
#   AWS_PROFILE=<프로필> bash deploy/monitor-aws.sh
# 하는 일 (서울 ap-northeast-2):
#   1) 서버 noddot-alpha 자동 스냅숏: 매일 새벽 3시(한국), 최근 7개 보관. 서버 디스크(/data의 상태 파일·사진 포함)를 통째로 백업
#   2) 알림 받을 메일 등록 (AWS가 확인 메일을 보냄 → 메일의 링크를 눌러야 알림이 옴)
#   3) 서버 경보: 상태 확인 실패, CPU 80% 이상 10분, CPU 버스트 잔량 20% 이하
#   4) DB(noddot-db)가 있으면: CPU 80% 이상 10분, 남은 저장 공간 2GB 이하 (DB 백업은 db-aws.sh가 이미 매일 켬)
# 비용: 스냅숏 저장 GB당 월 $0.05 (서버 디스크 60GB 기준 월 3달러 안팎). 경보 요금은 Lightsail 요금표 확인(소액).
# 서비스 응답 감시는 GitHub Actions uptime 워크플로가 10분마다 한다 (.github/workflows/uptime.yml).
set -euo pipefail

REGION=ap-northeast-2
INSTANCE=noddot-alpha
DB=noddot-db
export AWS_DEFAULT_REGION=$REGION

echo "1) 자동 스냅숏 켜기"
aws lightsail enable-add-on --resource-name "$INSTANCE" \
  --add-on-request 'addOnType=AutoSnapshot,autoSnapshotAddOnRequest={snapshotTimeOfDay=18:00}' >/dev/null
echo "   매일 18:00 UTC(한국 03:00), 7개 보관"

echo "2) 알림 메일"
EXISTING=$(aws lightsail get-contact-methods --protocols Email --query 'contactMethods[0].contactEndpoint' --output text 2>/dev/null || true)
if [ -z "$EXISTING" ] || [ "$EXISTING" = "None" ]; then
  read -r -p "   경보를 받을 메일 주소: " EMAIL
  aws lightsail create-contact-method --protocol Email --contact-endpoint "$EMAIL" >/dev/null
  echo "   $EMAIL 로 AWS 확인 메일을 보냈습니다. 메일의 링크를 눌러 주세요."
else
  echo "   이미 등록됨: $EXISTING"
fi

alarm() {  # 이름 지표 리소스 비교 기준값 [구간수]
  aws lightsail put-alarm --alarm-name "$1" --metric-name "$2" --monitored-resource-name "$3" \
    --comparison-operator "$4" --threshold "$5" --evaluation-periods "${6:-2}" --datapoints-to-alarm "${6:-2}" \
    --treat-missing-data notBreaching --contact-protocols Email --notification-triggers ALARM OK \
    --notification-enabled >/dev/null
  echo "   경보 $1"
}

echo "3) 서버 경보"
alarm noddot-alpha-status StatusCheckFailed "$INSTANCE" GreaterThanOrEqualToThreshold 1 1
alarm noddot-alpha-cpu CPUUtilization "$INSTANCE" GreaterThanOrEqualToThreshold 80 2
alarm noddot-alpha-burst BurstCapacityPercentage "$INSTANCE" LessThanOrEqualToThreshold 20 2

if aws lightsail get-relational-database --relational-database-name "$DB" >/dev/null 2>&1; then
  echo "4) DB 경보"
  alarm noddot-db-cpu CPUUtilization "$DB" GreaterThanOrEqualToThreshold 80 2
  alarm noddot-db-storage FreeStorageSpace "$DB" LessThanOrEqualToThreshold 2147483648 1
else
  echo "4) DB가 아직 없어 건너뜀 (db-aws.sh 뒤에 다시 실행하세요)"
fi

echo "끝. Lightsail 콘솔 > noddot-alpha > 스냅숏·지표 탭에서 확인할 수 있습니다."
