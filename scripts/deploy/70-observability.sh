#!/usr/bin/env bash
# =====================================================================
# 70 - 部署可觀測性：Container Insights add-on、指標、告警、預存查詢、dashboard
#
# 前置：05、10、11、12、20、50、60
#
# 可用環境變數調整：
#   ENABLE_CLOUDWATCH_ADDON   auto（預設，依 Region 是否提供 add-on 決定）、true、false
#   ALARM_EMAIL               接收告警的 e-mail（選填；需點擊確認信）
#   WAF_BLOCKED_THRESHOLD     5 分鐘內 WAF 阻擋超過此數量就告警，預設 50
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_stack "$STACK_AUDIT"        "scripts/deploy/05-audit.sh"
require_stack "$STACK_NETWORK_APP"  "scripts/deploy/10-network-app.sh"
require_stack "$STACK_NETWORK_DATA" "scripts/deploy/11-network-data.sh"
require_stack "$STACK_TGW"          "scripts/deploy/12-transit-gateway.sh"
require_stack "$STACK_DATA"         "scripts/deploy/20-data.sh"
require_stack "$STACK_EKS"          "scripts/deploy/50-eks.sh"
require_stack "$STACK_EDGE"         "scripts/deploy/60-edge.sh"

ADDON="${ENABLE_CLOUDWATCH_ADDON:-auto}"
if [[ "$ADDON" == auto ]]; then
  VERSION="$(aws eks describe-addon-versions --addon-name amazon-cloudwatch-observability \
    --query 'addons[0].addonVersions[0].addonVersion' --output text 2>/dev/null || true)"
  if [[ -n "$VERSION" && "$VERSION" != None ]]; then
    ADDON=true
    log "使用 amazon-cloudwatch-observability add-on（${VERSION}）"
  else
    ADDON=false
    warn "${AWS_REGION} 沒有 amazon-cloudwatch-observability add-on：略過 Container Insights、container logs 與 traces 的收集"
    warn "其餘項目（指標、告警、查詢、dashboard）照常部署"
  fi
fi

PARAMS=(EnableCloudWatchAddon="$ADDON" WafBlockedThreshold="${WAF_BLOCKED_THRESHOLD:-50}")
[[ -n "${ALARM_EMAIL:-}" ]] && PARAMS+=(AlarmEmail="$ALARM_EMAIL")
cfn_deploy "$STACK_OBSERVABILITY" "$CFN_DIR/70-observability.yaml" "${PARAMS[@]}"
