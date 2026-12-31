#!/usr/bin/env python3
"""installs.py — how many times the app was downloaded from the site, per day and country.

Reads Cloudflare edge analytics (GraphQL httpRequestsAdaptiveGroups) for markdown.chri5tian.com:
successful GETs of the release zip (the real download; install.sh fetches it too) and of
/install.sh. Read-only. No tracking script, no personal data: path, day, country, status.

  python3 ops/metrics/installs.py [--days 7] [--append marketing/metrics/installs.jsonl]

Token: CLOUDFLARE_PERSONAL_ANALYTICS_TOKEN, from the environment or grep-parsed out of
~/.ai-toolkit/.env. Never printed. Counts are Cloudflare's adaptive samples, so small numbers are
estimates. Exit 0 ok · 1 API error · 2 token missing.
"""
import argparse, datetime, json, os, re, sys, urllib.request

HOST = "markdown.chri5tian.com"
ZONE_NAME = "chri5tian.com"
API = os.environ.get("CF_API_BASE", "https://api.cloudflare.com/client/v4")
KEY = "CLOUDFLARE_PERSONAL_ANALYTICS_TOKEN"


def token():
    v = os.environ.get(KEY)
    if v:
        return v
    try:
        for line in open(os.path.expanduser("~/.ai-toolkit/.env")):
            m = re.match(r"^\s*(?:export\s+)?" + KEY + r"\s*=\s*(.*)$", line)
            if m:
                v = m.group(1).strip().strip("'\"")
    except OSError:
        pass
    return v


def call(url, tok, body=None):
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


def summarize(rows):
    """rows: [{count, dimensions:{date, clientRequestPath, clientCountryName}}] -> summary dict."""
    out = {"zip": 0, "install_sh": 0, "zip_by_country": {}, "zip_by_day": {}}
    for r in rows:
        d, n = r["dimensions"], r["count"]
        path = d["clientRequestPath"]
        if path.endswith(".zip"):
            out["zip"] += n
            c = d.get("clientCountryName") or "?"
            out["zip_by_country"][c] = out["zip_by_country"].get(c, 0) + n
            out["zip_by_day"][d["date"]] = out["zip_by_day"].get(d["date"], 0) + n
        elif path == "/install.sh":
            out["install_sh"] += n
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--append", help="append one JSON line to this file")
    a = ap.parse_args()
    days = max(1, min(a.days, 29))
    tok = token()
    if not tok:
        print("FAIL: %s not set" % KEY); return 2
    since = (datetime.datetime.utcnow().date() - datetime.timedelta(days=days)).isoformat()
    try:
        z = call("%s/zones?name=%s" % (API, ZONE_NAME), tok)
        zone = z["result"][0]["id"]
        q = ("query($z: string!, $h: string!, $d: Date!) { viewer { zones(filter: {zoneTag: $z}) { "
             "httpRequestsAdaptiveGroups(limit: 2000, orderBy: [count_DESC], filter: {date_geq: $d, "
             "clientRequestHTTPHost: $h, clientRequestHTTPMethodName: \"GET\", edgeResponseStatus_in: [200, 206], "
             "OR: [{clientRequestPath_like: \"%.zip\"}, {clientRequestPath: \"/install.sh\"}]}) "
             "{ count dimensions { date clientRequestPath clientCountryName } } } } }")
        d = call(API + "/graphql", tok, {"query": q, "variables": {"z": zone, "h": HOST, "d": since}})
        if d.get("errors"):
            print("FAIL: GraphQL: %s" % str(d["errors"][0].get("message"))[:200]); return 1
        rows = d["data"]["viewer"]["zones"][0]["httpRequestsAdaptiveGroups"]
    except Exception as e:  # network, auth, shape
        print("FAIL: %s" % str(e)[:200]); return 1
    s = summarize(rows)
    rec = {"read_at": datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%MZ"), "days": days, "since": since,
           "zip_downloads": s["zip"], "install_sh_fetches": s["install_sh"],
           "zip_by_country": s["zip_by_country"], "zip_by_day": dict(sorted(s["zip_by_day"].items()))}
    print(json.dumps(rec, indent=1))
    if a.append:
        os.makedirs(os.path.dirname(a.append) or ".", exist_ok=True)
        with open(a.append, "a") as f:
            f.write(json.dumps(rec) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
