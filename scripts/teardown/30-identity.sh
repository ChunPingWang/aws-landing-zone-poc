#!/usr/bin/env bash
# =====================================================================
# 拆除 30 - Cognito user pool（連同所有使用者）
#
# 用法：scripts/teardown/30-identity.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "Cognito user pool 與所有使用者（${STACK_IDENTITY}）" "${1:-}"
cfn_delete "$STACK_IDENTITY"
rm -f "$STATE_DIR/users.env"        # 85-seed-users.sh 存在本機的測試使用者密碼
