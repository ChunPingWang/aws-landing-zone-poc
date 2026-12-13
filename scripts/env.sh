#!/usr/bin/env bash
# =====================================================================
# 所有腳本共用的設定與 helper。
# 用法：source scripts/env.sh
# =====================================================================
set -euo pipefail

export PROJECT="${PROJECT:-lz-poc}"
export AWS_REGION="${AWS_REGION:-ap-east-2}"      # 台北
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT
export CFN_DIR="$REPO_ROOT/infra/cloudformation"

# Stack 名稱（與 infra/cloudformation 下的檔名同編號）
export STACK_NETWORK_APP="$PROJECT-10-network-app"
export STACK_NETWORK_DATA="$PROJECT-11-network-data"
export STACK_TGW="$PROJECT-12-transit-gateway"

C_RED='\033[0;31m'; C_GRN='\033[0;32m'; C_YLW='\033[1;33m'; C_BLU='\033[0;34m'; C_OFF='\033[0m'
log()  { echo -e "${C_BLU}[$(date +%H:%M:%S)]${C_OFF} $*"; }
ok()   { echo -e "${C_GRN}[OK]${C_OFF} $*"; }
warn() { echo -e "${C_YLW}[WARN]${C_OFF} $*"; }
die()  { echo -e "${C_RED}[ERROR]${C_OFF} $*" >&2; exit 1; }
