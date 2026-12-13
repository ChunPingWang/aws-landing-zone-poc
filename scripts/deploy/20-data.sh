#!/usr/bin/env bash
# =====================================================================
# 20 - 部署 RDS PostgreSQL（位於 Data VPC）與各微服務的資料庫帳密 secret
#
# 前置：11-network-data
#
# 可用環境變數調整：
#   DB_ENGINE_MAJOR     PostgreSQL 主版本，預設 16
#   DB_INSTANCE_CLASS   預設 db.t4g.micro（可用的規格見 01-preflight 的輸出）
#   DB_MULTI_AZ         true 或 false（預設）
#
# 費用：RDS instance 建立後即按時計費。
# 時間：約 10 分鐘。
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_stack "$STACK_NETWORK_DATA" "scripts/deploy/11-network-data.sh"

MAJOR="${DB_ENGINE_MAJOR:-16}"
AVAILABLE="$(aws rds describe-db-engine-versions --engine postgres \
  --query 'DBEngineVersions[].EngineVersion' --output text | tr '\t' '\n' | cut -d. -f1 | sort -un | tr '\n' ' ')"
grep -qw "$MAJOR" <<<"$AVAILABLE" \
  || die "${AWS_REGION} 沒有 PostgreSQL ${MAJOR}。可用的主版本：${AVAILABLE}（用 DB_ENGINE_MAJOR 指定）"

warn "RDS instance 建立後即開始計費；練習結束請執行 scripts/teardown/"
cfn_deploy "$STACK_DATA" "$CFN_DIR/20-data.yaml" \
  DbEngineMajorVersion="$MAJOR" \
  DbInstanceClass="${DB_INSTANCE_CLASS:-db.t4g.micro}" \
  MultiAz="${DB_MULTI_AZ:-false}"
