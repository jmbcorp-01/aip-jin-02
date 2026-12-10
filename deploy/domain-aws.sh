#!/usr/bin/env bash
# noddot.app 도메인 (Route 53). bootstrap-aws.sh 다음에, 같은 AWS 로그인으로 실행한다.
#   bash deploy/domain-aws.sh check                  # 구매 가능 여부와 가격만 본다 (돈 안 듦)
#   bash deploy/domain-aws.sh register contact.json  # 1년 구매, 자동 갱신, WHOIS 개인정보 가림 (돈 듦, 되돌릴 수 없음)
#   bash deploy/domain-aws.sh dns                    # noddot.app, api, app, admin, seller → 서버 고정 IP
# contact.json 형식: Route 53 ContactDetail (FirstName, LastName, ContactType, AddressLine1, City, CountryCode, ZipCode, PhoneNumber "+82.1012345678", Email)
set -euo pipefail

DOMAIN=noddot.app
REGION=ap-northeast-2
STATIC_IP=noddot-alpha-ip
R53D="aws route53domains --region us-east-1"

case "${1:-}" in
  check)
    $R53D check-domain-availability --domain-name "$DOMAIN" --query Availability --output text
    $R53D list-prices --tld app --query 'Prices[0].{등록:RegistrationPrice,갱신:RenewalPrice}' --output json
    ;;
  register)
    C="file://${2:?contact.json 경로}"
    $R53D register-domain --domain-name "$DOMAIN" --duration-in-years 1 --auto-renew \
      --admin-contact "$C" --registrant-contact "$C" --tech-contact "$C" \
      --privacy-protect-admin-contact --privacy-protect-registrant-contact --privacy-protect-tech-contact
    echo "등록 요청 접수. 등록자 이메일로 온 확인 메일을 눌러야 끝납니다."
    ;;
  dns)
    IP=$(aws lightsail get-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" --query staticIp.ipAddress --output text)
    ZONE=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN." --query "HostedZones[?Name=='$DOMAIN.'].Id | [0]" --output text)
    [ "$ZONE" != "None" ] || { echo "호스팅 영역이 아직 없습니다 (도메인 등록이 끝나면 생깁니다)"; exit 1; }
    CHANGES=$(python3 - "$DOMAIN" "$IP" <<'PY'
import json, sys
d, ip = sys.argv[1:]
names = [d] + [f"{s}.{d}" for s in ("api", "app", "admin", "seller")]
print(json.dumps({"Changes": [{"Action": "UPSERT", "ResourceRecordSet": {
    "Name": n, "Type": "A", "TTL": 300, "ResourceRecords": [{"Value": ip}]}} for n in names]}))
PY
)
    aws route53 change-resource-record-sets --hosted-zone-id "$ZONE" --change-batch "$CHANGES" --query ChangeInfo.Status --output text
    echo "$DOMAIN 외 4개 → $IP"
    ;;
  *) sed -n 2,7p "$0"; exit 1 ;;
esac
