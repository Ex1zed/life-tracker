"""Authenticated relay for the four Life Tracker mail templates."""
import hashlib
import hmac
import json
import re
import secrets
import time
from urllib.parse import urlsplit

import httpx

from app.config import Settings

DEPLOYMENT = re.compile(r"https://script\.google\.com/macros/s/[A-Za-z0-9_-]+/exec")
KEY = re.compile(r"[0-9a-f]{64}")
SUBJECTS = {
    "Life Tracker: код входа",
    "Life Tracker: подтверждение почты",
    "Life Tracker: восстановление пароля",
    "Life Tracker — Итоги недели",
}


def _request(client, method: str, url: str, body: bytes | None):
    headers = {"Content-Type": "application/json"} if body else {}
    with client.stream(method, url, content=body, headers=headers) as response:
        if response.status_code in (302, 303):
            return response.status_code, response.headers.get("location"), b""
        data = bytearray()
        for block in response.iter_bytes(chunk_size=1024):
            data.extend(block)
            if len(data) > 1024:
                return response.status_code, None, b""
        return response.status_code, None, bytes(data)


def ready(settings: Settings) -> bool:
    return _deliver(settings, "", "health", "", "ready")


def deliver(settings: Settings, address: str, subject: str, text: str) -> bool:
    if subject not in SUBJECTS or not text or len(text) > 2200:
        return False
    return _deliver(settings, address, subject, text, "sent")


def _deliver(settings: Settings, address: str, subject: str, text: str, reply: str) -> bool:
    url = settings.apps_script_url.get_secret_value() if settings.apps_script_url else ""
    key = settings.apps_script_key.get_secret_value() if settings.apps_script_key else ""
    if not DEPLOYMENT.fullmatch(url) or not KEY.fullmatch(key):
        return False
    nonce = secrets.token_hex(16)
    payload = json.dumps([int(time.time()), nonce, address, subject, text], ensure_ascii=False, separators=(",", ":"))
    signature = hmac.new(key.encode(), payload.encode(), hashlib.sha256).hexdigest()
    body = json.dumps({"payload": payload, "signature": signature}, ensure_ascii=False).encode()
    try:
        # Never forward the signed request body to a redirect or automatically retry.
        with httpx.Client(timeout=httpx.Timeout(8.0, connect=4.0), follow_redirects=False, trust_env=False) as client:
            code, location, data = _request(client, "POST", url, body)
            if code in (302, 303) and location:
                target = urlsplit(location)
                if (target.scheme, target.netloc, target.path) != (
                    "https", "script.googleusercontent.com", "/macros/echo",
                ) or not target.query or target.fragment:
                    return False
                code, _, data = _request(client, "GET", location, None)
        return code == 200 and json.loads(data) == {reply: nonce}
    except (ValueError, httpx.HTTPError):
        return False
