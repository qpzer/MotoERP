#!/bin/bash
set -euo pipefail
umask 077
export PYTHONUNBUFFERED=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export P6REF_GATEWAY_URL="${P6REF_GATEWAY_URL:-http://192.168.1.20:8080}"
export P6REF_ENV_FILE="${P6REF_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
export P6REF_COMPOSE_FILE="${P6REF_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
export P6REF_PROJECT="${P6REF_PROJECT:-moto-erp}"

[ -f "$P6REF_ENV_FILE" ] || {
    printf '[p6-ref] ERROR: missing %s; start the stack with ./scripts/start.sh\n' "$P6REF_ENV_FILE" >&2
    exit 1
}
[ -f "$P6REF_COMPOSE_FILE" ] || {
    printf '[p6-ref] ERROR: missing %s\n' "$P6REF_COMPOSE_FILE" >&2
    exit 1
}
command -v docker >/dev/null || {
    printf '[p6-ref] ERROR: docker is not available\n' >&2
    exit 1
}
command -v python3 >/dev/null || {
    printf '[p6-ref] ERROR: python3 is required\n' >&2
    exit 1
}

python3 - <<'PY_P6REF'
import json
import os
import secrets
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

BASE = os.environ["P6REF_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["P6REF_ENV_FILE"]
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", os.environ["P6REF_PROJECT"],
           "-f", os.environ["P6REF_COMPOSE_FILE"]]
SUFFIX = uuid.uuid4().hex[:10].upper()
ASSERTIONS = 0
REQUESTS = 0
LAST = {}


class Failure(RuntimeError):
    pass


def check(condition, label):
    global ASSERTIONS
    ASSERTIONS += 1
    if not condition:
        raise Failure(label)


def equal(actual, expected, label):
    check(actual == expected, label + ": actual=" + repr(actual) + " expected=" + repr(expected))


def load_env():
    values = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\r\n")
            if line and not line.lstrip().startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value
    return values


ENV = load_env()


def password(name):
    key = "ERP_DEMO_" + name.upper() + "_PASSWORD"
    value = os.environ.get(key) or ENV.get(key)
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise Failure("missing local demo password for " + name)
    return value


def opener():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def raw_request(method, path, body=None, token=None, idem=None):
    global REQUESTS
    REQUESTS += 1
    trace_id = secrets.token_hex(16)
    headers = {"Accept": "application/json",
               "traceparent": "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    if idem:
        headers["Idempotency-Key"] = idem
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with opener().open(req, timeout=30) as response:
            status, raw = response.status, response.read()
    except urllib.error.HTTPError as ex:
        status, raw = ex.code, ex.read()
    except (urllib.error.URLError, TimeoutError):
        raise Failure(method + " " + path + ": gateway unreachable") from None
    try:
        payload = json.loads(raw.decode("utf-8")) if raw else None
    except (UnicodeDecodeError, json.JSONDecodeError):
        payload = None
    LAST.clear()
    LAST.update({"method": method, "path": path, "status": status, "payload": payload,
                 "traceId": trace_id})
    return status, payload, trace_id


def last_request():
    value = dict(LAST)
    if not value:
        return ""
    message = value.get("payload")
    detail = ""
    if isinstance(message, dict):
        if message.get("code") is not None:
            detail += " code=" + repr(message.get("code"))
        if message.get("traceId") is not None:
            detail += " traceId=" + str(message.get("traceId"))
    return (" last=" + value["method"] + " " + value["path"] + " HTTP "
            + str(value["status"]) + detail)


def call_ok(method, path, body=None, token=None, idem=None, expected=(200,), label=None):
    label = label or (method + " " + path)
    status, payload, trace_id = raw_request(method, path, body, token, idem)
    check(status in expected, label + ": HTTP " + str(status) + last_request())
    check(isinstance(payload, dict), label + ": response is not a JSON object" + last_request())
    equal(payload.get("traceId"), trace_id, label + " trace propagation")
    equal(payload.get("code"), "OK", label + " result code")
    return payload.get("data")


def assert_error_response(status, payload, trace_id, expected_status, expected_code, label):
    check(status == expected_status, label + ": HTTP " + str(status) + last_request())
    check(isinstance(payload, dict), label + ": response is not a JSON error object" + last_request())
    equal(payload.get("code"), expected_code, label + " error code")
    check("data" in payload and payload.get("data") is None,
          label + ": error data must be present and null")
    trace = payload.get("traceId")
    check(isinstance(trace, str) and len(trace) == 32
          and all(ch in "0123456789abcdef" for ch in trace), label + ": invalid traceId")
    check(trace != "0" * 32, label + ": traceId must not be all zero")
    equal(trace, trace_id, label + " traceId matches the request traceparent")


def login(name):
    data = call_ok("POST", "/api/auth/login", {"username": name, "password": password(name)},
                   label="login " + name)
    check(isinstance(data, dict), name + " login data is missing")
    token = data.get("accessToken")
    check(isinstance(token, str) and token.count(".") == 2, name + " login token is missing")
    return token


def key(case):
    return "P6-REF-" + case + "-" + SUFFIX + "-" + uuid.uuid4().hex[:8]


def find_code(path, code, token, label):
    query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": code, "sort": "code,asc"})
    data = call_ok("GET", path + "?" + query, token=token, label=label)
    content = data.get("content") if isinstance(data, dict) else None
    check(isinstance(content, list), label + ": content is missing")
    matches = [row for row in content if row.get("code") == code]
    equal(len(matches), 1, label + " must return exactly one " + code)
    return matches[0]


def db_rows(sql):
    result = subprocess.run(COMPOSE + [
        "exec", "-T", "mysql", "sh", "-c",
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot '
        '--default-character-set=utf8mb4 -N -B --raw -e "$1"', "sh", sql],
        text=True, capture_output=True, timeout=90)
    if result.returncode != 0:
        raise Failure("read-only database query failed; inspect the mysql service")
    output = result.stdout.strip()
    if not output:
        return []
    return [line.split("\t") for line in output.splitlines()]


def table_counts(targets):
    columns = ", ".join("(SELECT COUNT(*) FROM " + target + ")" for target in targets)
    rows = db_rows("SELECT " + columns)
    equal(len(rows), 1, "row count query returned one row")
    equal(len(rows[0]), len(targets), "row count query returned every column")
    return {target: int(value) for target, value in zip(targets, rows[0])}


def counts_text(counts):
    return ",".join(name.split(".")[-1] + "=" + str(value) for name, value in counts.items())


def assert_counts_unchanged(before, after, label):
    for target in before:
        if after[target] != before[target]:
            print("[p6-ref] ERROR " + label + " left a partial effect on " + target
                  + "; before=" + counts_text(before) + " after=" + counts_text(after)
                  + "; no automatic cleanup was attempted", file=sys.stderr)
        equal(after[target], before[target], label + " " + target + " row count")


def negative_case(label, method, path, expected_status, expected_code, targets,
                  body=None, token=None, idem=None):
    before = table_counts(targets)
    status, payload, trace_id = raw_request(method, path, body, token, idem)
    after = table_counts(targets)
    assert_counts_unchanged(before, after, label)
    assert_error_response(status, payload, trace_id, expected_status, expected_code, label)


def report(label, start_requests, start_assertions, detail=""):
    print("[p6-ref] PASS " + label + " requests=" + str(REQUESTS - start_requests)
          + " assertions=" + str(ASSERTIONS - start_assertions)
          + ((" " + detail) if detail else ""))


def purchase_negative_cases(supplier, item, warehouse, token):
    start_requests, start_assertions = REQUESTS, ASSERTIONS
    missing_supplier = {"supplierId": 999999999, "warehouseId": warehouse["id"],
                        "lines": [{"itemId": item["id"], "quantity": "1", "unitPrice": "1.00"}]}
    negative_case("purchase order with a missing supplier", "POST", "/api/purchase/orders",
                  400, "COMMON_VALIDATION_FAILED",
                  ("erp_purchase.purchase_order", "erp_purchase.purchase_order_line",
                   "erp_purchase.outbox_event"),
                  missing_supplier, token, key("purchase-supplier"))

    missing_warehouse = {"supplierId": supplier["id"], "warehouseId": 999999999,
                         "lines": [{"itemId": item["id"], "quantity": "1", "unitPrice": "1.00"}]}
    negative_case("purchase order with a missing warehouse", "POST", "/api/purchase/orders",
                  404, "COMMON_RESOURCE_NOT_FOUND",
                  ("erp_purchase.purchase_order", "erp_purchase.purchase_order_line",
                   "erp_purchase.outbox_event"),
                  missing_warehouse, token, key("purchase-warehouse"))

    missing_item = {"supplierId": supplier["id"], "warehouseId": warehouse["id"],
                    "lines": [{"itemId": 999999999, "quantity": "1", "unitPrice": "1.00"}]}
    negative_case("purchase order with a missing product", "POST", "/api/purchase/orders",
                  404, "COMMON_RESOURCE_NOT_FOUND",
                  ("erp_purchase.purchase_order", "erp_purchase.purchase_order_line",
                   "erp_purchase.outbox_event"),
                  missing_item, token, key("purchase-item"))
    report("purchase missing supplier/warehouse/product", start_requests, start_assertions,
           "3 cases; order, line and outbox counts unchanged")


def settlement_negative_cases(token):
    start_requests, start_assertions = REQUESTS, ASSERTIONS
    body = {"amount": "1.00", "method": "BANK", "paidAt": None, "remark": "P6-REF settlement target"}
    targets = ("erp_accounting.fin_settlement", "erp_accounting.inbox_message")
    negative_case("settlement for a missing receivable", "POST",
                  "/api/accounting/receivables/999999999/settlements", 404,
                  "COMMON_RESOURCE_NOT_FOUND", targets, body, token, key("receivable-settle"))
    negative_case("settlement for a missing payable", "POST",
                  "/api/accounting/payables/999999999/settlements", 404,
                  "COMMON_RESOURCE_NOT_FOUND", targets, body, token, key("payable-settle"))
    report("accounting settlement with missing targets", start_requests, start_assertions,
           "2 cases; fin_settlement and inbox_message counts unchanged")


def contact_negative_case(token):
    start_requests, start_assertions = REQUESTS, ASSERTIONS
    negative_case("contact for a missing customer", "POST",
                  "/api/crm/customers/999999999/contacts", 404, "COMMON_RESOURCE_NOT_FOUND",
                  ("erp_sales.crm_contact",),
                  {"name": "P6-REF contact", "isPrimary": False}, token, key("contact-customer"))
    report("contact with a missing customer", start_requests, start_assertions,
           "crm_contact count unchanged")


def production_product_type_case(warehouse, component, token):
    start_requests, start_assertions = REQUESTS, ASSERTIONS
    product = call_ok("POST", "/api/inventory/items", {
        "code": "P6REF-PRODUCT-" + SUFFIX, "name": "P6-REF raw-material product " + SUFFIX,
        "itemType": "COMPONENT", "unit": "PCS", "status": "ACTIVE",
    }, token=token, idem=key("product"), expected=(201,), label="create P6-REF component product")
    check(product.get("itemType") == "COMPONENT", "P6-REF product must start as COMPONENT")

    bom = call_ok("POST", "/api/mes/boms", {
        "productItemId": product["id"], "bomVersion": 1,
        "remark": "P6-REF reference negative " + SUFFIX,
        "lines": [{"componentItemId": component["id"], "quantity": "1"}],
    }, token=token, idem=key("bom"), expected=(201,), label="create P6-REF BOM")
    bom = call_ok("POST", "/api/mes/boms/" + str(bom["id"]) + "/activate",
                  {"version": bom["version"]}, token=token, idem=key("bom-activate"),
                  label="activate P6-REF BOM")
    equal(bom.get("status"), "ACTIVE", "P6-REF BOM must be active")

    raw = None
    try:
        raw = call_ok("PUT", "/api/inventory/items/" + str(product["id"]), {
            "code": product["code"], "name": product["name"], "itemType": "RAW_MATERIAL",
            "unit": product["unit"], "status": "ACTIVE", "version": product["version"],
        }, token=token, label="turn P6-REF product into a raw material")
        equal(raw.get("itemType"), "RAW_MATERIAL", "P6-REF product must be RAW_MATERIAL")

        targets = ("erp_inventory.mes_production_order", "erp_inventory.mes_production_material",
                   "erp_inventory.outbox_event", "erp_inventory.inv_stock_reservation",
                   "erp_inventory.inv_stock_ledger")
        negative_case("production order whose product is a raw material", "POST",
                      "/api/mes/production-orders", 400, "MES_PRODUCTION_PRODUCT_INVALID",
                      targets,
                      {"productItemId": product["id"], "warehouseId": warehouse["id"],
                       "plannedQty": "1", "bomId": bom["id"]},
                      token, key("production-product-type"))
    finally:
        if raw is not None:
            restored = call_ok("PUT", "/api/inventory/items/" + str(product["id"]), {
                "code": raw["code"], "name": raw["name"], "itemType": "COMPONENT",
                "unit": raw["unit"], "status": "ACTIVE", "version": raw["version"],
            }, token=token, label="restore P6-REF product to COMPONENT")
            equal(restored.get("itemType"), "COMPONENT",
                  "P6-REF product type must be restored to COMPONENT")
            print("[p6-ref] retained legal history: item " + product["code"] + " id="
                  + str(product["id"]) + " and ACTIVE BOM id=" + str(bom["id"])
                  + "; item type restored to COMPONENT and nothing was deleted")

    report("production order with a raw-material product", start_requests, start_assertions,
           "mes_production_order, material, outbox, reservation and ledger counts unchanged")


def run():
    print("[p6-ref] gateway " + BASE + "; real authenticated API negatives with row-count checks")
    admin = login("admin")
    purchase = login("purchase")
    sales = login("sales")
    finance = login("finance")

    supplier = find_code("/api/purchase/suppliers", "SU-001", purchase, "find SU-001")
    item = find_code("/api/inventory/items", "MAT-001", admin, "find MAT-001")
    component = find_code("/api/inventory/items", "MAT-002", admin, "find MAT-002")
    warehouse = find_code("/api/inventory/warehouses", "WH-001", admin, "find WH-001")

    purchase_negative_cases(supplier, item, warehouse, purchase)
    contact_negative_case(sales)
    settlement_negative_cases(finance)
    production_product_type_case(warehouse, component, admin)

    summary = ("reference=pass assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
               + " purchaseMissingReferences=3 productionProductType=1 accountingMissingTargets=2"
               + " contactMissingCustomer=1")
    print("[p6-ref] " + summary)


try:
    run()
except Failure as ex:
    print("[p6-ref] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " " + str(ex) + last_request(), file=sys.stderr)
    raise SystemExit(1)
except Exception as ex:
    print("[p6-ref] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " " + type(ex).__name__ + ": " + str(ex) + last_request(), file=sys.stderr)
    raise SystemExit(1)
PY_P6REF
