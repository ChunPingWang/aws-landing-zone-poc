#!/usr/bin/env bash
# =====================================================================
# 拆除 50 - EKS cluster、node group、AWS Load Balancer Controller
#
# 會先刪除所有 Ingress 並確認 ALB 已消失，否則之後 App VPC 會刪不掉。
# 前置：70-observability 必須已拆除（它引用了這個 stack 的 export）。
# 用法：scripts/teardown/50-eks.sh [--yes]
# 時間：約 10–15 分鐘。
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "EKS cluster（${STACK_EKS}），包含其上所有工作負載" "${1:-}"
if [[ "$(stack_status "$STACK_EKS")" != NOT_FOUND ]]; then
  remove_ingresses
  if command -v helm >/dev/null && kubectl --context "$EKS_CLUSTER" get namespace >/dev/null 2>&1; then
    helm --kube-context "$EKS_CLUSTER" uninstall aws-load-balancer-controller --namespace kube-system 2>/dev/null \
      && log "已移除 AWS Load Balancer Controller" || true
  fi
fi
cfn_delete "$STACK_EKS"
