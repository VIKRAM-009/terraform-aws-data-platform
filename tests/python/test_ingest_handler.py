"""Unit tests for the ingestion Lambda. No network and no AWS SDK needed."""

import io
import json
import urllib.error
from datetime import date, datetime, timezone

import pytest

import handler

DAY = date(2026, 12, 20)
NOW = datetime(2026, 12, 21, 1, 15, tzinfo=timezone.utc)
CITIES = {"mumbai": {"latitude": 19.076, "longitude": 72.8777}, "london": {"latitude": 51.5072, "longitude": -0.1276}}


def day_payload(day=DAY, hours=24):
    times = [f"{day.isoformat()}T{h:02d}:00" for h in range(hours)]
    return {
        "latitude": 19.07,
        "longitude": 72.88,
        "hourly": {
            "time": times,
            "temperature_2m": [25.0 + h / 10 for h in range(hours)],
            "relative_humidity_2m": [70] * hours,
            "precipitation": [0.0] * hours,
            "wind_speed_10m": [12.5] * hours,
        },
    }


class FakeS3:
    def __init__(self):
        self.objects = {}

    def put_object(self, Bucket, Key, Body, ContentType):
        self.objects[(Bucket, Key)] = json.loads(Body)


@pytest.fixture
def env(monkeypatch):
    monkeypatch.setenv("BUCKET_NAME", "weather-dev-bronze-123456789012")
    monkeypatch.setenv("S3_PREFIX", "raw/weather/")
    monkeypatch.setenv("CITIES", json.dumps(CITIES))


# --- target_date ------------------------------------------------------------------

def test_defaults_to_yesterday_utc():
    assert handler.target_date({}, today=date(2026, 1, 1)) == date(2025, 12, 31)
    assert handler.target_date(None, today=date(2026, 1, 1)) == date(2025, 12, 31)


def test_backfill_date_from_event():
    assert handler.target_date({"date": "2026-11-05"}, today=date(2026, 12, 21)) == date(2026, 11, 5)


@pytest.mark.parametrize("requested", ["2026-12-21", "2026-12-25"])
def test_today_and_future_are_rejected(requested):
    with pytest.raises(ValueError, match="not a complete day"):
        handler.target_date({"date": requested}, today=date(2026, 12, 21))


def test_malformed_date_is_rejected():
    with pytest.raises(ValueError):
        handler.target_date({"date": "21/12/2026"}, today=date(2026, 12, 21))


# --- request / validation --------------------------------------------------------

def test_url_asks_for_one_utc_day_of_hourly_values():
    url = handler.build_url(19.076, 72.8777, DAY)
    assert "start_date=2026-12-20" in url and "end_date=2026-12-20" in url
    assert "timezone=UTC" in url
    assert "hourly=temperature_2m%2Crelative_humidity_2m%2Cprecipitation%2Cwind_speed_10m" in url


def test_full_day_passes_validation():
    handler.validate(day_payload(), DAY)


@pytest.mark.parametrize(
    "mutate, message",
    [
        (lambda p: p.pop("hourly"), "no 'hourly'"),
        (lambda p: p["hourly"].update(time=p["hourly"]["time"][:23]), "expected 24"),
        (lambda p: p["hourly"].pop("precipitation"), "'precipitation'"),
        (lambda p: p["hourly"].update(wind_speed_10m=[1.0] * 20), "'wind_speed_10m'"),
        (lambda p: p["hourly"]["time"].__setitem__(5, "2026-12-19T05:00"), "outside"),
    ],
)
def test_incomplete_or_wrong_day_is_rejected(mutate, message):
    payload = day_payload()
    mutate(payload)
    with pytest.raises(ValueError, match=message):
        handler.validate(payload, DAY)


def test_object_key_uses_hive_partitions():
    assert handler.object_key("raw/weather", DAY, "mumbai") == "raw/weather/dt=2026-12-20/city=mumbai/weather.json"


# --- fetch_json retries -------------------------------------------------------------

class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def http_error(code):
    return urllib.error.HTTPError("https://api", code, "error", {}, None)


def scripted_opener(outcomes):
    calls = []

    def opener(url, timeout):
        calls.append(url)
        outcome = outcomes[len(calls) - 1]
        if isinstance(outcome, Exception):
            raise outcome
        return FakeResponse(json.dumps(outcome).encode())

    return opener, calls


def test_retries_server_errors_then_succeeds():
    opener, calls = scripted_opener([http_error(503), urllib.error.URLError("reset"), {"ok": True}])
    sleeps = []
    assert handler.fetch_json("https://api", opener=opener, sleep=sleeps.append) == {"ok": True}
    assert len(calls) == 3
    assert sleeps == [2.0, 4.0]  # exponential backoff


def test_rate_limit_is_retried():
    opener, calls = scripted_opener([http_error(429), {"ok": True}])
    assert handler.fetch_json("https://api", opener=opener, sleep=lambda s: None) == {"ok": True}


def test_client_errors_are_not_retried():
    opener, calls = scripted_opener([http_error(400), {"ok": True}])
    with pytest.raises(urllib.error.HTTPError):
        handler.fetch_json("https://api", opener=opener, sleep=lambda s: None)
    assert len(calls) == 1


def test_gives_up_after_last_attempt():
    opener, calls = scripted_opener([http_error(500)] * 3)
    with pytest.raises(urllib.error.HTTPError):
        handler.fetch_json("https://api", opener=opener, sleep=lambda s: None)
    assert len(calls) == 3


# --- lambda_handler -----------------------------------------------------------------

def test_writes_one_object_per_city(env):
    s3 = FakeS3()
    summary = handler.lambda_handler({}, None, s3=s3, fetch=lambda url: day_payload(), now=NOW)

    assert summary["date"] == "2026-12-20"
    assert summary["written"] == 2 and summary["failed"] == {}
    bucket = "weather-dev-bronze-123456789012"
    record = s3.objects[(bucket, "raw/weather/dt=2026-12-20/city=london/weather.json")]
    assert record["city"] == "london"
    assert record["latitude"] == 51.5072
    assert record["ingested_at"] == "2026-12-21T01:15:00+00:00"
    assert len(record["response"]["hourly"]["time"]) == 24


def test_rerun_overwrites_the_same_keys(env):
    s3 = FakeS3()
    for _ in range(2):
        handler.lambda_handler({}, None, s3=s3, fetch=lambda url: day_payload(), now=NOW)
    assert len(s3.objects) == 2


def test_one_failing_city_does_not_block_the_others(env):
    s3 = FakeS3()

    def fetch(url):
        if "latitude=51.5072" in url:
            raise urllib.error.URLError("timed out")
        return day_payload()

    with pytest.raises(RuntimeError, match=r"1 of 2 cities failed .*\['london'\]"):
        handler.lambda_handler({}, None, s3=s3, fetch=fetch, now=NOW)

    assert [key for _, key in s3.objects] == ["raw/weather/dt=2026-12-20/city=mumbai/weather.json"]


def test_invalid_response_counts_as_failure(env):
    s3 = FakeS3()
    with pytest.raises(RuntimeError, match="2 of 2"):
        handler.lambda_handler({}, None, s3=s3, fetch=lambda url: day_payload(hours=12), now=NOW)
    assert s3.objects == {}


def test_backfill_event_is_respected(env):
    s3 = FakeS3()
    requested = date(2026, 12, 1)
    summary = handler.lambda_handler(
        {"date": "2026-12-01"}, None, s3=s3, fetch=lambda url: day_payload(day=requested), now=NOW
    )
    assert summary["keys"][0].startswith("raw/weather/dt=2026-12-01/")
