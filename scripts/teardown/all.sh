#!/usr/bin/env bash
# =====================================================================
# 反向拆除全部：80（微服務）→ 70 → 60 → 50 → 40 → 30 → 20 → 12 → 11 → 10 → 05 → 00
#
# 只確認一次。任何一步失敗就停止；修正後重跑即可，已不存在的 stack 會直接略過。
# 用法：scripts/teardown/all.sh [--yes]
# 時間：約 30 分鐘。
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "專案 ${PROJECT} 的全部資源（EKS、RDS 與資料、Cognito 使用者、所有 log）" "${1:-}"
DIR="$(dirname "$0")"
for step in 80-apps 70-observability 60-edge 50-eks 40-registry 30-identity 20-data \
            12-transit-gateway 11-network-data 10-network-app 05-audit 00-bootstrap-iam; do
  log "================ ${step} ================"
  "$DIR/$step.sh" --yes
done
ok "全部拆除完成"
