"""Minimal read-only S3 client (ListObjectsV2, GetObject) with AWS SigV4.

The prober only needs two GET calls. A ~60-line signer keeps boto3 (and its
~15 MB of dependencies) out of the image; tests check it against botocore.
"""

import datetime as dt
import hashlib
import hmac
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

_EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()
_NS = "{http://s3.amazonaws.com/doc/2006-03-01/}"


def _quote(value: str, safe: str = "~") -> str:
    return urllib.parse.quote(value, safe=safe)


def sign_get(url: str, access_key: str, secret_key: str, region: str,
             now: dt.datetime) -> dict[str, str]:
    """Headers (incl. Authorization) for a SigV4-signed S3 GET of `url`."""
    parts = urllib.parse.urlsplit(url)
    amz_date = now.strftime("%Y%m%dT%H%M%SZ")
    date = now.strftime("%Y%m%d")
    canonical_uri = _quote(urllib.parse.unquote(parts.path) or "/", safe="/~")
    query = urllib.parse.parse_qsl(parts.query, keep_blank_values=True)
    canonical_query = "&".join(f"{_quote(k)}={_quote(v)}" for k, v in sorted(query))
    headers = {"host": parts.netloc, "x-amz-content-sha256": _EMPTY_SHA256,
               "x-amz-date": amz_date}
    signed = ";".join(sorted(headers))
    canonical_headers = "".join(f"{k}:{headers[k]}\n" for k in sorted(headers))
    canonical_request = "\n".join(
        ["GET", canonical_uri, canonical_query, canonical_headers, signed, _EMPTY_SHA256])
    scope = f"{date}/{region}/s3/aws4_request"
    to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope,
                         hashlib.sha256(canonical_request.encode()).hexdigest()])
    key = f"AWS4{secret_key}".encode()
    for part in (date, region, "s3", "aws4_request"):
        key = hmac.new(key, part.encode(), hashlib.sha256).digest()
    signature = hmac.new(key, to_sign.encode(), hashlib.sha256).hexdigest()
    headers["authorization"] = (f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, "
                                f"SignedHeaders={signed}, Signature={signature}")
    return headers


class S3Client:
    def __init__(self, endpoint: str, access_key: str, secret_key: str,
                 region: str = "us-east-1", timeout: float = 10.0) -> None:
        self.endpoint = endpoint.rstrip("/")
        self.access_key, self.secret_key, self.region = access_key, secret_key, region
        self.timeout = timeout

    def _get(self, path: str, params: dict[str, str] | None = None) -> bytes:
        url = f"{self.endpoint}/{_quote(path, safe='/~')}"
        if params:
            url += "?" + urllib.parse.urlencode(sorted(params.items()), quote_via=urllib.parse.quote)
        headers = sign_get(url, self.access_key, self.secret_key, self.region,
                           dt.datetime.now(dt.timezone.utc))
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            return resp.read()

    def list_keys(self, bucket: str, prefix: str) -> list[str]:
        """All keys under `prefix`, following ListObjectsV2 pagination."""
        keys: list[str] = []
        token = None
        while True:
            params = {"list-type": "2", "prefix": prefix}
            if token:
                params["continuation-token"] = token
            root = ET.fromstring(self._get(bucket, params))
            keys += [e.text or "" for e in root.iter(f"{_NS}Key")]
            if (root.findtext(f"{_NS}IsTruncated") or "false") != "true":
                return keys
            token = root.findtext(f"{_NS}NextContinuationToken")

    def get_object(self, bucket: str, key: str) -> bytes:
        return self._get(f"{bucket}/{key}")
