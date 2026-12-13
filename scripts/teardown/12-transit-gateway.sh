#!/usr/bin/env bash
# =====================================================================
# 拆除 12 - Transit Gateway（含 attachment、route table、VPC 端路由、TGW Flow Logs）
#
# 拆除順序與部署相反：12 → 11 → 10。
# 用法：scripts/teardown/12-transit-gateway.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "Transit Gateway（${STACK_TGW}）" "${1:-}"
cfn_delete "$STACK_TGW"
