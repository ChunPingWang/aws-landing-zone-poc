#!/usr/bin/env bash
# =====================================================================
# 12 - 部署 Transit Gateway，連接 App VPC 與 Data VPC
#
# 前置：10-network-app、11-network-data
#
# 可用環境變數調整：
#   ENABLE_TGW_FLOW_LOGS   true（預設）或 false（Region 不支援 TGW Flow Logs 時關閉）
#
# 費用：Transit Gateway 的每個 attachment 建立後即按時計費（本 stack 有 2 個）。
# 時間：建立 TGW 與 attachment 需要數分鐘。
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_stack "$STACK_NETWORK_APP"  "scripts/deploy/10-network-app.sh"
require_stack "$STACK_NETWORK_DATA" "scripts/deploy/11-network-data.sh"
warn "Transit Gateway attachment 建立後即開始計費；練習結束請執行 scripts/teardown/"
cfn_deploy "$STACK_TGW" "$CFN_DIR/12-transit-gateway.yaml" \
  EnableTgwFlowLogs="${ENABLE_TGW_FLOW_LOGS:-true}"
