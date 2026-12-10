#!/usr/bin/env bash
# 처음 한 번만, 대표님 PC의 AWS SSO 로그인으로 실행한다. 여러 번 실행해도 이미 있는 것은 건너뛴다.
#   aws sso login --profile <프로필>
#   AWS_PROFILE=<프로필> bash deploy/bootstrap-aws.sh
# 만드는 것 (서울 ap-northeast-2):
#   1) GitHub OIDC 배포 역할 noddot-github-deploy (이 저장소 main 브랜치만, OIDC 공급자는 계정에 있는 것을 씀)
#   2) 운영자·판매자 토큰 비밀 noddot/alpha/app-tokens (무작위 생성)
#   3) Lightsail 서버 noddot-alpha (Ubuntu 24.04, 2GB) + 고정 IP + 80/443 열기
# 도메인 구매와 DNS 연결은 deploy/domain-aws.sh.
set -euo pipefail

REGION=ap-northeast-2
ROLE=noddot-github-deploy
INSTANCE=noddot-alpha
STATIC_IP=noddot-alpha-ip
SECRET=noddot/alpha/app-tokens
GH_OWNER=jmbcorp-01
GH_OWNER_ID=146903547
GH_REPO=aip-jin-02
GH_REPO_ID=1489222003
HERE="$(cd "$(dirname "$0")" && pwd)"

ACCT=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCT, 리전 $REGION"

# ---- 1) OIDC 배포 역할
OIDC_ARN="arn:aws:iam::$ACCT:oidc-provider/token.actions.githubusercontent.com"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_ARN" >/dev/null \
  || { echo "OIDC 공급자가 없습니다: $OIDC_ARN"; exit 1; }

TRUST=$(cat <<JSON
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Federated":"$OIDC_ARN"},
"Action":"sts:AssumeRoleWithWebIdentity",
"Condition":{"StringEquals":{"token.actions.githubusercontent.com:aud":"sts.amazonaws.com"},
"StringLike":{"token.actions.githubusercontent.com:sub":[
"repo:$GH_OWNER/$GH_REPO:ref:refs/heads/main",
"repo:$GH_OWNER@$GH_OWNER_ID/$GH_REPO@$GH_REPO_ID:ref:refs/heads/main"]}}}]}
JSON
)
if aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name "$ROLE" --policy-document "$TRUST"
else
  aws iam create-role --role-name "$ROLE" --assume-role-policy-document "$TRUST" \
    --description "GitHub Actions deploy for $GH_OWNER/$GH_REPO (main)" --max-session-duration 3600 >/dev/null
fi
POLICY=$(cat <<JSON
{"Version":"2012-10-17","Statement":[
{"Effect":"Allow","Action":["lightsail:GetInstanceAccessDetails","lightsail:GetInstance"],"Resource":"*"},
{"Effect":"Allow","Action":"secretsmanager:GetSecretValue","Resource":"arn:aws:secretsmanager:$REGION:$ACCT:secret:$SECRET-*"}]}
JSON
)
aws iam put-role-policy --role-name "$ROLE" --policy-name deploy --policy-document "$POLICY"
echo "역할: arn:aws:iam::$ACCT:role/$ROLE"

# ---- 2) 토큰 비밀
if ! aws secretsmanager describe-secret --region "$REGION" --secret-id "$SECRET" >/dev/null 2>&1; then
  TOKENS=$(python3 - <<'PY'
import json, secrets
t = lambda p: f"{p}-{secrets.token_urlsafe(32)}"
print(json.dumps({
  "AIP_OPERATORS_JSON": {
    t("op"): {"operator_id": "opr_ALICE00001", "name": "운영자 A", "roles": ["reviewer", "trust_safety", "policy_admin", "proxy_ops"]},
    t("op"): {"operator_id": "opr_BOB0000001", "name": "운영자 B", "roles": ["reviewer", "policy_admin", "proxy_ops"]},
    t("op"): {"operator_id": "opr_VIEWER0001", "name": "조회 전용", "roles": []}},
  "AIP_SELLER_KEYS_JSON": {
    t("sk"): "slr_NEWSHOP0001", t("sk"): "slr_BEAUTYSHOP01", t("sk"): "slr_GADGETMALL01"}}, ensure_ascii=False))
PY
)
  aws secretsmanager create-secret --region "$REGION" --name "$SECRET" \
    --description "noddot alpha: 관제 운영자 토큰, 판매자 API 키" --secret-string "$TOKENS" >/dev/null
  echo "토큰 비밀 생성: $SECRET (AWS 콘솔 Secrets Manager에서 값 확인)"
fi

# ---- 3) Lightsail 서버
if ! aws lightsail get-instance --region "$REGION" --instance-name "$INSTANCE" >/dev/null 2>&1; then
  BUNDLE=$(aws lightsail get-bundles --region "$REGION" --output json | python3 -c '
import json, sys
b = [x for x in json.load(sys.stdin)["bundles"] if x["isActive"] and x["ramSizeInGb"] == 2.0
     and "LINUX_UNIX" in x["supportedPlatforms"] and x.get("publicIpv4AddressCount", 1) >= 1
     and "ipv6" not in x["bundleId"]]
print(sorted(b, key=lambda x: x["price"])[0]["bundleId"])')
  echo "번들 $BUNDLE"
  aws lightsail create-instances --region "$REGION" --instance-names "$INSTANCE" \
    --availability-zone "${REGION}a" --blueprint-id ubuntu_24_04 --bundle-id "$BUNDLE" \
    --user-data "file://$HERE/lightsail-user-data.sh" --tags key=project,value=noddot >/dev/null
  echo "서버 생성 중..."
  for i in $(seq 1 60); do
    [ "$(aws lightsail get-instance --region "$REGION" --instance-name "$INSTANCE" --query instance.state.name --output text)" = running ] && break
    sleep 5
  done
fi
aws lightsail get-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" >/dev/null 2>&1 \
  || aws lightsail allocate-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" >/dev/null
ATTACHED=$(aws lightsail get-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" --query staticIp.attachedTo --output text)
[ "$ATTACHED" = "$INSTANCE" ] || aws lightsail attach-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" --instance-name "$INSTANCE" >/dev/null
aws lightsail put-instance-public-ports --region "$REGION" --instance-name "$INSTANCE" --port-infos \
  fromPort=22,toPort=22,protocol=tcp fromPort=80,toPort=80,protocol=tcp \
  fromPort=443,toPort=443,protocol=tcp fromPort=443,toPort=443,protocol=udp >/dev/null
IP=$(aws lightsail get-static-ip --region "$REGION" --static-ip-name "$STATIC_IP" --query staticIp.ipAddress --output text)
echo "서버 $INSTANCE 고정 IP: $IP"
