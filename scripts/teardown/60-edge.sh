#!/usr/bin/env bash
# =====================================================================
# 拆除 60 - AWS WAF web ACL
#
# web ACL 仍關聯在 ALB 上時無法刪除，所以會先刪除 cluster 內所有 Ingress（連同 ALB）。
# 用法：scripts/teardown/60-edge.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "WAF web ACL（${STACK_EDGE}），並刪除 cluster 內所有 Ingress 與 ALB" "${1:-}"
[[ "$(stack_status "$STACK_EDGE")" == NOT_FOUND ]] || remove_ingresses
cfn_delete "$STACK_EDGE"
