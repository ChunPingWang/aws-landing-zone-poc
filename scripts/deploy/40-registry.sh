#!/usr/bin/env bash
# =====================================================================
# 40 - 部署 ECR repositories（每個微服務一個）
#
# 沒有前置 stack。
# =====================================================================
source "$(dirname "$0")/../env.sh"

cfn_deploy "$STACK_REGISTRY" "$CFN_DIR/40-registry.yaml"
