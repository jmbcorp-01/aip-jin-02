#!/usr/bin/env bash
# 판매자 가입·로그인 메일 발송(Amazon SES, 서울)을 준비한다. 한 번만, 대표님 PC의 AWS SSO 로그인으로 실행한다.
#   aws sso login --profile <프로필>
#   AWS_PROFILE=<프로필> bash deploy/s3-aws.sh   # 먼저 한 번 (서버 사용자 noddot-app-server 를 만든다)
#   AWS_PROFILE=<프로필> bash deploy/ses-aws.sh
# 하는 일:
#   1) SES 보내는 도메인 noddot.app 등록 (Easy DKIM) + Route 53에 DKIM CNAME 3개 자동 추가
#   2) 서버 사용자 noddot-app-server 에 "no-reply@noddot.app 으로만 보내기" 권한
#   3) 비밀 noddot/alpha/app-tokens-login 에 AIP_MAIL_FROM 추가 (다른 값은 그대로)
# 처음 SES는 "샌드박스"라 확인한 주소로만 보내진다. 아무 판매자에게나 보내려면 콘솔에서
# SES > 계정 대시보드 > "프로덕션 액세스 요청"을 한 번 보내야 한다(보통 하루 안에 답이 온다).
# 비용: 메일 1,000통에 약 0.1달러.
set -euo pipefail

REGION=ap-northeast-2
DOMAIN=noddot.app
FROM_ADDR="no-reply@$DOMAIN"
USER_NAME=noddot-app-server
SECRET=noddot/alpha/app-tokens-login
export AWS_DEFAULT_REGION=$REGION

ACCT=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCT"

# ---- 1) 보내는 도메인 + DKIM
if ! aws sesv2 get-email-identity --email-identity "$DOMAIN" >/dev/null 2>&1; then
  aws sesv2 create-email-identity --email-identity "$DOMAIN" --tags Key=project,Value=noddot >/dev/null
fi
ZONE=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN." \
  --query "HostedZones[?Name=='$DOMAIN.'].Id | [0]" --output text | sed 's#/hostedzone/##')
TOKENS=$(aws sesv2 get-email-identity --email-identity "$DOMAIN" --query 'DkimAttributes.Tokens' --output text)
CHANGES=""
for t in $TOKENS; do
  CHANGES+="{\"Action\":\"UPSERT\",\"ResourceRecordSet\":{\"Name\":\"$t._domainkey.$DOMAIN\",\"Type\":\"CNAME\",\"TTL\":1800,\"ResourceRecords\":[{\"Value\":\"$t.dkim.amazonses.com\"}]}},"
done
aws route53 change-resource-record-sets --hosted-zone-id "$ZONE" \
  --change-batch "{\"Comment\":\"SES DKIM\",\"Changes\":[${CHANGES%,}]}" >/dev/null
echo "DKIM 레코드 추가 (zone $ZONE). 확인까지 몇 분~1시간"

# ---- 2) 서버 사용자 권한: 이 주소로만 보내기
aws iam get-user --user-name "$USER_NAME" >/dev/null \
  || { echo "먼저 deploy/s3-aws.sh 를 실행해 $USER_NAME 를 만드세요."; exit 1; }
aws iam put-user-policy --user-name "$USER_NAME" --policy-name noddot-mail-send --policy-document "{
  \"Version\": \"2012-10-17\",
  \"Statement\": [{
    \"Effect\": \"Allow\",
    \"Action\": [\"ses:SendEmail\"],
    \"Resource\": \"arn:aws:ses:$REGION:$ACCT:identity/$DOMAIN\",
    \"Condition\": {\"StringEquals\": {\"ses:FromAddress\": \"$FROM_ADDR\"}}
  }]
}"
echo "권한 추가: $USER_NAME → $FROM_ADDR 로 보내기"

# ---- 3) 비밀에 보내는 주소 넣기 (값을 화면에 찍지 않는다)
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
aws secretsmanager get-secret-value --secret-id "$SECRET" --query SecretString --output text > "$TMP"
python3 - "$TMP" "nod. <$FROM_ADDR>" <<'PY'
import json, sys
path, sender = sys.argv[1], sys.argv[2]
d = json.load(open(path))
d["AIP_MAIL_FROM"] = sender
json.dump(d, open(path, "w"), ensure_ascii=False)
PY
aws secretsmanager put-secret-value --secret-id "$SECRET" --secret-string "file://$TMP" >/dev/null
echo "비밀 $SECRET 에 AIP_MAIL_FROM 추가"

echo
echo "남은 일: SES 콘솔(서울) > 계정 대시보드 > 프로덕션 액세스 요청"
echo "  메일 유형: 트랜잭션 / 웹사이트: https://$DOMAIN"
echo "  사용 설명: 판매자 가입·로그인 링크(본인이 요청한 경우만, 하루 수십 통), 반송·수신거부는 SES 기본 처리"
echo "다음 배포부터 서버가 메일을 보냅니다."
