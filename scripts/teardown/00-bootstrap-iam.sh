#!/usr/bin/env bash
# =====================================================================
# 拆除 00 - CloudFormation execution role
#
# 必須最後拆：其他 stack 是透過這個 role 建立的，刪除它們時也要用到同一個 role。
# role 先被刪掉的話，那些 stack 會卡住無法刪除。
# 用法：scripts/teardown/00-bootstrap-iam.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "CloudFormation execution role（${STACK_BOOTSTRAP}）" "${1:-}"
REMAINING="$(aws cloudformation describe-stacks \
  --query "Stacks[?starts_with(StackName, '${PROJECT}-') && StackName != '${STACK_BOOTSTRAP}'].StackName" \
  --output text)"
if [[ -n "$REMAINING" && "$REMAINING" != None ]]; then
  die "仍有其他 stack 存在，請先拆除它們：$(tr '\t' ' ' <<<"$REMAINING")"
fi
cfn_delete "$STACK_BOOTSTRAP"
