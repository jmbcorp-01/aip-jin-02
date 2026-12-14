"""메일 보내기 (판매자 가입·로그인 링크).

AIP_MAIL_FROM(예: "nod. <no-reply@noddot.app>")이 있으면 Amazon SES(서울)로 보낸다. 자격 증명은 서버의
AWS_ACCESS_KEY_ID/SECRET(IAM 사용자 noddot-app-server, deploy/ses-aws.sh가 ses:SendEmail 권한을 붙임).
없으면 보내지 않고 로그에 남긴다: 실서비스(AIP_USER_AUTH=required)에서는 MAIL_NOT_CONFIGURED 오류,
데모·로컬에서는 응답에 링크를 넣어 바로 눌러 볼 수 있게 한다(rpc_http).
"""
from __future__ import annotations

import logging
import os

log = logging.getLogger("aip.mail")


def configured() -> bool:
    return bool(os.environ.get("AIP_MAIL_FROM", "").strip())


def send(to: str, subject: str, body: str) -> None:
    sender = os.environ.get("AIP_MAIL_FROM", "").strip()
    if not sender:
        log.info("메일 미설정: %s 에게 보낼 '%s' 를 보내지 않음", to.split("@")[-1], subject)
        return
    import boto3  # 필요할 때만

    boto3.client("sesv2", region_name=os.environ.get("AIP_MAIL_REGION", "ap-northeast-2")).send_email(
        FromEmailAddress=sender,
        Destination={"ToAddresses": [to]},
        Content={"Simple": {"Subject": {"Data": subject, "Charset": "UTF-8"},
                            "Body": {"Text": {"Data": body, "Charset": "UTF-8"}}}},
    )
