#!/usr/bin/env bash
# 회사 메일 받기: @noddot.app 으로 온 메일을 SES(서울)가 받아 S3에 두고, 대표님 메일함으로 넘긴다.
# 한 번만, 대표님 PC의 AWS 로그인으로 실행한다 (ses-aws.sh 를 먼저 한 번 실행해 둔 상태).
#   AWS_PROFILE=<프로필> bash deploy/mail-inbound-aws.sh <넘겨 받을 메일 주소>
# 하는 일:
#   1) S3 버킷 noddot-mail-inbox-<계정> (원본 보관 365일, 공개 차단, SES만 쓰기)
#   2) Lambda noddot-mail-forward (deploy/mail-forward/lambda_function.py)
#   3) SES 수신 규칙(이미 켜진 모음이 있으면 거기에 더함, 2026-12 현재 NORIVA의 noriva-mail): noddot.app 의 모든 주소 → S3 저장 → Lambda (스팸·바이러스 검사 켬)
#   4) Route 53 MX: noddot.app → inbound-smtp.ap-northeast-2.amazonaws.com (MX가 이미 있으면 멈춘다)
# 공개 주소는 help@noddot.app. 다른 주소(privacy@ 등)로 와도 같은 곳으로 넘어간다.
# 비용: 받는 메일 1,000통에 약 0.1달러 + S3·Lambda 몇 원.
set -euo pipefail

FORWARD_TO="${1:?넘겨 받을 메일 주소}"
REGION=ap-northeast-2
DOMAIN=noddot.app
FROM_ADDR="help@$DOMAIN"
FN=noddot-mail-forward
ROLE=noddot-mail-forward
RULESET=noddot-inbound
PREFIX=inbox/
export AWS_DEFAULT_REGION=$REGION
HERE="$(cd "$(dirname "$0")" && pwd)"

ACCT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="noddot-mail-inbox-$ACCT"
echo "계정 $ACCT"

aws sesv2 get-email-identity --email-identity "$DOMAIN" --query VerifiedForSendingStatus --output text | grep -q True \
  || { echo "$DOMAIN 이 SES에서 아직 확인되지 않았습니다. deploy/ses-aws.sh 먼저."; exit 1; }

# ---- 4 먼저 확인) 다른 메일 서비스의 MX가 있으면 건드리지 않는다
ZONE=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN." \
  --query "HostedZones[?Name=='$DOMAIN.'].Id | [0]" --output text | sed 's#/hostedzone/##')
MX=$(aws route53 list-resource-record-sets --hosted-zone-id "$ZONE" \
  --query "ResourceRecordSets[?Name=='$DOMAIN.' && Type=='MX'].ResourceRecords[].Value" --output text)
if [ -n "$MX" ] && ! echo "$MX" | grep -q "inbound-smtp.$REGION.amazonaws.com"; then
  echo "이미 다른 MX가 있습니다: $MX — 멈춥니다."; exit 1
fi

# ---- 0) 수신 규칙 모음: 지역마다 하나만 켤 수 있다. 이미 켜진 모음(예: NORIVA의 noriva-mail)이 있으면 거기에 noddot 규칙만 더한다
ACTIVE=$(aws ses describe-active-receipt-rule-set --query Metadata.Name --output text 2>/dev/null || true)
if [ -z "$ACTIVE" ] || [ "$ACTIVE" = "None" ]; then
  aws ses describe-receipt-rule-set --rule-set-name "$RULESET" >/dev/null 2>&1 \
    || aws ses create-receipt-rule-set --rule-set-name "$RULESET"
  aws ses set-active-receipt-rule-set --rule-set-name "$RULESET"
  ACTIVE=$RULESET
fi
[ "$ACTIVE" = "$RULESET" ] || echo "이미 켜진 규칙 모음 $ACTIVE 에 noddot 규칙을 더합니다. 그 모음을 코드(CDK)로 다시 배포하면 이 규칙이 지워질 수 있으니, 그때는 이 스크립트를 다시 실행하세요."

# ---- 1) S3
if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint=$REGION >/dev/null
fi
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration \
  "{\"Rules\":[{\"ID\":\"expire\",\"Status\":\"Enabled\",\"Filter\":{\"Prefix\":\"$PREFIX\"},\"Expiration\":{\"Days\":365}}]}"
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{
  \"Version\":\"2012-10-17\",
  \"Statement\":[{\"Sid\":\"SesPut\",\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"ses.amazonaws.com\"},
    \"Action\":\"s3:PutObject\",\"Resource\":\"arn:aws:s3:::$BUCKET/$PREFIX*\",
    \"Condition\":{\"StringEquals\":{\"AWS:SourceAccount\":\"$ACCT\"},
      \"ArnLike\":{\"AWS:SourceArn\":\"arn:aws:ses:$REGION:$ACCT:receipt-rule-set/$ACTIVE:receipt-rule/*\"}}}]}"
echo "S3 $BUCKET 준비"

# ---- 2) Lambda (역할 + 코드)
if ! aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  aws iam create-role --role-name "$ROLE" --assume-role-policy-document \
    '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  sleep 10
fi
aws iam put-role-policy --role-name "$ROLE" --policy-name forward --policy-document "{
  \"Version\":\"2012-10-17\",\"Statement\":[
   {\"Effect\":\"Allow\",\"Action\":[\"logs:CreateLogGroup\",\"logs:CreateLogStream\",\"logs:PutLogEvents\"],\"Resource\":\"arn:aws:logs:$REGION:$ACCT:*\"},
   {\"Effect\":\"Allow\",\"Action\":\"s3:GetObject\",\"Resource\":\"arn:aws:s3:::$BUCKET/$PREFIX*\"},
   {\"Effect\":\"Allow\",\"Action\":[\"ses:SendEmail\",\"ses:SendRawEmail\"],\"Resource\":\"*\",
    \"Condition\":{\"StringEquals\":{\"ses:FromAddress\":\"$FROM_ADDR\"}}}]}"
ZIP=$(mktemp -d)/fn.zip
python3 - "$HERE/mail-forward/lambda_function.py" "$ZIP" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[2], "w") as z:
    z.write(sys.argv[1], "lambda_function.py")
PY
ENV="Variables={BUCKET=$BUCKET,PREFIX=$PREFIX,FORWARD_TO=$FORWARD_TO,FROM_ADDR=$FROM_ADDR}"
if aws lambda get-function --function-name "$FN" >/dev/null 2>&1; then
  aws lambda update-function-code --function-name "$FN" --zip-file "fileb://$ZIP" >/dev/null
  aws lambda wait function-updated --function-name "$FN"
  aws lambda update-function-configuration --function-name "$FN" --environment "$ENV" >/dev/null
else
  aws lambda create-function --function-name "$FN" --runtime python3.12 --handler lambda_function.lambda_handler \
    --role "arn:aws:iam::$ACCT:role/$ROLE" --zip-file "fileb://$ZIP" --timeout 30 --memory-size 256 \
    --environment "$ENV" --tags project=noddot >/dev/null
fi
aws lambda wait function-active-v2 --function-name "$FN"
aws lambda add-permission --function-name "$FN" --statement-id ses-invoke --action lambda:InvokeFunction \
  --principal ses.amazonaws.com --source-account "$ACCT" >/dev/null 2>&1 || true
echo "Lambda $FN 준비 → $FORWARD_TO"

RULE="{\"Name\":\"noddot-to-owner\",\"Enabled\":true,\"ScanEnabled\":true,\"TlsPolicy\":\"Optional\",
  \"Recipients\":[\"$DOMAIN\"],
  \"Actions\":[{\"S3Action\":{\"BucketName\":\"$BUCKET\",\"ObjectKeyPrefix\":\"$PREFIX\"}},
             {\"LambdaAction\":{\"FunctionArn\":\"arn:aws:lambda:$REGION:$ACCT:function:$FN\",\"InvocationType\":\"Event\"}}]}"
if aws ses describe-receipt-rule --rule-set-name "$ACTIVE" --rule-name noddot-to-owner >/dev/null 2>&1; then
  aws ses update-receipt-rule --rule-set-name "$ACTIVE" --rule "$RULE"
else
  aws ses create-receipt-rule --rule-set-name "$ACTIVE" --rule "$RULE"
fi
echo "수신 규칙 $ACTIVE/noddot-to-owner"

# ---- 4) MX
aws route53 change-resource-record-sets --hosted-zone-id "$ZONE" --change-batch "{\"Comment\":\"SES inbound\",\"Changes\":[
  {\"Action\":\"UPSERT\",\"ResourceRecordSet\":{\"Name\":\"$DOMAIN\",\"Type\":\"MX\",\"TTL\":300,
   \"ResourceRecords\":[{\"Value\":\"10 inbound-smtp.$REGION.amazonaws.com\"}]}}]}" --query ChangeInfo.Status --output text
echo "MX 추가. 몇 분 뒤 아무 메일에서 $FROM_ADDR 로 보내 보세요."

# 샌드박스면 받는 주소도 확인돼야 넘길 수 있다
if [ "$(aws sesv2 get-account --query ProductionAccessEnabled --output text)" != "True" ]; then
  aws sesv2 create-email-identity --email-identity "$FORWARD_TO" >/dev/null 2>&1 || true
  echo "SES가 아직 샌드박스라, $FORWARD_TO 로 온 AWS 확인 메일의 링크를 한 번 눌러 주세요."
fi
