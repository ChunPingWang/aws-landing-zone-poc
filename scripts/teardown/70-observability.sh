#!/usr/bin/env bash
# =====================================================================
# 拆除 70 - 可觀測性（add-on、指標、告警、預存查詢、dashboard）
#
# 用法：scripts/teardown/70-observability.sh [--yes]
# 註：add-on 自動建立的 /aws/containerinsights/<cluster>/* log group 會一併刪除。
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "可觀測性（${STACK_OBSERVABILITY}）" "${1:-}"
cfn_delete "$STACK_OBSERVABILITY"

# 這些 log group 是 add-on 在執行期間建立的，不屬於 stack
for lg in $(aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/${EKS_CLUSTER}/" \
              --query 'logGroups[].logGroupName' --output text 2>/dev/null || true); do
  [[ "$lg" == None ]] && continue
  aws logs delete-log-group --log-group-name "$lg" && log "已刪除 log group ${lg}"
done
