# CLAUDE.md — AWS Landing Zone PoC：EKS + 線上換匯 Saga

## 專案背景
- 作者：Rex（Application Architect / Consultant，台灣，服務銀行、製造、零售客戶）
- 本 repo 是 **AWS Landing Zone 教材／PoC**。**主角是 Landing Zone 的網路、安全與可觀測性**；
  微服務只是為了用到 EKS 等容器技術的載體，細節越少越好。
- 部署 Region：**台北 ap-east-2**
- 現行設計：`docs/landing-zone-fx-exchange-v3.md`
- 文件版本：
  - v1 `docs/fx-inward-saga.md` — 外匯匯入（long-running Saga），僅作進階參考，不實作
  - v2 `docs/landing-zone-fx-exchange-v2.md` — 單一 VPC 版，已被 v3 取代
  - v3 `docs/landing-zone-fx-exchange-v3.md` — 現行
- 參考 repo（Rex 自己的）：
  - Saga：https://github.com/ChunPingWang/saga-camel （`main` 分支，HTTP 同步）
  - AWS 部署：https://github.com/ChunPingWang/rbac-poc-on-aws-tutorial （編號式 CloudFormation stack + 腳本）

## 工作規則（重要）
- **不要主動修改既有文件／runbook**；只有 Rex 明確要求才改。他提問時，在對話中回答並直接告訴他要執行什麼指令。
- 準確優先於完整：無法查證的數字、法規條文、AWS 服務可用性，一律標註「待查證」。
- 文件以版本迭代（v1 → v2 …），不要一次性大改。
- 語言：繁體中文說明，技術名詞保留英文。英文寫作時用「foreign exchange (FX)」。

## 已定案的設計決策（v3）
1. **範例情境 = 線上換匯（臺幣買外幣）**，3 步全同步：臺幣扣款 → 鎖定匯率／扣頭寸 → 外幣入帳。
   外匯匯入（AML 人工覆核、Nostro 等待、客戶申報）太複雜，不在 PoC 範圍。
2. **Saga 採 Orchestration，用 Apache Camel**，以 `saga-camel` 為藍本改名：
   fx-exchange（orchestrator）、twd-account、fx-position、fcy-account。
3. 服務間 **HTTP 同步**；不使用 MSK／Outbox relay。Idempotency key = orchestrator 產生的 `txId`。
4. 技術棧：Java 21、Spring Boot 3.2、Apache Camel 4.x、Gradle。
5. **單帳號實作**；多帳號（Control Tower / Organizations）只在文件說明。
6. **IaC = CloudFormation + bash 腳本**，stack 與腳本同編號；deploy / verify / teardown 都寫成 script。
7. **兩個 VPC + Transit Gateway**：App VPC（public：ALB、NAT；private：EKS）與 Data VPC（RDS；沒有 IGW、沒有 NAT）。
   TGW 用每個 attachment 各自的 route table + 靜態路由。模擬地端的第三個 VPC 為延伸項目。
8. **入口 = WAF → public ALB → EKS**；只有 fx-exchange 對外。
9. **Cognito**：由服務本身驗證 JWT（Spring Security resource server），依 group 授權。
10. **東西向**：Security Group、NACL、TGW route table、EKS NetworkPolicy（VPC CNI）、DB 帳號隔離。
11. **可觀測性以 CloudWatch + X-Ray 為主**：CloudTrail、VPC / TGW Flow Logs、WAF / ALB / EKS / RDS logs；
    微服務 logs（Fluent Bit）、traces（OpenTelemetry → X-Ray）、metrics（Micrometer → CloudWatch）、dashboard、alarm。
    Prometheus 僅為備案。GuardDuty、Security Hub 本版不納入。
12. PoC 簡化：單一 RDS instance（每服務一個 database 與帳號）、EKS public endpoint 限來源 IP、無網域時用 HTTP 80。

## 待查證（Open Questions）
- ap-east-2 服務與功能可用性：清單見 v3 文件第 8 節（2026-12-13 查證）。部署前由 preflight 腳本實際檢查。
- 金管會雲端委外規範、資料落地限制（不影響 PoC 實作）

## 建議下一步（由 Rex 決定）
- [ ] `scripts/deploy/01-preflight`：檢查 ap-east-2 可用性
- [ ] CloudFormation：audit、network（App / Data VPC）、Transit Gateway
- [ ] CloudFormation：RDS、Cognito、ECR、EKS、WAF、observability
- [ ] Java 微服務（由 `saga-camel` 改寫）與 k8s manifests
- [ ] verify 腳本（v3 第 6 節的 13 項）
- [ ] teardown 腳本
