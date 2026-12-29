"""Private Simply cron worker. No third-party dependencies or public endpoint."""
import argparse
import getpass
import hashlib
import json
import os
import re
import secrets
import smtplib
import ssl
import sys
import urllib.request
from email.message import EmailMessage
from email.utils import formatdate
from pathlib import Path

BASE = Path(__file__).resolve().parent
CONFIG = BASE / "receipt-config.json"
SENDER = "no-reply@pistolkomiteen.dk"
PORTAL = "https://staevner.pistolkomiteen.dk/staevner/"
API = "https://woowctivebukuxuchxkr.supabase.co/rest/v1/rpc/pistol_receipt_worker"
TLS = ssl.create_default_context()


def configure():
    if CONFIG.exists():
        raise RuntimeError("Configuration already exists; edit privately to rotate.")
    password = getpass.getpass("Simply SMTP password: ")
    if not password:
        raise ValueError("Empty password")
    token = secrets.token_hex(32)
    fd = os.open(CONFIG, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump({"token": token, "smtp_password": password}, f)
    print("Share only this SHA-256 hash with the administrator:")
    print(hashlib.sha256(token.encode()).hexdigest())


def public_key():
    source = (BASE.parent / "public_html" / "config.js").read_text()
    match = re.search(r'SUPABASE_KEY\s*:\s*["\']([^"\']+)["\']', source)
    if not match:
        raise ValueError("Missing public API key")
    key = match.group(1)
    if key.startswith("sb_publishable_"):
        return key
    # Legacy anon key, never accept service_role.
    import base64
    parts = key.split(".")
    if len(parts) != 3:
        raise ValueError("Invalid public API key")
    claims = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
    if claims.get("role") != "anon":
        raise ValueError("Only anon API key allowed")
    return key


def rpc(config, action, **kwargs):
    key = public_key()
    req = urllib.request.Request(API, data=json.dumps(
        {"token": config["token"], "action": action, **kwargs}).encode(),
        headers={"apikey": key, "Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=15, context=TLS) as res:
        return json.load(res)


def create_message(job):
    recipient = job["recipient"]
    if not re.fullmatch(r"[^\s@<>,;]+@[^\s@<>,;]+\.[^\s@<>,;]+", recipient):
        raise ValueError("Invalid recipient")
    s = job["snapshot"]
    rows = s["rows"]
    title = " ".join(s["title"].split())
    label = {"registration": "Tilmelding modtaget", "change": "Tilmelding ændret",
             "cancellation": "Tilmelding afmeldt"}[job["kind"]]
    message = EmailMessage()
    message["From"] = f"Pistolkomitéen <{SENDER}>"
    message["To"] = recipient
    message["Subject"] = f"{label} – {title}"
    message["Date"] = formatdate(localtime=False)
    message["Message-ID"] = f'<receipt-{job["id"]}@pistolkomiteen.dk>'
    lines = [label, "", title, f'Dato: {s["day"]}', f'Sted: {s["venue"]}', ""]
    if not rows:
        lines.append("Alle dine tilmeldinger til stævnet er afmeldt.")
    elif s.get("version") == 2:
        for row in rows:
            mode = "Individuel" if row["individual"] else "Hold"
            lines.append(f'{row["person"]} – {row["club"]} – {row["discipline"]} – {row["category"]} ({mode})')
            if row.get("starts_at"):
                slot = row.get("slot_label") or "Skydehold"
                lines.append(f'  {slot}: {row["starts_at"]} – {row["ends_at"]}')
        for team in s["teams"]:
            state = "komplet" if team["members"] == team["size"] else "afventer medlemmer"
            lines.append(f'Hold: {team["label"]} – {team["discipline"]} ({team["members"]}/{team["size"]}, {state})')
        lines += ["", "Gebyrer:"]
        for fee in s["fees"]["items"]:
            lines.append(f'{fee["label"]}: {fee["amount"]} kr.')
        lines.append(f'Samlet pris: {s["fees"]["total"]} kr.')
        lines.append(f'Betaling: {s["payment"]}.')
    else:
        singles = teams = 0
        external = False
        for row in rows:
            lines.append(f'{row["person"]} – {row["club"]} – {row["category"]}')
            if row["individual"]:
                singles += 1
                lines.append("  Individuel")
            if row["mixed"]:
                if row["partner"]:
                    lines.append(f'  Mixed team med {row["partner_name"]} ({row["partner_club"]})')
                    if row["external_partner"]:
                        external = True
                    elif row["id"] < row["partner"]:
                        teams += 1
                else:
                    lines.append("  Mixed team – afventer makker")
        fee = singles * s["individual_fee"] + teams * s["team_fee"]
        lines += ["", f"Individuelle starter og fælles hold på din tilmelding: {fee} kr."]
        if external:
            lines.append(f'Mixed team på tværs af tilmeldinger: {s["team_fee"]} kr. pr. hold, betales kun én gang.')
        lines.append(f'Betaling: {s["payment"]}.')
    lines += ["", f"Se din tilmelding: {PORTAL}", "Denne mail kan ikke besvares.", "", "Pistolkomitéen"]
    message.set_content("\n".join(lines))
    return message


def connect(config):
    smtp = smtplib.SMTP("websmtp.simply.com", 587, timeout=15)
    try:
        smtp.ehlo()
        smtp.starttls(context=TLS)
        smtp.ehlo()
        smtp.login(SENDER, config["smtp_password"])
        return smtp
    except Exception:
        smtp.close()
        raise


def run(config):
    for _ in range(10):
        job = rpc(config, "claim")
        if job is None:
            return
        try:
            msg = create_message(job)
        except (ValueError, KeyError, TypeError):
            outcome = "failed"
        else:
            smtp = None
            try:
                smtp = connect(config)
                smtp.send_message(msg, from_addr=SENDER, to_addrs=[job["recipient"]])
                outcome = "sent"
            except (OSError, smtplib.SMTPException):
                outcome = "retry"
            finally:
                if smtp is not None:
                    # An accepted DATA response stays successful even if QUIT fails.
                    smtp.close()
        if rpc(config, outcome, receipt_id=job["id"], lease=job["lease"]) is not True:
            raise RuntimeError("Could not acknowledge receipt")
        if outcome != "sent":
            print(f"Receipt processing: {outcome}", file=sys.stderr)
            return


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--configure", action="store_true")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.configure:
        configure()
        return
    if CONFIG.is_symlink() or CONFIG.stat().st_mode & 0o077:
        raise RuntimeError("Configuration must be a private regular file (0600)")
    config = json.loads(CONFIG.read_text())
    if args.check:
        public_key()
        smtp = connect(config)
        smtp.close()
        print("SMTP login and TLS succeeded; no email sent.")
    else:
        run(config)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        # Never log recipient, SMTP credentials or HTTP response bodies.
        print("Receipt worker stopped:", type(exc).__name__, file=sys.stderr)
        sys.exit(1)
