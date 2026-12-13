#!/usr/bin/env bash
# =====================================================================
# 05 - 部署稽核基礎：CloudTrail（管理事件）與 log 用的 S3 bucket
#
# 排在網路之前，後續所有部署動作都會被 CloudTrail 記錄。
#
# 費用：若帳號已有其他 trail 在記錄管理事件，這會是第二份副本，CloudTrail 會另外計費。
# =====================================================================
source "$(dirname "$0")/../env.sh"

cfn_deploy "$STACK_AUDIT" "$CFN_DIR/05-audit.yaml"
