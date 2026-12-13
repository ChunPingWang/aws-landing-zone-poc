#!/usr/bin/env bash
# =====================================================================
# 所有腳本共用的設定與 helper。
# 用法：source scripts/env.sh
#
# 注意：變數後面若緊接全形字元，一律寫成 ${var}。
#       macOS 內建的 bash 3.2 會把全形字元誤判為變數名稱的一部分。
# =====================================================================
set -euo pipefail

export PROJECT="${PROJECT:-lz-poc}"
export AWS_REGION="${AWS_REGION:-ap-east-2}"      # 台北
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT
export CFN_DIR="$REPO_ROOT/infra/cloudformation"

# Stack 名稱（與 infra/cloudformation 下的檔名同編號）
export STACK_NETWORK_APP="$PROJECT-10-network-app"
export STACK_NETWORK_DATA="$PROJECT-11-network-data"
export STACK_TGW="$PROJECT-12-transit-gateway"

C_RED='\033[0;31m'; C_GRN='\033[0;32m'; C_YLW='\033[1;33m'; C_BLU='\033[0;34m'; C_OFF='\033[0m'
log()  { echo -e "${C_BLU}[$(date +%H:%M:%S)]${C_OFF} $*"; }
ok()   { echo -e "${C_GRN}[OK]${C_OFF} $*"; }
warn() { echo -e "${C_YLW}[WARN]${C_OFF} $*"; }
die()  { echo -e "${C_RED}[ERROR]${C_OFF} $*" >&2; exit 1; }

# ---------------------------------------------------------------- CloudFormation helpers

# stack_status <stack>：回傳 stack 狀態；不存在時回傳 NOT_FOUND
stack_status() {
  aws cloudformation describe-stacks --stack-name "$1" \
    --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NOT_FOUND
}

# require_stack <stack> <提示>：確認前置 stack 已部署完成
require_stack() {
  local status; status="$(stack_status "$1")"
  case "$status" in
    CREATE_COMPLETE|UPDATE_COMPLETE) ;;
    *) die "前置 stack $1 尚未就緒（狀態：${status}）。請先執行 $2" ;;
  esac
}

# show_failures <stack>：列出最近失敗的資源與原因
show_failures() {
  aws cloudformation describe-stack-events --stack-name "$1" --max-items 30 \
    --query "StackEvents[?contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatusReason]" \
    --output table 2>/dev/null || true
}

# show_outputs <stack>
show_outputs() {
  aws cloudformation describe-stacks --stack-name "$1" \
    --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table
}

# cfn_deploy <stack> <template-file> [Key=Value ...]
# 可重複執行：stack 不存在就建立，已存在就更新，沒有變更則直接結束。
cfn_deploy() {
  local stack="$1" tpl="$2"; shift 2
  local status; status="$(stack_status "$stack")"
  if [[ "$status" == ROLLBACK_COMPLETE ]]; then
    # 第一次建立就失敗的 stack 不含任何資源，也無法更新，只能刪掉重建
    warn "stack ${stack} 上次建立失敗（ROLLBACK_COMPLETE），先刪除再重建"
    aws cloudformation delete-stack --stack-name "$stack"
    aws cloudformation wait stack-delete-complete --stack-name "$stack"
  fi
  log "部署 stack ${stack}（${tpl##*/}）到 ${AWS_REGION}"
  local params=(ProjectName="$PROJECT" "$@")
  aws cloudformation deploy \
    --stack-name "$stack" \
    --template-file "$tpl" \
    --capabilities CAPABILITY_NAMED_IAM \
    --no-fail-on-empty-changeset \
    --tags Project="$PROJECT" ManagedBy=CloudFormation \
    --parameter-overrides "${params[@]}" \
    || { show_failures "$stack"; die "stack ${stack} 部署失敗"; }
  ok "stack ${stack} 就緒"
  show_outputs "$stack"
}

# cfn_delete <stack>
# 刪除前先檢查：若有其他 stack 仍在引用這個 stack 的 export，直接停止並指出是誰。
cfn_delete() {
  local stack="$1" status exports e importers
  status="$(stack_status "$stack")"
  if [[ "$status" == NOT_FOUND ]]; then
    ok "stack ${stack} 不存在，略過"; return 0
  fi
  exports="$(aws cloudformation describe-stacks --stack-name "$stack" \
    --query 'Stacks[0].Outputs[?ExportName!=`null`].ExportName' --output text)"
  for e in $exports; do
    [[ "$e" == None ]] && continue
    # 沒有任何 stack 引用時，list-imports 會回傳錯誤，視為「無人引用」
    importers="$(aws cloudformation list-imports --export-name "$e" --query 'Imports' --output text 2>/dev/null || true)"
    if [[ -n "$importers" && "$importers" != None ]]; then
      die "無法刪除 ${stack}：export ${e} 仍被以下 stack 引用，請先拆除它們：$(tr '\t' ' ' <<<"$importers")"
    fi
  done
  log "刪除 stack ${stack}（狀態：${status}）"
  aws cloudformation delete-stack --stack-name "$stack"
  aws cloudformation wait stack-delete-complete --stack-name "$stack" \
    || { show_failures "$stack"; die "stack ${stack} 刪除失敗"; }
  ok "stack ${stack} 已刪除"
}

# confirm_destroy <說明> [--yes]
# 拆除前顯示帳號與 Region，並要求輸入專案名稱確認。傳入 --yes 或設定 ASSUME_YES=1 可略過。
confirm_destroy() {
  local what="$1" flag="${2:-}" account answer
  account="$(aws sts get-caller-identity --query Account --output text)"
  warn "即將拆除：${what}"
  echo "       帳號 : ${account}"
  echo "       Region: ${AWS_REGION}"
  echo "       專案 : ${PROJECT}"
  if [[ "$flag" == "--yes" || "${ASSUME_YES:-0}" == "1" ]]; then return 0; fi
  read -r -p "       輸入專案名稱「${PROJECT}」以確認：" answer
  [[ "$answer" == "$PROJECT" ]] || die "已取消"
}
