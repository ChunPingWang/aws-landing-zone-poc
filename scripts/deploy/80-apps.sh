#!/usr/bin/env bash
# =====================================================================
# 80 - 把四個微服務部署到 EKS，並建立對外的 Ingress（ALB + WAF）
#
# 前置：10、20、30、40、50、60，以及 75（image 已推送）
# 需要：kubectl、jq
#
# 步驟：
#   1. 從 Secrets Manager 取出資料庫帳密，建立成 Kubernetes Secret
#   2. 執行 db-init Job：替每個服務建立專屬的 database 與帳號
#   3. 套用 Deployment、Service、NetworkPolicy、Ingress
#   4. 等待服務就緒與 ALB 建立完成
#
# 可用環境變數調整：
#   IMAGE_TAG                預設為目前的 git commit（需與 75 使用的相同）
#   ENABLE_TRACING           true 或 false（預設）。true 時由 CloudWatch Observability add-on
#                            自動注入 OpenTelemetry agent；在 ap-east-2 是否可用待查證
#   ENABLE_ALB_ACCESS_LOGS   true 或 false（預設）。true 時 ALB access logs 寫入 05-audit 的 bucket；
#                            bucket policy 在 ap-east-2 是否適用待查證，設錯會讓 ALB 建立失敗
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_tools kubectl jq
require_stack "$STACK_NETWORK_APP" "scripts/deploy/10-network-app.sh"
require_stack "$STACK_DATA"        "scripts/deploy/20-data.sh"
require_stack "$STACK_IDENTITY"    "scripts/deploy/30-identity.sh"
require_stack "$STACK_REGISTRY"    "scripts/deploy/40-registry.sh"
require_stack "$STACK_EKS"         "scripts/deploy/50-eks.sh"
require_stack "$STACK_EDGE"        "scripts/deploy/60-edge.sh"

REGISTRY="$(stack_output "$STACK_REGISTRY" RegistryUri)"
TAG="$(image_tag)"
for svc in $SERVICES; do
  aws ecr describe-images --repository-name "${PROJECT}/${svc}" --image-ids imageTag="$TAG" >/dev/null 2>&1 \
    || die "ECR 找不到 ${svc}:${TAG}，請先執行 scripts/deploy/75-build-images.sh"
done

use_cluster
kubectl --context "$EKS_CLUSTER" apply -f "$K8S_DIR/00-namespace.yaml"

# ---------------- 1. Secrets 與設定 ----------------
# secret_from_stdin <名稱>：從標準輸入讀 KEY=VALUE，建立或更新 Secret（密碼不會出現在指令列）
secret_from_stdin() {
  kc create secret generic "$1" --from-env-file=/dev/stdin --dry-run=client -o yaml | kc apply -f - >/dev/null
}
# secret_json <stack 輸出名稱>：取出 Secrets Manager 裡的 JSON
secret_json() {
  aws secretsmanager get-secret-value --secret-id "$(stack_output "$STACK_DATA" "$1")" \
    --query SecretString --output text
}

log "建立資料庫帳密的 Secret"
DB_HOST="$(stack_output "$STACK_DATA" DbEndpoint)"
DB_PORT="$(stack_output "$STACK_DATA" DbPort)"
secret_json FxExchangeDbSecretArn | jq -r '"DB_NAME=\(.dbname)\nDB_USERNAME=\(.username)\nDB_PASSWORD=\(.password)"' | secret_from_stdin db-fx-exchange-service
secret_json TwdAccountDbSecretArn | jq -r '"DB_NAME=\(.dbname)\nDB_USERNAME=\(.username)\nDB_PASSWORD=\(.password)"' | secret_from_stdin db-twd-account-service
secret_json FxPositionDbSecretArn | jq -r '"DB_NAME=\(.dbname)\nDB_USERNAME=\(.username)\nDB_PASSWORD=\(.password)"' | secret_from_stdin db-fx-position-service
secret_json FcyAccountDbSecretArn | jq -r '"DB_NAME=\(.dbname)\nDB_USERNAME=\(.username)\nDB_PASSWORD=\(.password)"' | secret_from_stdin db-fcy-account-service
secret_json DbMasterSecretArn \
  | jq -r --arg h "$DB_HOST" --arg p "$DB_PORT" '"PGHOST=\($h)\nPGPORT=\($p)\nPGUSER=\(.username)\nPGPASSWORD=\(.password)\nPGSSLMODE=require"' \
  | secret_from_stdin db-master

kc create configmap fx-config \
  --from-literal=DB_HOST="$DB_HOST" \
  --from-literal=DB_PORT="$DB_PORT" \
  --from-literal=DB_SSLMODE=require \
  --from-literal=JWT_ISSUER_URI="$(stack_output "$STACK_IDENTITY" IssuerUri)" \
  --dry-run=client -o yaml | kc apply -f -
kc create configmap db-init-script --from-file=init.sh="$K8S_DIR/db-init/init.sh" \
  --dry-run=client -o yaml | kc apply -f -

# ---------------- 2. 建立各服務的 database 與帳號 ----------------
log "執行 db-init Job"
kc delete job db-init --ignore-not-found >/dev/null      # Job 不能修改，重跑前先刪掉舊的
kc apply -f "$K8S_DIR/10-db-init-job.yaml"
if ! kc wait --for=condition=complete job/db-init --timeout=300s; then
  kc logs job/db-init --tail=50 || true
  die "db-init Job 未完成。常見原因：pod 連不到 RDS（檢查 Transit Gateway 路由、rds-sg、NACL）"
fi
kc logs job/db-init --tail=5
kc delete secret db-master >/dev/null                    # 管理者帳密用完就移除，不留在 cluster 裡
ok "資料庫與帳號就緒"

# ---------------- 3. 套用 manifests ----------------
# render <檔案>：把 manifest 裡的佔位字串換成實際的值
ALB_ATTRIBUTES="idle_timeout.timeout_seconds=60"
if [[ "${ENABLE_ALB_ACCESS_LOGS:-false}" == "true" ]]; then
  require_stack "$STACK_AUDIT" "scripts/deploy/05-audit.sh"
  ALB_ATTRIBUTES="${ALB_ATTRIBUTES},access_logs.s3.enabled=true,access_logs.s3.bucket=$(stack_output "$STACK_AUDIT" LogBucketName),access_logs.s3.prefix=alb"
fi
render() {
  sed -e "s|__REGISTRY__|${REGISTRY}|g" \
      -e "s|__IMAGE_TAG__|${TAG}|g" \
      -e "s|__OTEL_INJECT__|${ENABLE_TRACING:-false}|g" \
      -e "s|__PUBLIC_CIDR_A__|$(stack_output "$STACK_NETWORK_APP" PublicSubnetACidr)|g" \
      -e "s|__PUBLIC_CIDR_B__|$(stack_output "$STACK_NETWORK_APP" PublicSubnetBCidr)|g" \
      -e "s|__ALB_NAME__|${ALB_NAME}|g" \
      -e "s|__ALB_SG_ID__|$(stack_output "$STACK_NETWORK_APP" AlbSgId)|g" \
      -e "s|__WAF_ACL_ARN__|$(stack_output "$STACK_EDGE" WebAclArn)|g" \
      -e "s|__ALB_ATTRIBUTES__|${ALB_ATTRIBUTES}|g" "$1"
}
log "套用 NetworkPolicy、Deployment、Service、Ingress（image tag：${TAG}）"
for f in 30-network-policy 20-apps 40-ingress; do
  render "$K8S_DIR/$f.yaml" | kc apply -f -
done

# ---------------- 4. 等待就緒 ----------------
for svc in $SERVICES; do
  kc rollout status "deployment/$svc" --timeout=300s \
    || { kc get pods -l "app=$svc"; kc logs "deployment/$svc" --tail=40 || true; die "${svc} 未就緒"; }
done
ok "四個服務就緒"

log "等待 ALB 建立"
URL=""
for i in $(seq 1 30); do
  URL="$(alb_url)"
  [[ -n "$URL" ]] && break
  sleep 10
done
[[ -n "$URL" ]] || { kc describe ingress fx-exchange | tail -n 20; die "Ingress 沒有取得 ALB 位址，請看上方的 Events"; }
aws elbv2 wait load-balancer-available --names "$ALB_NAME"
ok "對外入口：${URL}/api/v1/exchanges"
log "下一步：scripts/deploy/85-seed-users.sh 建立測試使用者，再執行 scripts/verify/verify.sh"
