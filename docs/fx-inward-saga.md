# 外匯匯入處理 Saga 設計（v1）

> 情境：銀行在 AWS Landing Zone 上，以 EKS + 微服務處理外匯匯入（inward remittance），
> 用 Saga Pattern 管理跨服務一致性。

## 1. 台灣實務可信度檢查

| 原始假設 | 實務常見度 | 修正 |
|---|---|---|
| 同存行檢核 | ✅ 常見 | 保留，但定義為「Nostro 入帳確認」的**等待條件**；可依往來行信用「先解後收」 |
| ALM 檢核 | ❌ 單筆不做 | 改為「頭寸通報 / 結售議價」；ALM 改成下游非同步事件消費者 |
| （原本漏掉）AML／名單掃描 | ✅ 每筆必經 | 新增，且是最主要的 long-running gate |
| （原本漏掉）客戶申報匯款性質（解款） | ✅ 常見 | 新增，人工步驟 |

法規依據（摘要，引用前請回查原文）：
- 中央銀行《銀行業辦理外匯業務作業規範》第四點：匯入匯款須依洗錢防制法辦理；匯款人／受款人資訊不足時，銀行須以風險為基礎決定執行、拒絕或暫停。
- 承作後**次營業日**須向央行外匯局報送交易日報。
- 國內銀行間匯款以 code-word 區分 DBU / OBU 帳戶；ISO 20022 後標示於 pacs.008 / pacs.009 的 Instruction For NextAgent 欄位（原 MT103/MT202 Tag72）。
- 實務上款項先進暫收帳戶，待 AML 審查與客戶申報後才解付。

## 2. Saga 步驟（Orchestration）

| # | Step | 服務 | 類型 | 補償 / 失敗處理 |
|---|---|---|---|---|
| 1 | 收電文（MT103 / pacs.008），UETR 去重 | swift-gateway | 同步 | 重複 UETR → 直接回傳既有狀態 |
| 2 | DBU / OBU 判別（code-word） | remittance-classifier | 同步 | 無法判別 → 轉人工 |
| 3 | AML／制裁名單掃描 | aml-screening | **long-running**（hit 轉人工） | 拒絕 → 退匯流程；釋放暫收 |
| 4 | 同存行入帳確認（MT910 / camt.054 / MT950 比對） | nostro-recon | **等待條件 + timeout** | 逾時 → 查詢電文（investigation）；不需補償 |
| 5 | 通知客戶、客戶申報匯款性質（解款） | customer-notify / declaration | **long-running**（人工） | 逾期未解 → 依規定退匯 |
| 6 | 結售議價／頭寸更新（若轉 TWD） | fx-dealing / position | 同步 | 取消議價、回沖頭寸 |
| 7 | **入帳（pivot）** | core-posting | 同步 | ⚠️ pivot 之後只能 forward retry；更正用沖正分錄 |
| 8 | 手續費、央行交易日報、ALM / DW 事件 | fee / cbc-report / alm-feed | 非同步事件 | retry only；日報走次營業日批次 |

### 教學重點
- **不是每一步都需要 compensating transaction**：查詢型／等待型步驟（4、ALM）沒有可補償的副作用。
- **Pivot transaction** 前：compensatable；pivot 後：retriable only。
- Long-running step 是選擇 Orchestration（而非 Choreography）的主因。
- 狀態機每次轉換寫 event log → 稽核可追溯。

### 狀態機（簡版）
```
RECEIVED → CLASSIFIED → AML_PENDING ─(hit)→ AML_MANUAL_REVIEW
                          │ pass                 │ reject → RETURNING → RETURNED
                          ▼                      │ pass
                     NOSTRO_PENDING ◄────────────┘
                          │ confirmed (or 先解後收 within limit)
                          ▼
                     DECLARATION_PENDING ─(timeout)→ RETURNING
                          │ declared
                          ▼
                     FX_SETTLEMENT (optional) → POSTED (pivot) → COMPLETED
```

## 3. AWS Landing Zone 對應

| 帳號（Control Tower / Organizations） | 內容 |
|---|---|
| Management | Organizations、SCP、Control Tower |
| Security | GuardDuty、Security Hub、IAM Identity Center 委派管理 |
| Log Archive | CloudTrail、VPC Flow Logs、**Saga event log 稽核副本** |
| Network | Transit Gateway、Direct Connect（回地端核心 + SWIFT Alliance）、Inspection VPC |
| Shared Services | ECR、CI/CD（GitOps：Argo CD）、內部 DNS |
| FX Workload – Prod / Non-Prod | EKS、RDS PostgreSQL（每服務一 DB + Outbox）、Amazon MSK |
| Data | Redshift（OLAP）、ALM / 報表資料來源 |

### 元件選型
- **Saga orchestrator**
  - Temporal（或 Camunda）on EKS：適合人工步驟、跨日流程、可攜性好
  - AWS Step Functions：callback token 處理人工覆核；但 orchestrator 不在 EKS 內、綁定 AWS
- **一致性**：Transactional Outbox（RDS PostgreSQL）→ Debezium / Outbox relay → MSK
- **Idempotency**：UETR 作為業務鍵；consumer 端去重表
- **SWIFT 連線**：假設留地端，經 MQ / API Gateway 跨 DX 介接（待查證）

## 4. 待查證
- 金管會雲端委外規範對核心／外匯系統的適用範圍
- 境外 Region 資料存放限制
- 台灣 Region 可用的 AWS 服務（EKS、MSK、Step Functions 等）
