# CLAUDE.md — AWS Landing Zone 教材：銀行 EKS + 微服務 + Saga（外匯匯入）

## 專案背景
- 作者：Rex（Application Architect / Consultant，台灣，服務銀行、製造、零售客戶）
- 本 repo 是 **AWS Landing Zone 教材**，已有設計：
  - 兩個 VPC（public / private subnet，外部 App 與 DB 分層），WAF 在前
  - RDS PostgreSQL 做 OLTP；Redshift 做 OLAP（資料倉儲）
  - 混合雲：地端資料中心經 Direct Connect 接 Transit Gateway
  - 拆除（teardown）一律寫成 script
- 本次延伸：**銀行情境 — EKS + 微服務 + Saga Pattern，以「外匯匯入處理」為例**
- 詳細設計見 `docs/fx-inward-saga.md`

## 工作規則（重要）
- **不要主動修改既有文件／runbook**；只有 Rex 明確要求才改。他提問時，在對話中回答並直接告訴他要執行什麼指令。
- 準確優先於完整：無法查證的數字、法規條文、AWS 服務可用性，一律標註「待查證」。
- 文件以版本迭代（v1 → v2 …），不要一次性大改。
- 語言：繁體中文說明，技術名詞保留英文。英文寫作時用「foreign exchange (FX)」。

## 已定案的設計決策
1. **「ALM 檢核」不放在單筆交易流程**。ALM 是 portfolio 層級（流動性缺口、LCR、幣別部位），由財務部／ALCO 管。
   單筆流程改為「**頭寸通報 / 結售議價**」，ALM 以事件非同步餵入。
2. **同存行（Nostro）入帳確認** 是常見步驟，但屬 **等待條件**（比對 MT910 / camt.054 / 對帳單），非同步呼叫；
   對高信用往來行可在額度內「先解後收」（風險分級）。
3. **AML／制裁名單掃描** 是每筆必經的 gate，hit 需人工覆核 → long-running step。
4. **Saga 採 Orchestration**（人工步驟多、可能跨日）。候選：Temporal（EKS 上，可攜）vs AWS Step Functions（callback token）。
5. **Idempotency key = SWIFT gpi UETR**。
6. **入帳 = pivot transaction**：之後只能 forward retry；更正用沖正分錄，不做 rollback。
7. 央行交易日報（次營業日）走批次，不放進 Saga。
8. 服務間一致性：每個微服務 RDS PostgreSQL + **Transactional Outbox** → Amazon MSK。

## 待查證（Open Questions）
- 金管會對核心／外匯系統上雲的委外審查範圍與最新規範
- 資料能否放置境外 Region；台灣 Region 的服務可用性
- SWIFT 連線是否一律留地端（目前假設：SWIFT Alliance 留地端，經 MQ/API 介接雲上微服務）

## 建議下一步（由 Rex 決定）
- [ ] Landing Zone 帳號結構 IaC（Control Tower / Organizations）
- [ ] FX workload 帳號的 EKS cluster（Terraform 或 CDK — 待 Rex 選定）
- [ ] Saga orchestrator PoC（Temporal vs Step Functions 擇一）
- [ ] Outbox + MSK 範例服務
- [ ] teardown script
