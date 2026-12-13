#!/usr/bin/env bash
# =====================================================================
# 00 - 部署 CloudFormation execution role
#
# 之後所有 stack 都透過這個 role 建立資源。這個 stack 本身用呼叫者自己的權限部署，
# 所以執行者需要有建立 IAM role 的權限。
# =====================================================================
source "$(dirname "$0")/../env.sh"

CFN_NO_ROLE=1 cfn_deploy "$STACK_BOOTSTRAP" "$CFN_DIR/00-bootstrap-iam.yaml"
