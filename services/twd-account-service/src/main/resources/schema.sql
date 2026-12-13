CREATE TABLE IF NOT EXISTS account (
    account_id TEXT PRIMARY KEY,
    balance    NUMERIC(18, 2) NOT NULL CHECK (balance >= 0)
);

-- 每筆扣款以 tx_id 為主鍵：同一個 txId 重送不會重複扣款（idempotency）
CREATE TABLE IF NOT EXISTS debit (
    tx_id      UUID PRIMARY KEY,
    account_id TEXT           NOT NULL REFERENCES account,
    amount     NUMERIC(18, 2) NOT NULL,
    status     TEXT           NOT NULL,          -- APPLIED / COMPENSATED
    created_at TIMESTAMPTZ    NOT NULL DEFAULT now()
);
