#!/usr/bin/env python3
"""Health check for the unofficial supermarket price endpoints the app reads.

Run by .github/workflows/price-watchdog.yml every six hours. Standard library
only, so the workflow needs no setup step and the script runs anywhere a
python3 exists:

    python3 tools/price_watchdog/check_price_sources.py

For each test query it checks, per source:
  1. reachability  - a response within the timeout, HTTP 200, valid JSON
  2. schema        - `data` is a list; each item has `sku`, `name` and an
                     integer `price.amount` (cents) - the fields the app parses
  3. plausibility  - at least one result per query, and prices between
                     MIN_CENTS and MAX_CENTS for the majority of items

Exit code 0 when every check passes, 1 otherwise. A Markdown report goes to
stdout, to $GITHUB_STEP_SUMMARY when set, and to $PRICE_WATCHDOG_REPORT when
set (the workflow posts that file as the issue body).

Environment overrides (used to exercise the failure path locally):
  PRICE_WATCHDOG_ALDI_URL   base URL of the Aldi Sued product search
  PRICE_WATCHDOG_QUERIES    comma-separated test queries
  PRICE_WATCHDOG_TIMEOUT    seconds per request (default 20)
"""

from __future__ import annotations

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

MIN_CENTS = 5
MAX_CENTS = 5000
# The API only accepts these page sizes; anything else is a 400.
ALDI_LIMIT = 12

DEFAULT_QUERIES = ["haferflocken", "milch", "bananen"]
USER_AGENT = "OpenNutriTracker-price-watchdog/1.0 (+health check)"


@dataclass
class QueryResult:
    source: str
    query: str
    ok: bool = True
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    count: int = 0
    sample: str = ""

    def fail(self, message: str) -> None:
        self.ok = False
        if message not in self.errors:  # one line per kind, not per item
            self.errors.append(message)


def fetch_json(url: str, timeout: float, attempts: int = 2) -> tuple[int, object]:
    """GET url and parse JSON. Retries once on network errors and 5xx, so a
    single blip does not send an alarm e-mail. Raises RuntimeError with a
    readable reason on failure."""
    last_error = "unknown error"
    for attempt in range(1, attempts + 1):
        request = urllib.request.Request(
            url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"}
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                status = response.status
                body = response.read()
        except urllib.error.HTTPError as error:
            status = error.code
            last_error = f"HTTP {status}"
            if status == 403:
                last_error += " (blocked - possibly bot protection against this IP)"
            if status < 500:
                raise RuntimeError(last_error) from None
        except (urllib.error.URLError, TimeoutError, OSError) as error:
            reason = getattr(error, "reason", error)
            last_error = f"no response ({reason})"
        else:
            if status != 200:
                raise RuntimeError(f"HTTP {status}")
            try:
                return status, json.loads(body)
            except ValueError:
                snippet = body[:120].decode("utf-8", "replace")
                raise RuntimeError(f"response is not JSON: {snippet!r}") from None
        if attempt < attempts:
            time.sleep(5)
    raise RuntimeError(last_error)


def check_aldi_sued(base_url: str, query: str, timeout: float) -> QueryResult:
    result = QueryResult(source="Aldi Süd", query=query)
    url = base_url + "?" + urllib.parse.urlencode(
        {"q": query, "limit": ALDI_LIMIT, "offset": 0}
    )
    try:
        _, payload = fetch_json(url, timeout)
    except RuntimeError as error:
        result.fail(f"request failed: {error}")
        return result

    if not isinstance(payload, dict) or not isinstance(payload.get("data"), list):
        result.fail("schema changed: top-level `data` array missing")
        return result

    items = payload["data"]
    result.count = len(items)
    if not items:
        result.fail("no results")
        return result

    plausible = 0
    for item in items:
        where = "an item"
        if not isinstance(item, dict):
            result.fail(f"schema changed: {where} is not an object")
            continue
        sku = item.get("sku")
        name = item.get("name")
        price = item.get("price")
        if not isinstance(sku, (str, int)) or isinstance(sku, bool) or sku == "":
            result.fail(f"schema changed: {where} has no `sku`")
        if not isinstance(name, str) or not name.strip():
            result.fail(f"schema changed: {where} has no `name`")
        amount = price.get("amount") if isinstance(price, dict) else None
        if not isinstance(amount, int) or isinstance(amount, bool):
            result.fail(
                f"schema changed: {where} `price.amount` is "
                f"{type(amount).__name__}, expected int (cents)"
            )
            continue
        if MIN_CENTS <= amount <= MAX_CENTS:
            plausible += 1
        else:
            result.warnings.append(f"{name!r}: {amount} cents outside {MIN_CENTS}-{MAX_CENTS}")
        if not result.sample:
            result.sample = f"{name} - {amount / 100:.2f} €".replace(".", ",")

    if result.ok and plausible * 2 < len(items):
        result.fail(
            f"implausible prices: only {plausible} of {len(items)} items between "
            f"{MIN_CENTS} and {MAX_CENTS} cents"
        )
    return result


def render(results: list[QueryResult]) -> str:
    failed = [r for r in results if not r.ok]
    lines = []
    if failed:
        lines += [
            "## ❌ Preisquelle ausgefallen / Price source down",
            "",
            "**DE:** Die App kann gerade keine (verlässlichen) Preise laden. "
            "Der Rest der App funktioniert weiter; nur die Preisanzeige fehlt "
            "oder ist veraltet. Wahrscheinlich hat der Händler seine "
            "inoffizielle Schnittstelle geändert oder blockiert sie.",
            "",
            "**EN:** The app currently cannot load (reliable) prices. "
            "Everything else keeps working; only prices are missing or stale. "
            "Most likely the retailer changed or blocked its unofficial API.",
        ]
    else:
        lines += [
            "## ✅ Preisquellen OK / Price sources OK",
        ]
    lines += ["", "| Quelle / Source | Suche / Query | Ergebnis / Result | Details |", "| --- | --- | --- | --- |"]
    for r in results:
        status = "✅ OK" if r.ok else "❌ FEHLER / FAIL"
        details = "; ".join(r.errors) if r.errors else f"{r.count} Treffer / hits, z. B. {r.sample}"
        lines.append(f"| {r.source} | `{r.query}` | {status} | {details.replace('|', '/')} |")
    warnings = [f"- {r.source} `{r.query}`: {w}" for r in results for w in r.warnings]
    if warnings:
        lines += ["", "<details><summary>Warnungen / warnings</summary>", ""] + warnings + ["", "</details>"]
    lines += ["", "_Edeka: noch nicht angebunden / not wired up yet._", ""]
    return "\n".join(lines)


def main() -> int:
    aldi_url = os.environ.get(
        "PRICE_WATCHDOG_ALDI_URL", "https://api.aldi-sued.de/v3/product-search"
    )
    queries = [
        q.strip()
        for q in os.environ.get("PRICE_WATCHDOG_QUERIES", ",".join(DEFAULT_QUERIES)).split(",")
        if q.strip()
    ]
    timeout = float(os.environ.get("PRICE_WATCHDOG_TIMEOUT", "20"))

    results = [check_aldi_sued(aldi_url, q, timeout) for q in queries]
    # Edeka: placeholder until the app reads an Edeka source.
    # results += [check_edeka(EDEKA_URL, q, timeout) for q in queries]

    report = render(results)
    print(report)
    for env_name in ("GITHUB_STEP_SUMMARY", "PRICE_WATCHDOG_REPORT"):
        path = os.environ.get(env_name)
        if path:
            with open(path, "a", encoding="utf-8") as handle:
                handle.write(report + "\n")

    failed = [r for r in results if not r.ok]
    if failed:
        for r in failed:
            print(f"::error::{r.source} '{r.query}': {'; '.join(r.errors)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
