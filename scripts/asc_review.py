#!/usr/bin/env python3
"""App Store Connect の審査の状態を読む／ビルドを差し替えて審査に出す。

使い方（GitHub Actions の asc-review ジョブから）:
  ASC_ISSUER_ID / ASC_KEY_ID / ASC_KEY_P8 を環境変数で渡す。
  python3 scripts/asc_review.py status
  python3 scripts/asc_review.py submit <ビルド番号> <審査メモのファイル>

秘密（鍵）は表示しない。表示するのは状態と ID だけ。
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = os.environ.get("BUNDLE_ID") or "com.artshome.artsx"


def key_text() -> str:
    raw = os.environ["ASC_KEY_P8"]
    if "BEGIN PRIVATE KEY" in raw:
        return raw.replace("\\n", "\n")
    return base64.b64decode("".join(raw.split())).decode()


def token() -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        key_text(),
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method: str, path: str, body=None):
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", "Bearer " + token())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            text = r.read().decode()
            return r.status, (json.loads(text) if text else {})
    except urllib.error.HTTPError as e:
        text = e.read().decode()
        try:
            return e.code, json.loads(text)
        except ValueError:
            return e.code, {"raw": text[:500]}


def must(method, path, body=None):
    code, j = call(method, path, body)
    if code >= 300:
        print(f"!! {method} {path} -> {code}")
        print(json.dumps(j.get("errors", j), ensure_ascii=False, indent=1)[:3000])
        sys.exit(1)
    return j


def app_id() -> str:
    j = must("GET", f"/v1/apps?filter[bundleId]={BUNDLE_ID}")
    return j["data"][0]["id"]


def soft(method, path, body=None):
    code, j = call(method, path, body)
    if code >= 300:
        print(f"?? {method} {path} -> {code} {json.dumps(j.get('errors', j), ensure_ascii=False)[:600]}")
        return {"data": [], "included": []}
    return j


def status():
    aid = app_id()
    print("app", aid)
    vs = soft("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=5&include=build")
    builds = {b["id"]: b["attributes"].get("version") for b in vs.get("included", []) if b["type"] == "builds"}
    for v in vs["data"]:
        a = v["attributes"]
        rel = v["relationships"].get("build", {}).get("data")
        print("version", v["id"], a.get("versionString"), a.get("appStoreState"), a.get("appVersionState"),
              "build", builds.get(rel["id"]) if rel else None)
        print("   release", a.get("releaseType"), "earliest", a.get("earliestReleaseDate"))
    subs = soft("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
    for s in subs["data"]:
        a = s["attributes"]
        print("submission", s["id"], a.get("state"), a.get("submittedDate"))
        items = soft("GET", f"/v1/reviewSubmissions/{s['id']}/items?include=appStoreVersion")
        for it in items["data"]:
            print("   item", it["id"], json.dumps(it.get("attributes"), ensure_ascii=False))
    groups = soft("GET", f"/v1/apps/{aid}/subscriptionGroups?include=subscriptions")
    for s in groups.get("included", []):
        if s["type"] == "subscriptions":
            print("subscription", s["id"], s["attributes"].get("productId"), s["attributes"].get("state"))
    bs = soft("GET", f"/v1/builds?filter[app]={aid}&sort=-uploadedDate&limit=5")
    for b in bs["data"]:
        a = b["attributes"]
        print("build", b["id"], a.get("version"), a.get("processingState"), "encryption", a.get("usesNonExemptEncryption"))
    rd = call("GET", f"/v1/appStoreVersions/{vs['data'][0]['id']}/appStoreReviewDetail")
    if rd[0] < 300 and rd[1].get("data"):
        print("review notes:", (rd[1]["data"]["attributes"].get("notes") or "")[:400])


MARKETING_URL = "https://x.arts-db.com/"
SUPPORT_URL = "https://www.arts-db.com/blank-4"


def set_urls(vid: str):
    locs = must("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations")
    for loc in locs["data"]:
        a = loc["attributes"]
        print("localization", a.get("locale"), "marketing", a.get("marketingUrl"), "support", a.get("supportUrl"))
        code, j = call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}",
                       {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"],
                                 "attributes": {"marketingUrl": MARKETING_URL, "supportUrl": SUPPORT_URL}}})
        print("  set urls", a.get("locale"), code, json.dumps(j.get("errors", ""), ensure_ascii=False)[:600])


def submit_subscriptions(aid: str):
    groups = must("GET", f"/v1/apps/{aid}/subscriptionGroups?include=subscriptions")
    for sub in groups.get("included", []):
        if sub["type"] == "subscriptions" and sub["attributes"].get("state") in ("READY_TO_SUBMIT",):
            code, j = call("POST", "/v1/subscriptionSubmissions", {"data": {"type": "subscriptionSubmissions",
                           "relationships": {"subscription": {"data": {"type": "subscriptions", "id": sub["id"]}}}}})
            print("subscription submit", sub["attributes"].get("productId"), code,
                  json.dumps(j.get("errors", ""), ensure_ascii=False)[:800])


def subs():
    aid = app_id()
    groups = must("GET", f"/v1/apps/{aid}/subscriptionGroups?include=subscriptions")
    for g in groups["data"]:
        print("group", g["id"], json.dumps(g["attributes"], ensure_ascii=False))
        code, j = call("GET", f"/v1/subscriptionGroups/{g['id']}/subscriptionLocalizations")
        print("  group localizations", code, json.dumps([x["attributes"] for x in j.get("data", [])], ensure_ascii=False)[:500], json.dumps(j.get("errors", ""))[:300])
        code, j = call("POST", "/v1/subscriptionGroupSubmissions", {"data": {"type": "subscriptionGroupSubmissions",
                       "relationships": {"subscriptionGroup": {"data": {"type": "subscriptionGroups", "id": g["id"]}}}}})
        print("group submit", code, json.dumps(j.get("errors", j.get("data", "")), ensure_ascii=False)[:800])
    for sub in groups.get("included", []):
        if sub["type"] != "subscriptions":
            continue
        print("sub", sub["id"], json.dumps(sub["attributes"], ensure_ascii=False)[:400])
        for rel in ("subscriptionLocalizations", "prices?limit=3", "appStoreReviewScreenshot"):
            code, j = call("GET", f"/v1/subscriptions/{sub['id']}/{rel}")
            d = j.get("data")
            print("  ", rel, code, (len(d) if isinstance(d, list) else bool(d)), json.dumps(j.get("errors", ""), ensure_ascii=False)[:300])
    submit_subscriptions(aid)
    g2 = must("GET", f"/v1/apps/{aid}/subscriptionGroups?include=subscriptions")
    for sub in g2.get("included", []):
        if sub["type"] == "subscriptions":
            print("after", sub["attributes"].get("productId"), sub["attributes"].get("state"))


def manual():
    aid = app_id()
    v = must("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=1")["data"][0]
    print("before", v["attributes"].get("appStoreState"), v["attributes"].get("releaseType"))
    code, j = call("PATCH", f"/v1/appStoreVersions/{v['id']}",
                   {"data": {"type": "appStoreVersions", "id": v["id"], "attributes": {"releaseType": "MANUAL"}}})
    print("set MANUAL", code, json.dumps(j.get("errors", ""), ensure_ascii=False)[:800])
    status()


def urls():
    aid = app_id()
    vs = must("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=1")
    set_urls(vs["data"][0]["id"])


def submit(build_number: str, notes_file: str):
    aid = app_id()
    notes = open(notes_file, encoding="utf-8").read().strip()
    vs = must("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=5")
    version = vs["data"][0]
    vid = version["id"]
    print("version", vid, version["attributes"].get("versionString"), version["attributes"].get("appStoreState"))

    # 0) 審査待ちの提出があれば一度取り下げる（URL などを直すため）。
    subs = must("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
    for x in subs["data"]:
        if x["attributes"].get("state") in ("WAITING_FOR_REVIEW", "READY_FOR_REVIEW"):
            code, j = call("PATCH", f"/v1/reviewSubmissions/{x['id']}",
                           {"data": {"type": "reviewSubmissions", "id": x["id"], "attributes": {"canceled": True}}})
            print("withdraw", x["id"], x["attributes"].get("state"), code, json.dumps(j.get("errors", ""), ensure_ascii=False)[:600])
    for _ in range(40):
        cur = must("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
        if not [x for x in cur["data"] if x["attributes"].get("state") == "CANCELING"]:
            break
        time.sleep(10)

    # 0.5) 版が編集できる状態で、初めての定期購入を先に提出へ入れる。
    submit_subscriptions(aid)

    # 1) 止まっている審査（UNRESOLVED_ISSUES）は、あとでそのまま出し直す。
    subs = must("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
    stuck = [x for x in subs["data"] if x["attributes"].get("state") == "UNRESOLVED_ISSUES"]

    # 2) ビルドを差し替える（処理済みのものだけ）。
    bs = must("GET", f"/v1/builds?filter[app]={aid}&filter[version]={build_number}&limit=1")
    if not bs["data"]:
        print("build not found", build_number)
        sys.exit(1)
    build = bs["data"][0]
    if build["attributes"].get("processingState") != "VALID":
        print("build not processed yet", build["attributes"].get("processingState"))
        sys.exit(1)
    if build["attributes"].get("usesNonExemptEncryption") is None:
        must("PATCH", f"/v1/builds/{build['id']}",
             {"data": {"type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})
    must("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": build["id"]}})
    print("build attached", build_number)

    set_urls(vid)

    # 3) 審査メモ（価格の確認）を入れる。
    code, rd = call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail")
    if code < 300 and rd.get("data"):
        must("PATCH", f"/v1/appStoreReviewDetails/{rd['data']['id']}",
             {"data": {"type": "appStoreReviewDetails", "id": rd["data"]["id"], "attributes": {"notes": notes}}})
        print("review notes updated")
    else:
        print("!! review detail not found; notes not set")
        sys.exit(1)

    # 4) 止まっていた審査をそのまま出し直す。だめなら取り下げて新しく作る。
    sid = None
    for x in stuck:
        code, j = call("PATCH", f"/v1/reviewSubmissions/{x['id']}",
                       {"data": {"type": "reviewSubmissions", "id": x["id"], "attributes": {"submitted": True}}})
        print("resubmit existing", x["id"], code, json.dumps(j.get("errors", ""), ensure_ascii=False)[:1500])
        if code < 300:
            sid = x["id"]
            break
    if sid is None:
        for x in stuck:
            code, j = call("PATCH", f"/v1/reviewSubmissions/{x['id']}",
                           {"data": {"type": "reviewSubmissions", "id": x["id"], "attributes": {"canceled": True}}})
            print("cancel", x["id"], code, json.dumps(j.get("errors", ""), ensure_ascii=False)[:800])
        for _ in range(30):
            cur = must("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
            if not [x for x in cur["data"] if x["attributes"].get("state") == "CANCELING"]:
                break
            time.sleep(10)
        sub = must("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                                                             "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})
        sid = sub["data"]["id"]
        submit_subscriptions(aid)
        must("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        must("PATCH", f"/v1/reviewSubmissions/{sid}",
             {"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
    print("submitted", sid)
    status()


if __name__ == "__main__":
    if sys.argv[1] == "status":
        status()
    elif sys.argv[1] == "manual":
        manual()
    elif sys.argv[1] == "subs":
        subs()
    elif sys.argv[1] == "urls":
        urls()
    elif sys.argv[1] == "submit":
        submit(sys.argv[2], sys.argv[3])
