#!/usr/bin/env bash
# 사진 저장소(S3)를 만든다. 한 번만, 대표님 PC의 AWS SSO 로그인으로 실행한다.
#   aws sso login --profile <프로필>
#   AWS_PROFILE=<프로필> bash deploy/s3-aws.sh
# 하는 일 (서울 ap-northeast-2):
#   1) 버킷 noddot-photos-<계정번호>: 공개 접근 전부 차단, 기본 암호화, 버전 관리(실수로 지운 사진 30일 보관)
#   2) 서버 전용 IAM 사용자 noddot-app-server: 이 버킷의 photos/ 아래 읽기·쓰기만
#   3) 그 사용자의 접근 키와 버킷 이름을 Secrets Manager noddot/alpha/app-tokens 에 넣기
# Lightsail 서버에는 IAM 역할을 붙일 수 없어 접근 키를 쓴다. 권한은 사진 폴더로만 좁힌다.
# 비용: 사진 10만 장(장당 약 300KB) 기준 월 1달러 안팎.
# 다음 배포부터 서버가 사진을 S3에 저장한다. 그 전까지는 서버 디스크(/data/photos)에 저장한다.
set -euo pipefail

REGION=ap-northeast-2
USER_NAME=noddot-app-server
SECRET=noddot/alpha/app-tokens
export AWS_DEFAULT_REGION=$REGION

ACCT=$(aws sts get-caller-identity --query Account --output text)
BUCKET=noddot-photos-$ACCT
echo "계정 $ACCT, 버킷 $BUCKET"

# ---- 1) 버킷
if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint=$REGION >/dev/null
fi
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration \
  '{"Rules":[{"ID":"old-versions-30d","Status":"Enabled","Filter":{},"NoncurrentVersionExpiration":{"NoncurrentDays":30},
    "AbortIncompleteMultipartUpload":{"DaysAfterInitiation":1}}]}'
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging 'TagSet=[{Key=project,Value=noddot}]'
echo "버킷 준비됨"

# ---- 2) 서버 전용 사용자
aws iam get-user --user-name "$USER_NAME" >/dev/null 2>&1 \
  || aws iam create-user --user-name "$USER_NAME" --tags Key=project,Value=noddot >/dev/null
POLICY=$(cat <<JSON
{"Version":"2012-10-17","Statement":[
{"Effect":"Allow","Action":["s3:PutObject","s3:GetObject","s3:DeleteObject"],"Resource":"arn:aws:s3:::$BUCKET/photos/*"}]}
JSON
)
aws iam put-user-policy --user-name "$USER_NAME" --policy-name photos --policy-document "$POLICY"

# ---- 3) 접근 키 → 비밀. 이미 비밀에 키가 있으면 새로 만들지 않는다.
HAS_KEY=$(aws secretsmanager get-secret-value --secret-id "$SECRET" --query SecretString --output text \
  | python3 -c 'import json,sys; print("yes" if json.load(sys.stdin).get("AWS_ACCESS_KEY_ID") else "no")')
umask 077
TMP=$(mktemp); KEYJSON=$(mktemp)
trap 'rm -f "$TMP" "$KEYJSON"' EXIT
if [ "$HAS_KEY" = "no" ]; then
  aws iam create-access-key --user-name "$USER_NAME" --output json > "$KEYJSON"
else
  echo '{}' > "$KEYJSON"
fi
aws secretsmanager get-secret-value --secret-id "$SECRET" --query SecretString --output text \
  | BUCKET=$BUCKET KEYJSON=$KEYJSON python3 -c '
import json, os, sys
t = json.load(sys.stdin)
k = json.load(open(os.environ["KEYJSON"])).get("AccessKey")
if k:
    t["AWS_ACCESS_KEY_ID"] = k["AccessKeyId"]
    t["AWS_SECRET_ACCESS_KEY"] = k["SecretAccessKey"]
t["AIP_PHOTO_BUCKET"] = os.environ["BUCKET"]
print(json.dumps(t, ensure_ascii=False))' > "$TMP"
aws secretsmanager put-secret-value --secret-id "$SECRET" --secret-string "file://$TMP" >/dev/null
echo "완료: 다음 배포부터 사진을 s3://$BUCKET/photos/ 에 저장합니다."
