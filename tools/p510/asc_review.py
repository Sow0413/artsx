#!/usr/bin/env python3
"""App Store の審査（captain 2026-12-21「なんとかしろよ、これ」「お前がやれ」）。
1. 版・審査の状態を読む。
2. 審査メモ（App Review Information の Notes）に、Apple の値段の確認（ガイドライン 3.0）への答えを入れる。
3. 「問題がある項目」で止まった審査（UNRESOLVED_ISSUES）を、同じビルドのまま出し直す。
結果は GitHub の注記（::notice::）に出す。鍵の中身は出さない。"""
import base64, json, os, sys, time, urllib.error, urllib.request

import jwt  # PyJWT

APP = "6825094424"
API = "https://api.appstoreconnect.apple.com"
SUPPORT = "https://www.arts-db.com/blank-4"
MARKETING = "https://x.arts-db.com/"
ANSWER = ("Price confirmation (Guideline 3.0): Yes, the prices are correct and intended. "
          "ARTSX スタンダード is ¥2,980 per month in Japan (US$19.99) and ARTSX アドバンス is ¥7,980 per month "
          "in Japan (US$49.99). Both are auto-renewable subscriptions in the same group with a 14-day free trial.")


def token():
    key = os.environ["ASC_KEY_P8"]
    key = key.replace("\\n", "\n") if "BEGIN PRIVATE KEY" in key else base64.b64decode("".join(key.split())).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


TOK = token()


def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + TOK, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b"{}")
        except ValueError:
            return e.code, {}


import atexit
LOG = []


def note(msg):
    LOG.append(str(msg).replace("\n", " ")[:700])
    print(LOG[-1])
    sys.stdout.flush()


@atexit.register
def _flush():
    print("::notice::" + " || ".join(LOG))
    sys.stdout.flush()


def errors(r):
    return json.dumps([{k: x.get(k) for k in ("code", "title", "detail")} for x in r.get("errors", [])], ensure_ascii=False)[:500]


# 1. 状態
st, v = call("GET", f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=5")
versions = v.get("data", []) if st == 200 else []
if st != 200:
    note(f"versions http {st} {errors(v)}")
for d in versions:
    a = d["attributes"]
    _, b = call("GET", f"/v1/appStoreVersions/{d['id']}/build")
    bv = ((b.get("data") or {}).get("attributes") or {}).get("version")
    note(f"version {a.get('versionString')} state={a.get('appStoreState')} build={bv} id={d['id']}")

st, s = call("GET", f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS&limit=10")
subs = s.get("data", []) if st == 200 else []
if st != 200:
    note(f"submissions http {st} {errors(s)}")
for d in subs:
    a = d["attributes"]
    note(f"submission {d['id']} state={a.get('state')} submitted={a.get('submittedDate')}")

if os.environ.get("MODE") == "probe2":
    st, app = call("GET", f"/v1/apps/{APP}?fields[apps]=bundleId,subscriptionStatusUrl,subscriptionStatusUrlForSandbox,subscriptionStatusUrlVersion")
    note(f"app http {st} {json.dumps((app.get('data') or {}).get('attributes'), ensure_ascii=False)} {errors(app)}")
    st, groups = call("GET", f"/v1/apps/{APP}/subscriptionGroups?include=subscriptions&limit=10")
    if st != 200:
        note(f"groups http {st} {errors(groups)}")
    for g in groups.get("data", []):
        note(f"group {g['attributes'].get('referenceName')} id={g['id']}")
    for inc in groups.get("included", []):
        a = inc.get("attributes", {})
        note(f"subscription {a.get('productId')} name={a.get('name')} state={a.get('state')} period={a.get('subscriptionPeriod')} id={inc['id']}")
    for d in subs:
        if d["attributes"].get("state") in ("WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_REVIEW"):
            st, items = call("GET", f"/v1/reviewSubmissions/{d['id']}/items?limit=20")
            for it in items.get("data", []):
                rel = it.get("relationships", {})
                kinds = [k for k, v in rel.items() if (v.get("data") if isinstance(v, dict) else None)]
                note(f"item {it['id']} state={it['attributes'].get('state')} kinds={kinds}")
            if st != 200:
                note(f"items http {st} {errors(items)}")
    sys.exit(0)

if os.environ.get("MODE") == "subs2":
    # 版 1.1 は審査待ちに入った（880e52d5）。定期購入2つだけ追いかけて出す。取り下げはしない。
    try:
        st, groups = call("GET", f"/v1/apps/{APP}/subscriptionGroups?include=subscriptions&limit=10")
        for g in groups.get("data", []):
            st, r = call("POST", "/v1/subscriptionGroupSubmissions", {"data": {"type": "subscriptionGroupSubmissions",
                         "relationships": {"subscriptionGroup": {"data": {"type": "subscriptionGroups", "id": g["id"]}}}}})
            note(f"group submit {g['attributes'].get('referenceName')} http {st} {errors(r)}")
        for inc in groups.get("included", []):
            if inc.get("type") == "subscriptions" and inc["attributes"].get("state") == "READY_TO_SUBMIT":
                st, r = call("POST", "/v1/subscriptionSubmissions", {"data": {"type": "subscriptionSubmissions",
                             "relationships": {"subscription": {"data": {"type": "subscriptions", "id": inc["id"]}}}}})
                note(f"sub {inc['attributes'].get('productId')} http {st} {errors(r)}")
        hook = "https://ik1-424-44363.vs.sakura.ne.jp/api/billing/apple/webhook"
        for attrs in ({"subscriptionStatusUrl": hook, "subscriptionStatusUrlForSandbox": hook},
                      {"subscriptionStatusUrlVersion": "V2"}):
            st, r = call("PATCH", f"/v1/apps/{APP}", {"data": {"type": "apps", "id": APP, "attributes": attrs}})
            note(f"notification {list(attrs)} http {st} {errors(r)}")
        st, app = call("GET", f"/v1/apps/{APP}?fields[apps]=subscriptionStatusUrl,subscriptionStatusUrlForSandbox,subscriptionStatusUrlVersion")
        note(f"app {json.dumps((app.get('data') or {}).get('attributes'), ensure_ascii=False)}")
    except Exception as ex:
        note(f"exception {type(ex).__name__}: {ex}")
    time.sleep(5)
    st, groups = call("GET", f"/v1/apps/{APP}/subscriptionGroups?include=subscriptions&limit=10")
    for inc in groups.get("included", []):
        note(f"after {inc['attributes'].get('productId')} state={inc['attributes'].get('state')}")
    sys.exit(0)

if os.environ.get("MODE") == "fixsubmit":
    # captain 2026-12-21「ちゃんと申請しろよ」「やってよ、ちゃんと」: 定期購入2つを版と一緒に審査へ。
    # 前回: 取り下げは通り、空の申請ができ、定期購入は「版が無い」で断られて止まった。順番を直して最後までやる。
    try:
        v11 = next((d for d in versions if d["attributes"].get("versionString") == "1.1"), None)
        if not v11:
            raise SystemExit("1.1 が見つからない")
        for d in subs:
            if d["attributes"].get("state") == "WAITING_FOR_REVIEW":
                st, r = call("PATCH", f"/v1/reviewSubmissions/{d['id']}",
                             {"data": {"type": "reviewSubmissions", "id": d["id"], "attributes": {"canceled": True}}})
                note(f"cancel {d['id']} http {st} {errors(r)}")
        state = None
        for _ in range(60):
            st, vv = call("GET", f"/v1/appStoreVersions/{v11['id']}")
            state = ((vv.get("data") or {}).get("attributes") or {}).get("appStoreState")
            if state in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"):
                break
            time.sleep(10)
        note(f"version state before={state}")
        st, s2 = call("GET", f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS&limit=10")
        ready = [x for x in s2.get("data", []) if x["attributes"].get("state") == "READY_FOR_REVIEW"]
        if ready:
            sid = ready[0]["id"]
        else:
            st, r = call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                         "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}})
            sid = (r.get("data") or {}).get("id")
            note(f"new submission http {st} {errors(r)}")
        note(f"submission {sid}")
        st, items = call("GET", f"/v1/reviewSubmissions/{sid}/items?limit=20")
        if not items.get("data"):
            st, r = call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                         "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
                         "appStoreVersion": {"data": {"type": "appStoreVersions", "id": v11["id"]}}}}})
            note(f"add version http {st} {errors(r)}")
        st, groups = call("GET", f"/v1/apps/{APP}/subscriptionGroups?include=subscriptions&limit=10")
        for inc in groups.get("included", []):
            if inc.get("type") == "subscriptions" and inc["attributes"].get("state") == "READY_TO_SUBMIT":
                st, r = call("POST", "/v1/subscriptionSubmissions", {"data": {"type": "subscriptionSubmissions",
                             "relationships": {"subscription": {"data": {"type": "subscriptions", "id": inc["id"]}}}}})
                note(f"sub {inc['attributes'].get('productId')} http {st} {errors(r)}")
        st, r = call("PATCH", f"/v1/reviewSubmissions/{sid}",
                     {"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
        note(f"submit http {st} state={((r.get('data') or {}).get('attributes') or {}).get('state')} {errors(r)}")
        hook = "https://ik1-424-44363.vs.sakura.ne.jp/api/billing/apple/webhook"
        st, r = call("PATCH", f"/v1/apps/{APP}", {"data": {"type": "apps", "id": APP, "attributes": {
                     "subscriptionStatusUrl": hook, "subscriptionStatusUrlForSandbox": hook, "subscriptionStatusUrlVersion": "V2"}}})
        note(f"notification url http {st} {errors(r)}")
    except Exception as ex:  # 途中で落ちても何が起きたかを残す
        note(f"exception {type(ex).__name__}: {ex}")
    time.sleep(5)
    st, vv = call("GET", f"/v1/appStoreVersions/{v11['id']}")
    note(f"after version 1.1 state={((vv.get('data') or {}).get('attributes') or {}).get('appStoreState')}")
    st, groups = call("GET", f"/v1/apps/{APP}/subscriptionGroups?include=subscriptions&limit=10")
    for inc in groups.get("included", []):
        note(f"after {inc['attributes'].get('productId')} state={inc['attributes'].get('state')}")
    st, s2 = call("GET", f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS&limit=10")
    for x in s2.get("data", []):
        if x["attributes"].get("state") != "COMPLETE":
            note(f"after submission {x['id']} state={x['attributes'].get('state')}")
    sys.exit(0)

if os.environ.get("MODE") != "submit":
    sys.exit(0)

# 2. 審査メモに値段の確認の答え
v11 = next((d for d in versions if d["attributes"].get("versionString") == "1.1"), None)
if v11:
    st, rd = call("GET", f"/v1/appStoreVersions/{v11['id']}/appStoreReviewDetail")
    if st == 200 and rd.get("data"):
        notes = rd["data"]["attributes"].get("notes") or ""
        if "Price confirmation" not in notes:
            new = (ANSWER + "\n\n" + notes).strip()[:4000]
            st2, r2 = call("PATCH", f"/v1/appStoreReviewDetails/{rd['data']['id']}",
                           {"data": {"type": "appStoreReviewDetails", "id": rd["data"]["id"], "attributes": {"notes": new}}})
            note(f"review notes http {st2} {errors(r2)}")
        else:
            note("review notes: already has the price confirmation")
    else:
        note(f"review detail http {st} {errors(rd)}")

# 2b. サポート URL・マーケティング URL（captain 2026-12-21「マーケティング URL は x.arts-db.com」）
if v11:
    st, locs = call("GET", f"/v1/appStoreVersions/{v11['id']}/appStoreVersionLocalizations")
    for loc in locs.get("data", []) if st == 200 else []:
        a = loc["attributes"]
        st3, r3 = call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
            "type": "appStoreVersionLocalizations", "id": loc["id"],
            "attributes": {"supportUrl": SUPPORT, "marketingUrl": MARKETING}}})
        note(f"urls {a.get('locale')} was support={a.get('supportUrl')} marketing={a.get('marketingUrl')} -> http {st3} {errors(r3)}")
    if st != 200:
        note(f"localizations http {st} {errors(locs)}")

# 3. 止まった審査を同じビルドで出し直す
target = [d for d in subs if d["attributes"].get("state") == "UNRESOLVED_ISSUES"]
if not target:
    note("submit: UNRESOLVED_ISSUES の審査が無いので出し直しはしない")
for d in target[:1]:
    st, r = call("PATCH", f"/v1/reviewSubmissions/{d['id']}",
                 {"data": {"type": "reviewSubmissions", "id": d["id"], "attributes": {"submitted": True}}})
    note(f"resubmit {d['id']} http {st} state={((r.get('data') or {}).get('attributes') or {}).get('state')} {errors(r)}")
