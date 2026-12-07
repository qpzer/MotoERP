#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE_URL="${ERP_DEMO_GATEWAY_URL:-http://192.168.1.20:8080}"
export ERP_DEMO_BASE_URL="$BASE_URL"
export ERP_DEMO_ENV_FILE="$ROOT_DIR/deploy/compose/.env"

python3 - <<'PY'
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

base = os.environ["ERP_DEMO_BASE_URL"].rstrip("/")
env_file = os.environ["ERP_DEMO_ENV_FILE"]
values = {}
with open(env_file, encoding="utf-8") as handle:
    for raw_line in handle:
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value


def request(method, path, body=None, idem=None, token=None, expected=(200,)):
    headers = {"Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if idem:
        headers["Idempotency-Key"] = idem
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(base + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as response:
            status = response.status
            raw = response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8")
        try:
            detail = json.loads(raw)
            message = f"{detail.get('code', error.code)}: {detail.get('message', 'request failed')}"
            if detail.get("traceId"):
                message += " traceId=" + detail["traceId"]
        except json.JSONDecodeError:
            message = f"HTTP {error.code}"
        raise RuntimeError(f"{method} {path} failed: {message}") from None
    if status not in expected:
        raise RuntimeError(f"{method} {path} returned unexpected HTTP {status}")
    payload = json.loads(raw)
    if payload.get("code") != "OK":
        raise RuntimeError(f"{method} {path} failed: {payload.get('code')}")
    return payload["data"]


def login(username):
    password = values.get("ERP_DEMO_" + username.upper() + "_PASSWORD")
    if not password or len(password) < 8 or password.startswith("replace-with"):
        raise RuntimeError("missing or invalid local demo password for " + username)
    return request("POST", "/api/auth/login", {"username": username, "password": password})["accessToken"]


def find(path, code):
    query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": code, "sort": "code,asc"})
    values = request("GET", path + "?" + query, token=token)["content"]
    exact = [value for value in values if value.get("code") == code]
    if len(exact) > 1:
        raise RuntimeError("duplicate demo business code: " + code)
    return exact[0] if exact else None


def ensure(path, code, body):
    existing = find(path, code)
    if existing:
        return existing
    return request("POST", path, body, idem="DEMO-" + code + "-CREATE", token=token, expected=(200, 201))


token = login("admin")
customer = ensure("/api/crm/customers", "CU-001", {
    "code": "CU-001", "name": "演示客户有限公司", "phone": "021-55550001",
    "email": "customer@example.invalid", "address": "上海市演示路 1 号", "status": "ACTIVE",
})
supplier = ensure("/api/purchase/suppliers", "SU-001", {
    "code": "SU-001", "name": "演示供应商有限公司", "contactName": "演示联系人",
    "phone": "021-55550002", "email": "supplier@example.invalid", "address": "苏州市演示路 2 号", "status": "ACTIVE",
})
for code, name, location in (
    ("WH-001", "主仓库", "演示园区 A 区"),
    ("WH-002", "备用仓库", "演示园区 B 区"),
):
    ensure("/api/inventory/warehouses", code, {
        "code": code, "name": name, "location": location, "status": "ACTIVE",
    })
products = {}
for code, name, item_type, unit in (
    ("MAT-001", "演示原材料 A", "RAW_MATERIAL", "PCS"),
    ("MAT-002", "演示原材料 B", "RAW_MATERIAL", "PCS"),
    ("FG-001", "演示产成品", "FINISHED_GOOD", "PCS"),
):
    products[code] = ensure("/api/inventory/items", code, {
        "code": code, "name": name, "itemType": item_type, "unit": unit, "status": "ACTIVE",
    })
query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": "FG-001", "sort": "createdAt,asc"})
boms = request("GET", "/api/mes/boms?" + query, token=token)["content"]
bom = next((value for value in boms if value["productItemId"] == products["FG-001"]["id"]
            and value["bomVersion"] == 1), None)
if bom is None:
    bom = request("POST", "/api/mes/boms", {
        "productItemId": products["FG-001"]["id"], "bomVersion": 1,
        "remark": "单层 BOM 演示；不含多级展开、工艺路线或成本核算",
        "lines": [
            {"componentItemId": products["MAT-001"]["id"], "quantity": 2},
            {"componentItemId": products["MAT-002"]["id"], "quantity": 1},
        ],
    }, idem="DEMO-FG-001-BOM-V1-CREATE", token=token, expected=(200, 201))
if bom["status"] == "DRAFT":
    request("POST", f"/api/mes/boms/{bom['id']}/activate", {},
            idem="DEMO-FG-001-BOM-V1-ACTIVATE", token=token)
request("POST", "/api/inventory/demo/opening-stock", {},
        idem="DEMO-OPENING-STOCK-INITIALIZE", token=token)
print("demo data ready: 6 accounts, 1 customer, 1 supplier, 3 products, 2 warehouses, 1 active BOM, 6 opening balances")
PY
