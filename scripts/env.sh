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
export K8S_DIR="$REPO_ROOT/k8s"
export STATE_DIR="${STATE_DIR:-$HOME/.lz-poc}"    # 本機暫存（測試使用者的密碼），不會進 repo

# Stack 名稱（與 infra/cloudformation 下的檔名同編號）
export STACK_BOOTSTRAP="$PROJECT-00-bootstrap-iam"
export STACK_AUDIT="$PROJECT-05-audit"
export STACK_NETWORK_APP="$PROJECT-10-network-app"
export STACK_NETWORK_DATA="$PROJECT-11-network-data"
export STACK_TGW="$PROJECT-12-transit-gateway"
export STACK_DATA="$PROJECT-20-data"
export STACK_IDENTITY="$PROJECT-30-identity"
export STACK_REGISTRY="$PROJECT-40-registry"
export STACK_EKS="$PROJECT-50-eks"
export STACK_EDGE="$PROJECT-60-edge"
export STACK_OBSERVABILITY="$PROJECT-70-observability"

export EKS_CLUSTER="$PROJECT-eks"                 # 同時作為 kubeconfig 的 context 名稱
export K8S_NAMESPACE="fx"
export ALB_NAME="$PROJECT-alb"
export SERVICES="fx-exchange-service twd-account-service fx-position-service fcy-account-service"

C_RED='\033[0;31m'; C_GRN='\033[0;32m'; C_YLW='\033[1;33m'; C_BLU='\033[0;34m'; C_OFF='\033[0m'
log()  { echo -e "${C_BLU}[$(date +%H:%M:%S)]${C_OFF} $*"; }
ok()   { echo -e "${C_GRN}[OK]${C_OFF} $*"; }
warn() { echo -e "${C_YLW}[WARN]${C_OFF} $*"; }
die()  { echo -e "${C_RED}[ERROR]${C_OFF} $*" >&2; exit 1; }

# require_tools <指令...>：缺任何一個就停止
require_tools() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null || die "缺少必要工具：${c}"; done
}

# ---------------------------------------------------------------- CloudFormation helpers

# stack_status <stack>：回傳 stack 狀態；不存在時回傳 NOT_FOUND
stack_status() {
  aws cloudformation describe-stacks --stack-name "$1" \
    --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NOT_FOUND
}

# stack_output <stack> <OutputKey>
stack_output() {
  aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text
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

# cfn_exec_role_arn：00-bootstrap-iam 建立的 CloudFormation execution role；尚未部署時回傳空字串
cfn_exec_role_arn() {
  local arn
  arn="$(aws cloudformation list-exports \
    --query "Exports[?Name=='${PROJECT}-cfn-exec-role-arn'].Value" --output text 2>/dev/null || true)"
  [[ "$arn" == None ]] && arn=""
  echo "$arn"
}

# cfn_deploy <stack> <template-file> [Key=Value ...]
# 可重複執行：stack 不存在就建立，已存在就更新，沒有變更則直接結束。
# 若 00-bootstrap-iam 已部署，一律透過它的 execution role 建立資源。
# 設定 CFN_NO_ROLE=1 可強制以呼叫者自己的權限部署（只有 00 本身需要）。
cfn_deploy() {
  local stack="$1" tpl="$2"; shift 2
  local status; status="$(stack_status "$stack")"
  if [[ "$status" == ROLLBACK_COMPLETE ]]; then
    # 第一次建立就失敗的 stack 不含任何資源，也無法更新，只能刪掉重建
    warn "stack ${stack} 上次建立失敗（ROLLBACK_COMPLETE），先刪除再重建"
    aws cloudformation delete-stack --stack-name "$stack"
    aws cloudformation wait stack-delete-complete --stack-name "$stack"
  fi
  local role="" role_args=()
  [[ "${CFN_NO_ROLE:-0}" == "1" ]] || role="$(cfn_exec_role_arn)"
  if [[ -n "$role" ]]; then
    role_args=(--role-arn "$role")
    log "部署 stack ${stack}（${tpl##*/}）到 ${AWS_REGION}，透過 ${role##*/}"
  else
    log "部署 stack ${stack}（${tpl##*/}）到 ${AWS_REGION}，使用呼叫者自己的權限"
  fi
  local params=(ProjectName="$PROJECT" "$@")
  # ${arr[@]+...}：bash 3.2 在 set -u 下展開空陣列會報錯
  aws cloudformation deploy \
    --stack-name "$stack" \
    --template-file "$tpl" \
    ${role_args[@]+"${role_args[@]}"} \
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

# ---------------------------------------------------------------- EKS helpers

# use_cluster：把 cluster 寫入 kubeconfig（context 名稱 = cluster 名稱）。
# 之後的 kubectl / helm 一律明確指定這個 context，避免誤操作到其他 cluster。
use_cluster() {
  aws eks update-kubeconfig --name "$EKS_CLUSTER" --alias "$EKS_CLUSTER" >/dev/null
}

# kc：對本專案的 cluster 與 namespace 執行 kubectl
kc() { kubectl --context "$EKS_CLUSTER" --namespace "$K8S_NAMESPACE" "$@"; }

# image_tag：image 的 tag，預設為目前的 git commit；用 IMAGE_TAG 可以指定
image_tag() { echo "${IMAGE_TAG:-$(git -C "$REPO_ROOT" rev-parse --short HEAD)}"; }

# alb_url：對外入口的網址；Ingress 尚未取得位址時回傳空字串
alb_url() {
  local host
  host="$(kc get ingress fx-exchange -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  [[ -n "$host" ]] && echo "http://${host}"
  return 0
}

# remove_ingresses：刪除 cluster 內所有 Ingress，並等待它們建立的 ALB 消失。
# ALB 是 AWS Load Balancer Controller 建立的，不在任何 CloudFormation stack 內；
# 不先移除的話，WAF web ACL（仍關聯在 ALB 上）與 App VPC 都刪不掉。
remove_ingresses() {
  local vpc_id count i
  if [[ "$(stack_status "$STACK_EKS")" != NOT_FOUND ]] && command -v kubectl >/dev/null \
     && use_cluster 2>/dev/null && kubectl --context "$EKS_CLUSTER" get namespace >/dev/null 2>&1; then
    log "刪除 cluster 內所有 Ingress"
    kubectl --context "$EKS_CLUSTER" delete ingress --all --all-namespaces --wait --timeout=300s
  else
    warn "無法連到 cluster ${EKS_CLUSTER}，略過刪除 Ingress，直接檢查是否有殘留的 load balancer"
  fi
  [[ "$(stack_status "$STACK_NETWORK_APP")" == NOT_FOUND ]] && return 0
  vpc_id="$(stack_output "$STACK_NETWORK_APP" VpcId)"
  for i in $(seq 1 30); do
    count="$(aws elbv2 describe-load-balancers \
      --query "length(LoadBalancers[?VpcId=='${vpc_id}'])" --output text)"
    [[ "$count" == "0" ]] && { ok "App VPC 內沒有 load balancer"; return 0; }
    log "等待 ${count} 個 load balancer 刪除（${i}/30）"
    sleep 10
  done
  die "App VPC（${vpc_id}）內仍有 load balancer，請到 Console 的 EC2 → Load Balancers 手動刪除後再重跑"
}
