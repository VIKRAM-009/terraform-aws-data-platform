"""Land one day of hourly weather per city in the bronze layer.

Invoked daily by EventBridge Scheduler. By default it collects *yesterday*
(UTC), the most recent complete day. Pass {"date": "YYYY-MM-DD"} to backfill
a specific day; Open-Meteo's forecast API serves roughly the last three months.

Each city becomes one object:

    s3://<bronze>/<prefix>/dt=<date>/city=<city>/weather.json

Writing the same day again overwrites the same keys, so retries and backfills
are idempotent. Cities are fetched independently; if any fail, the others are
still written and the function raises at the end so Lambda retries the run.
"""

from __future__ import annotations

import json
import logging
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta, timezone

API_URL = os.environ.get("API_URL", "https://api.open-meteo.com/v1/forecast")
HOURLY_VARIABLES = ("temperature_2m", "relative_humidity_2m", "precipitation", "wind_speed_10m")
HOURS_PER_DAY = 24

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def target_date(event: dict | None, today: date | None = None) -> date:
    """The day to collect: event["date"] if given, otherwise yesterday (UTC)."""
    today = today or datetime.now(timezone.utc).date()
    requested = (event or {}).get("date")
    if requested:
        day = date.fromisoformat(requested)
        if day >= today:
            raise ValueError(f"{day} is not a complete day yet; only dates before {today} can be collected")
        return day
    return today - timedelta(days=1)


def build_url(latitude: float, longitude: float, day: date) -> str:
    params = {
        "latitude": latitude,
        "longitude": longitude,
        "hourly": ",".join(HOURLY_VARIABLES),
        "start_date": day.isoformat(),
        "end_date": day.isoformat(),
        "timezone": "UTC",
        "wind_speed_unit": "kmh",
    }
    return f"{API_URL}?{urllib.parse.urlencode(params)}"


def fetch_json(url: str, attempts: int = 3, backoff_seconds: float = 2.0,
               opener=urllib.request.urlopen, sleep=time.sleep) -> dict:
    """GET a JSON document, retrying timeouts, 429s and 5xx with exponential backoff."""
    for attempt in range(1, attempts + 1):
        try:
            with opener(url, timeout=15) as response:
                return json.loads(response.read())
        except urllib.error.HTTPError as exc:
            retryable = exc.code == 429 or exc.code >= 500
            if not retryable or attempt == attempts:
                raise
            logger.warning("HTTP %s from Open-Meteo, attempt %s of %s", exc.code, attempt, attempts)
        except (urllib.error.URLError, TimeoutError) as exc:
            if attempt == attempts:
                raise
            logger.warning("Request failed (%s), attempt %s of %s", exc, attempt, attempts)
        sleep(backoff_seconds * 2 ** (attempt - 1))
    raise AssertionError("unreachable")


def validate(payload: dict, day: date) -> None:
    """Reject responses that are not one full day of hourly values."""
    hourly = payload.get("hourly")
    if not isinstance(hourly, dict):
        raise ValueError("response has no 'hourly' section")

    times = hourly.get("time") or []
    if len(times) != HOURS_PER_DAY:
        raise ValueError(f"expected {HOURS_PER_DAY} hourly values, got {len(times)}")
    if not all(str(t).startswith(day.isoformat()) for t in times):
        raise ValueError(f"response contains hours outside {day}")

    for variable in HOURLY_VARIABLES:
        values = hourly.get(variable)
        if not isinstance(values, list) or len(values) != HOURS_PER_DAY:
            raise ValueError(f"'{variable}' is missing or incomplete")


def object_key(prefix: str, day: date, city: str) -> str:
    return f"{prefix}/dt={day.isoformat()}/city={city}/weather.json"


def build_record(city: str, coords: dict, day: date, payload: dict, ingested_at: datetime) -> dict:
    return {
        "city": city,
        "latitude": coords["latitude"],
        "longitude": coords["longitude"],
        "requested_date": day.isoformat(),
        "ingested_at": ingested_at.isoformat(timespec="seconds"),
        "source": "open-meteo",
        "response": payload,
    }


def _s3_client():
    import boto3  # provided by the Lambda runtime; imported lazily so tests need no AWS SDK

    return boto3.client("s3")


def lambda_handler(event, context, s3=None, fetch=fetch_json, now=None):
    bucket = os.environ["BUCKET_NAME"]
    prefix = os.environ.get("S3_PREFIX", "raw/weather").strip("/")
    cities = json.loads(os.environ["CITIES"])

    now = now or datetime.now(timezone.utc)
    day = target_date(event, today=now.date())
    s3 = s3 or _s3_client()

    written, failed = [], {}
    for city, coords in sorted(cities.items()):
        try:
            payload = fetch(build_url(coords["latitude"], coords["longitude"], day))
            validate(payload, day)
            record = build_record(city, coords, day, payload, now)
            key = object_key(prefix, day, city)
            s3.put_object(
                Bucket=bucket,
                Key=key,
                Body=json.dumps(record, separators=(",", ":")).encode("utf-8"),
                ContentType="application/json",
            )
            written.append(key)
        except Exception as exc:  # one bad city must not stop the others
            logger.exception("Failed to ingest %s for %s", city, day)
            failed[city] = f"{type(exc).__name__}: {exc}"

    summary = {"date": day.isoformat(), "written": len(written), "failed": failed, "keys": written}
    logger.info("Ingestion finished: %s", json.dumps(summary))

    if failed:
        raise RuntimeError(f"{len(failed)} of {len(cities)} cities failed for {day}: {sorted(failed)}")
    return summary
