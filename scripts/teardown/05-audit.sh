#!/usr/bin/env bash
# =====================================================================
# 拆除 05 - CloudTrail 與 log bucket（連同裡面所有 log）
#
# S3 bucket 必須是空的才能刪除，所以會先停止 CloudTrail 再清空 bucket。
# 前置：70-observability 必須已拆除（它引用了這個 stack 的 export）。
# 若 CloudTrail 在清空後又補送一個檔案，bucket 會刪除失敗；重跑本腳本即可。
# 用法：scripts/teardown/05-audit.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "CloudTrail 與 log bucket 內所有紀錄（${STACK_AUDIT}）" "${1:-}"
if [[ "$(stack_status "$STACK_AUDIT")" != NOT_FOUND ]]; then
  TRAIL="$(stack_output "$STACK_AUDIT" TrailName)"
  BUCKET="$(stack_output "$STACK_AUDIT" LogBucketName)"
  if [[ -n "$TRAIL" && "$TRAIL" != None ]]; then
    aws cloudtrail stop-logging --name "$TRAIL" 2>/dev/null && log "已停止 CloudTrail ${TRAIL}" || true
  fi
  if [[ -n "$BUCKET" && "$BUCKET" != None ]] && aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
    log "清空 bucket ${BUCKET}"
    aws s3 rm "s3://${BUCKET}" --recursive --only-show-errors
  fi
fi
cfn_delete "$STACK_AUDIT"
