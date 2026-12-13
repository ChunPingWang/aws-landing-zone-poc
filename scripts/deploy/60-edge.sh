#!/usr/bin/env bash
# =====================================================================
# 60 - 部署 AWS WAF web ACL 與其 log
#
# 沒有前置 stack。web ACL 之後由 Ingress 的 annotation 關聯到 ALB：
#   alb.ingress.kubernetes.io/wafv2-acl-arn: <本 stack 的 WebAclArn 輸出>
#
# 可用環境變數調整：
#   WAF_RATE_LIMIT   同一來源 IP 在 5 分鐘內允許的請求數，預設 300
# =====================================================================
source "$(dirname "$0")/../env.sh"

cfn_deploy "$STACK_EDGE" "$CFN_DIR/60-edge.yaml" \
  RateLimit="${WAF_RATE_LIMIT:-300}"
