"""noddot.app 으로 온 메일을 대표님 메일함으로 넘겨 준다 (SES 수신 → S3 → 이 함수).

- 보낸 사람(From)은 help@noddot.app 으로 바꾸고, 원래 보낸 사람은 Reply-To 에 넣는다.
  그래서 받은 메일에서 '답장'을 누르면 원래 보낸 사람에게 간다.
- 스팸·바이러스 검사에서 걸린 메일은 넘기지 않는다(원본은 S3에 남는다).
환경 변수: BUCKET, PREFIX, FORWARD_TO, FROM_ADDR
"""
import email
import email.policy
import email.utils
import os

import boto3

s3 = boto3.client("s3")
ses = boto3.client("sesv2")

DROP = ("DKIM-Signature", "Return-Path", "Sender", "Message-ID", "Reply-To",
        "From", "To", "Cc", "Bcc")


def _forwardable(raw: bytes, original_to: str) -> bytes:
    msg = email.message_from_bytes(raw, policy=email.policy.SMTP)
    orig_from = msg.get("From", "")
    name, addr = email.utils.parseaddr(orig_from)
    reply_to = msg.get("Reply-To") or orig_from
    for h in DROP:
        del msg[h]
    label = (name or addr or "알 수 없음").replace('"', "")
    msg["From"] = email.utils.formataddr((f"{label} (nod. {original_to})", os.environ["FROM_ADDR"]))
    msg["Reply-To"] = reply_to
    msg["To"] = os.environ["FORWARD_TO"]
    return msg.as_bytes()


def lambda_handler(event, _ctx):
    for rec in event.get("Records", []):
        ses_ev = rec["ses"]
        receipt = ses_ev["receipt"]
        if any(receipt.get(k, {}).get("status") == "FAIL" for k in ("spamVerdict", "virusVerdict")):
            print("스팸/바이러스로 넘기지 않음", ses_ev["mail"]["messageId"])
            continue
        key = os.environ.get("PREFIX", "") + ses_ev["mail"]["messageId"]
        raw = s3.get_object(Bucket=os.environ["BUCKET"], Key=key)["Body"].read()
        to = ",".join(receipt.get("recipients", [])) or "noddot.app"
        ses.send_email(Content={"Raw": {"Data": _forwardable(raw, to)}},
                       Destination={"ToAddresses": [os.environ["FORWARD_TO"]]},
                       FromEmailAddress=os.environ["FROM_ADDR"])
        print("넘김", ses_ev["mail"]["messageId"], "→", to)
    return {"ok": True}
