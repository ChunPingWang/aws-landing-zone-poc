#!/usr/bin/env bash
# =====================================================================
# 依序部署全部 stack：preflight → 00 → 05 → 10 → 11 → 12 → 20 → 30 → 40 → 50 → 60 → 70
#
# 任何一步失敗就停止。修正後重跑即可，已完成的 stack 會直接略過。
# 時間：全部約 40–50 分鐘（EKS 與 RDS 最久）。
# =====================================================================
source "$(dirname "$0")/../env.sh"

DIR="$(dirname "$0")"
for step in 01-preflight 00-bootstrap-iam 05-audit 10-network-app 11-network-data 12-transit-gateway \
            20-data 30-identity 40-registry 50-eks 60-edge 70-observability; do
  log "================ ${step} ================"
  "$DIR/$step.sh"
done
ok "全部部署完成"
