# AWS Landing Zone 教材：銀行 EKS + 微服務 + Saga（外匯匯入）

以「外匯匯入處理（inward remittance）」為例，示範銀行如何在 AWS Landing Zone 上，
用 EKS + 微服務 + Saga Pattern（Orchestration）管理跨服務一致性。

> 本 repo 為教材用途，非正式環境參考實作。文件中標註「待查證」的法規與 AWS 服務可用性，引用前請回查原文。

## 目前進度

| 項目 | 狀態 |
|---|---|
| Saga 設計文件（v1） | ✅ [`docs/fx-inward-saga.md`](docs/fx-inward-saga.md) |
| Java sample code | 規劃中 |
| IaC（Landing Zone、Network、FX workload） | 規劃中 |
| 部署／驗證／拆除腳本 | 規劃中 |

## 目錄結構

標示「規劃中」的目錄尚未建立，會隨版本迭代加入。

```
.
├── docs/                  # 設計文件
│   └── fx-inward-saga.md
├── services/              # （規劃中）Java 微服務 sample code，multi-module
│   ├── common/            #   Transactional Outbox、UETR idempotency 共用元件
│   ├── swift-gateway/     #   收電文、UETR 去重（同步）
│   ├── aml-screening/     #   AML／制裁名單掃描（long-running）
│   ├── nostro-recon/      #   同存行入帳確認（等待條件 + timeout）
│   └── core-posting/      #   入帳（pivot transaction）
├── orchestrator/          # （規劃中）Saga workflow 定義
├── infra/                 # （規劃中）IaC
│   ├── landing-zone/      #   Organizations、SCP、帳號結構
│   ├── network/           #   VPC、Transit Gateway、WAF
│   └── fx-workload/       #   EKS、RDS PostgreSQL、Amazon MSK
├── k8s/                   # （規劃中）各服務的 Kubernetes manifests
└── scripts/               # （規劃中）
    ├── deploy/            #   依編號順序部署
    ├── verify/            #   與 deploy 相同編號，逐步驗證
    └── teardown/          #   反向順序拆除
```

## 設計重點

- **Saga 採 Orchestration**：人工步驟多、流程可能跨日。
- **Idempotency key = SWIFT gpi UETR**。
- **入帳是 pivot transaction**：之前可補償，之後只能 forward retry，更正用沖正分錄。
- **AML／制裁名單掃描** 是每筆必經的 gate，hit 轉人工覆核。
- **同存行（Nostro）入帳確認** 是等待條件，不是同步呼叫。
- **服務間一致性**：每個微服務 RDS PostgreSQL + Transactional Outbox → Amazon MSK。

完整步驟、狀態機與帳號對應見 [`docs/fx-inward-saga.md`](docs/fx-inward-saga.md)。

## 使用方式

部署、驗證、拆除腳本尚未提供。加入後的使用原則：

1. 帳號 ID、Region 等設定一律由環境變數提供，不寫死在腳本內。
2. `scripts/deploy/` 與 `scripts/verify/` 以相同編號對應，每部署一步即可驗證一步。
3. 練習結束後執行 `scripts/teardown/`，避免持續產生費用。

## 待決定

- Saga orchestrator：Temporal（on EKS）或 AWS Step Functions
- IaC 工具：Terraform 或 AWS CDK
- Java build 工具：Maven 或 Gradle
