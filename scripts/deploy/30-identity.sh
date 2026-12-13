#!/usr/bin/env bash
# =====================================================================
# 30 - 部署 Cognito user pool、groups 與 app clients
#
# 沒有前置 stack。測試使用者由之後的 seed 腳本建立。
# =====================================================================
source "$(dirname "$0")/../env.sh"

cfn_deploy "$STACK_IDENTITY" "$CFN_DIR/30-identity.yaml"
