#!/usr/bin/env bash
# =====================================================================
# 拆除 20 - RDS PostgreSQL 與資料庫帳密 secret
#
# 不保留最終 snapshot，資料會永久刪除。
# 前置：70-observability 必須已拆除（它引用了這個 stack 的 export）。
# 用法：scripts/teardown/20-data.sh [--yes]
# 時間：約 5–10 分鐘。
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "RDS PostgreSQL 與其中所有資料，不保留 snapshot（${STACK_DATA}）" "${1:-}"
cfn_delete "$STACK_DATA"
