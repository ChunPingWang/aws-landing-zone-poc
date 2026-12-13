#!/usr/bin/env bash
# =====================================================================
# 75 - 建置四個微服務的 container image 並推送到 ECR
#
# 前置：40-registry
# 需要：docker（需已啟動）
#
# 可用環境變數調整：
#   IMAGE_TAG        預設為目前的 git commit（短碼）
#   IMAGE_PLATFORM   預設 linux/amd64（對應 x86 的 node）；Graviton node 請用 linux/arm64
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_tools docker
docker info >/dev/null 2>&1 || die "Docker 尚未啟動"
require_stack "$STACK_REGISTRY" "scripts/deploy/40-registry.sh"

REGISTRY="$(stack_output "$STACK_REGISTRY" RegistryUri)"
TAG="$(image_tag)"
PLATFORM="${IMAGE_PLATFORM:-linux/amd64}"

log "登入 ECR ${REGISTRY%%/*}"
aws ecr get-login-password | docker login --username AWS --password-stdin "${REGISTRY%%/*}" >/dev/null

for svc in $SERVICES; do
  log "建置並推送 ${svc}:${TAG}（${PLATFORM}）"
  # --provenance=false：只產生單一 image manifest，ECR 的掃描結果比較好讀
  docker buildx build "$REPO_ROOT/services" \
    --platform "$PLATFORM" \
    --build-arg SERVICE="$svc" \
    --tag "${REGISTRY}/${svc}:${TAG}" \
    --provenance=false \
    --push
done
ok "四個 image 已推送，tag：${TAG}"
