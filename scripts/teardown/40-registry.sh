#!/usr/bin/env bash
# =====================================================================
# 拆除 40 - ECR repositories（連同裡面所有 image）
#
# 用法：scripts/teardown/40-registry.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "ECR repositories 與所有 image（${STACK_REGISTRY}）" "${1:-}"
cfn_delete "$STACK_REGISTRY"
