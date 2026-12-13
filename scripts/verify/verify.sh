#!/usr/bin/env bash
# =====================================================================
# 驗證 Landing Zone 的安全設計與 Saga 行為（設計文件 v3 第 6 節的 13 項）
#
# 前置：scripts/deploy/all.sh 已完成（含 80-apps 與 85-seed-users）
# 需要：aws、kubectl、jq、curl
#
# 用法：scripts/verify/verify.sh [--rate-limit] [--cloudtrail]
#
#   預設執行 11 項，全部只讀取狀態或送出一般的 API 請求。
#   --rate-limit   加跑第 5 項：短時間送出大量請求觸發 WAF 速率限制。
#                  之後幾分鐘內，這台電腦的 IP 會持續被 WAF 阻擋。
#   --cloudtrail   加跑第 13 項：在 alb-sg 新增一條無害的規則再立刻移除，
#                  然後到 CloudTrail 找這兩筆操作紀錄（紀錄可能延遲數分鐘才出現）。
#
# 每一項除了檢查「行為」，最後也會列出可以在哪裡找到「證據」（log）。
# =====================================================================
source "$(dirname "$0")/../env.sh"

RUN_RATE_LIMIT=0; RUN_CLOUDTRAIL=0
for arg in "$@"; do
  case "$arg" in
    --rate-limit) RUN_RATE_LIMIT=1 ;;
    --cloudtrail) RUN_CLOUDTRAIL=1 ;;
    *) die "不認得的參數：${arg}" ;;
  esac
done

require_tools kubectl jq curl
PASS=0; FAIL=0; SKIP=0
pass() { echo -e "${C_GRN}[PASS]${C_OFF} $*"; PASS=$((PASS + 1)); }
fail() { echo -e "${C_RED}[FAIL]${C_OFF} $*"; FAIL=$((FAIL + 1)); }
skip() { echo -e "${C_YLW}[SKIP]${C_OFF} $*"; SKIP=$((SKIP + 1)); }
# expect <說明> <預期值> <實際值>
expect() { if [[ "$2" == "$3" ]]; then pass "$1（${3}）"; else fail "$1：預期 ${2}，實際 ${3}"; fi; }

# ---------------------------------------------------------------- 準備
use_cluster
BASE="$(alb_url)"
[[ -n "$BASE" ]] || die "找不到 Ingress 的 ALB 位址，請先執行 scripts/deploy/80-apps.sh"
API="$BASE/api/v1/exchanges"
log "入口：${API}"

[[ -f "$STATE_DIR/users.env" ]] || die "找不到 ${STATE_DIR}/users.env，請先執行 scripts/deploy/85-seed-users.sh"
# shellcheck disable=SC1091
source "$STATE_DIR/users.env"
POOL="$(stack_output "$STACK_IDENTITY" UserPoolId)"
CLIENT="$(stack_output "$STACK_IDENTITY" TestHarnessClientId)"
# token <使用者> <密碼>：向 Cognito 登入並取得 access token
token() {
  aws cognito-idp admin-initiate-auth --user-pool-id "$POOL" --client-id "$CLIENT" \
    --auth-flow ADMIN_USER_PASSWORD_AUTH --auth-parameters "USERNAME=$1,PASSWORD=$2" \
    --query 'AuthenticationResult.AccessToken' --output text
}
TOKEN_CUSTOMER="$(token customer1 "$PW_CUSTOMER1")"
TOKEN_VIEWER="$(token viewer1 "$PW_VIEWER1")"

BODY_FILE="$(mktemp)"; trap 'rm -f "$BODY_FILE"' EXIT
# http <curl 參數...>：印出 HTTP 狀態碼，回應內容存到 $BODY_FILE
http() { curl -s -o "$BODY_FILE" -w '%{http_code}' --max-time 20 "$@" || true; }
ORDER_OK='{"twdAccountId":"TWD-001","fcyAccountId":"FCY-001","currency":"USD","foreignAmount":10}'
ORDER_STEP3_FAILS='{"twdAccountId":"TWD-001","fcyAccountId":"FCY-999","currency":"USD","foreignAmount":10}'
post_order() { http -X POST "$API" -H 'Content-Type: application/json' "$@"; }

# ---------------------------------------------------------------- 南北向
echo; log "南北向：從網際網路進來的請求"

code="$(post_order -d "$ORDER_OK")"
expect " 1. 不帶 token 送出換匯" 401 "$code"

code="$(post_order -H "Authorization: Bearer $TOKEN_VIEWER" -d "$ORDER_OK")"
expect " 2. token 有效但 group 無權限（FX_VIEWER）" 403 "$code"

code="$(post_order -H "Authorization: Bearer $TOKEN_CUSTOMER" -d "$ORDER_OK")"
status="$(jq -r '.status // empty' "$BODY_FILE" 2>/dev/null || true)"
TX_OK="$(jq -r '.txId // empty' "$BODY_FILE" 2>/dev/null || true)"
expect " 3. FX_CUSTOMER 送出換匯" "201 COMPLETED" "$code $status"
if [[ -n "$TX_OK" ]]; then
  code="$(http "$API/$TX_OK" -H "Authorization: Bearer $TOKEN_VIEWER")"
  expect "    FX_VIEWER 可以查詢該筆結果" 200 "$code"
fi

# 對照組：同一個網址不帶攻擊字串時會到達應用程式（404，查無此筆）
PROBE="$API/00000000-0000-0000-0000-000000000000"
code_clean="$(http "$PROBE" -H "Authorization: Bearer $TOKEN_CUSTOMER")"
code_sqli="$(http -G "$PROBE" -H "Authorization: Bearer $TOKEN_CUSTOMER" --data-urlencode "q=1' OR '1'='1' --")"
expect " 4. 帶 SQL injection 字串的請求被 WAF 擋下（對照組到達應用程式）" "404 403" "$code_clean $code_sqli"

NODE_PUBLIC_IPS="$(aws ec2 describe-instances \
  --filters "Name=tag:eks:cluster-name,Values=$EKS_CLUSTER" Name=instance-state-name,Values=running \
  --query 'Reservations[].Instances[].[InstanceId,PublicIpAddress]' --output text)"
NODE_COUNT="$(grep -c . <<<"$NODE_PUBLIC_IPS" || true)"
WITH_PUBLIC="$(awk '$2 != "None"' <<<"$NODE_PUBLIC_IPS" | grep -c . || true)"
RDS_PUBLIC="$(aws rds describe-db-instances --db-instance-identifier "$PROJECT-postgres" \
  --query 'DBInstances[0].PubliclyAccessible' --output text)"
if [[ "$NODE_COUNT" -gt 0 ]]; then
  expect " 6. node 沒有 public IP、RDS 不可公開存取（${NODE_COUNT} 個 node）" "0 False" "$WITH_PUBLIC $RDS_PUBLIC"
else
  fail " 6. 找不到執行中的 EKS node"
fi

# ---------------------------------------------------------------- 東西向
echo; log "東西向：內部元件之間的連線"

# pod_get <deployment> <網址>：從該 pod 內發出 HTTP GET，成功回傳 0
pod_get() { kc exec "deployment/$1" -- wget -q -T 5 -O /dev/null "$2" >/dev/null 2>&1; }
# pod_tcp <deployment> <主機> <port>：從該 pod 內測試 TCP 連線，成功回傳 0
pod_tcp() { kc exec "deployment/$1" -- nc -z -w 5 "$2" "$3" >/dev/null 2>&1; }

if pod_get twd-account-service http://fcy-account-service:8080/actuator/health/readiness; then
  fail " 7. twd-account 不應該能直接呼叫 fcy-account，但連線成功了（NetworkPolicy 未生效）"
else
  pass " 7. twd-account 直接呼叫 fcy-account 被 NetworkPolicy 擋下"
fi

reachable=0
for svc in twd-account-service fx-position-service fcy-account-service; do
  pod_get fx-exchange-service "http://$svc:8080/actuator/health/readiness" && reachable=$((reachable + 1))
done
expect " 8. fx-exchange 可以呼叫三個下游服務" 3 "$reachable"

DB_HOST="$(stack_output "$STACK_DATA" DbEndpoint)"
db_ok=closed; other=closed
pod_tcp fx-exchange-service "$DB_HOST" 5432 && db_ok=open
pod_tcp fx-exchange-service "$DB_HOST" 5433 && other=open
expect " 9. 從 pod 到 RDS：5432 可連、其他 port（5433）被拒" "open closed" "$db_ok $other"

DATA_VPC="$(stack_output "$STACK_NETWORK_DATA" VpcId)"
igw="$(aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$DATA_VPC" \
  --query 'length(InternetGateways)' --output text)"
nat="$(aws ec2 describe-nat-gateways --filter "Name=vpc-id,Values=$DATA_VPC" Name=state,Values=pending,available \
  --query 'length(NatGateways)' --output text)"
default_routes="$(aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$DATA_VPC" \
  --query "length(RouteTables[].Routes[?DestinationCidrBlock=='0.0.0.0/0'][])" --output text)"
expect "10. Data VPC：Internet Gateway、NAT Gateway、預設路由的數量" "0 0 0" "$igw $nat $default_routes"

# 每個 TGW route table 應該只有一條靜態路由，指向對方 VPC 的網段
tgw_routes() {
  aws ec2 search-transit-gateway-routes --transit-gateway-route-table-id "$(stack_output "$STACK_TGW" "$1")" \
    --filters Name=state,Values=active --query 'Routes[].[DestinationCidrBlock,Type]' --output text | tr '\t' ' ' | tr '\n' ';'
}
APP_CIDR="$(stack_output "$STACK_NETWORK_APP" VpcCidr)"
DATA_CIDR="$(stack_output "$STACK_NETWORK_DATA" VpcCidr)"
expect "11. Transit Gateway route table：App 只能到 Data、Data 只能回 App" \
  "${DATA_CIDR} static; | ${APP_CIDR} static;" "$(tgw_routes AppTgwRouteTableId) | $(tgw_routes DataTgwRouteTableId)"

# ---------------------------------------------------------------- Saga
echo; log "Saga：失敗時自動補償"

code="$(post_order -H "Authorization: Bearer $TOKEN_CUSTOMER" -d "$ORDER_STEP3_FAILS")"
status="$(jq -r '.status // empty' "$BODY_FILE" 2>/dev/null || true)"
trail="$(jq -r '[.steps[]? | "\(.step):\(.event)"] | join(" ")' "$BODY_FILE" 2>/dev/null || true)"
TX_FAILED="$(jq -r '.txId // empty' "$BODY_FILE" 2>/dev/null || true)"
compensated="no"
[[ "$trail" == *"fcy-credit:FAILED fx-reserve:COMPENSATED twd-debit:COMPENSATED"* ]] && compensated="yes"
expect "12. 第 3 步失敗：前兩步依反向順序補償" "422 COMPENSATED yes" "$code $status $compensated"
[[ -n "$trail" ]] && echo "       軌跡：${trail}"

# ---------------------------------------------------------------- 選擇性項目
echo; log "選擇性項目"

if [[ "$RUN_CLOUDTRAIL" == 1 ]]; then
  ALB_SG="$(stack_output "$STACK_NETWORK_APP" AlbSgId)"
  # 192.0.2.1 屬於文件專用的保留網段，這條規則不會放行任何真實來源
  aws ec2 authorize-security-group-ingress --group-id "$ALB_SG" --protocol tcp --port 65000 --cidr 192.0.2.1/32 >/dev/null
  aws ec2 revoke-security-group-ingress --group-id "$ALB_SG" --protocol tcp --port 65000 --cidr 192.0.2.1/32 >/dev/null
  log "已在 ${ALB_SG} 新增並移除一條測試規則，等待 CloudTrail 紀錄（最多 10 分鐘）"
  found=0
  for i in $(seq 1 20); do
    found="$(aws cloudtrail lookup-events --max-results 20 \
      --lookup-attributes AttributeKey=ResourceName,AttributeValue="$ALB_SG" \
      --query "length(Events[?EventName=='RevokeSecurityGroupIngress'])" --output text 2>/dev/null || echo 0)"
    [[ "$found" != "0" ]] && break
    sleep 30
  done
  if [[ "$found" != "0" ]]; then pass "13. CloudTrail 查得到 Security Group 的變更紀錄"
  else fail "13. 10 分鐘內 CloudTrail 沒有出現變更紀錄"; fi
else
  skip "13. CloudTrail 變更紀錄（加上 --cloudtrail 才執行）"
fi

if [[ "$RUN_RATE_LIMIT" == 1 ]]; then
  LIMIT="$(aws cloudformation describe-stacks --stack-name "$STACK_EDGE" \
    --query "Stacks[0].Parameters[?ParameterKey=='RateLimit'].ParameterValue" --output text)"
  TOTAL=$((LIMIT + 200))
  log "送出 ${TOTAL} 個請求（WAF 上限為 5 分鐘 ${LIMIT} 個）"
  seq 1 "$TOTAL" | xargs -P 20 -I{} curl -s -o /dev/null --max-time 10 "$PROBE" || true
  blocked=0
  for i in $(seq 1 12); do      # WAF 的速率統計有延遲，最多等 2 分鐘
    [[ "$(http "$PROBE" -H "Authorization: Bearer $TOKEN_CUSTOMER")" == "403" ]] && { blocked=1; break; }
    sleep 10
  done
  if [[ "$blocked" == 1 ]]; then pass " 5. 超過速率上限後被 WAF 阻擋（這台電腦的 IP 會持續被擋幾分鐘）"
  else fail " 5. 送出 ${TOTAL} 個請求後仍未被 WAF 阻擋"; fi
else
  skip " 5. WAF 速率限制（加上 --rate-limit 才執行）"
fi

# ---------------------------------------------------------------- 證據
echo; log "到哪裡看證據（CloudWatch → Logs Insights → Saved queries；log 可能延遲 1–5 分鐘）"
cat <<HINT
  第 4、5 項   ${PROJECT}/03-waf-blocked-requests
  第 9 項      ${PROJECT}/02-rejected-network-flows（找 dstPort = 5433）
  第 13 項     ${PROJECT}/01-who-changed-security-groups
  Dashboard    ${PROJECT}-landing-zone
  Saga 軌跡    API：GET ${API}/<txId>${TX_FAILED:+（例如 ${TX_FAILED}）}
               log：kubectl -n ${K8S_NAMESPACE} logs deployment/fx-exchange-service | grep txId=<txId>
HINT

echo; log "結果：PASS=${PASS}  FAIL=${FAIL}  SKIP=${SKIP}"
[[ "$FAIL" -eq 0 ]] || die "有 ${FAIL} 項未通過"
ok "驗證通過"
