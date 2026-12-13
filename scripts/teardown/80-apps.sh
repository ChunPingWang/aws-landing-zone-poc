#!/usr/bin/env bash
# =====================================================================
# 拆除 80 - EKS 上的微服務、NetworkPolicy、Ingress（連同 ALB）
#
# 資料庫裡的資料不會刪除（要到 teardown/20-data.sh 才會）。
# 用法：scripts/teardown/80-apps.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "EKS 上的微服務、Ingress 與 ALB（namespace ${K8S_NAMESPACE}）" "${1:-}"
if [[ "$(stack_status "$STACK_EKS")" == NOT_FOUND ]]; then
  ok "EKS cluster 不存在，略過"; exit 0
fi
remove_ingresses
if kubectl --context "$EKS_CLUSTER" get namespace "$K8S_NAMESPACE" >/dev/null 2>&1; then
  kubectl --context "$EKS_CLUSTER" delete namespace "$K8S_NAMESPACE" --wait --timeout=300s
  ok "namespace ${K8S_NAMESPACE} 已刪除"
else
  ok "namespace ${K8S_NAMESPACE} 不存在，略過"
fi
