CREATE TABLE IF NOT EXISTS account (
    account_id TEXT PRIMARY KEY,
    currency   TEXT           NOT NULL,
    balance    NUMERIC(18, 2) NOT NULL CHECK (balance >= 0)
);

CREATE TABLE IF NOT EXISTS credit (
    tx_id      UUID PRIMARY KEY,
    account_id TEXT           NOT NULL REFERENCES account,
    amount     NUMERIC(18, 2) NOT NULL,
    status     TEXT           NOT NULL,          -- APPLIED / COMPENSATED
    created_at TIMESTAMPTZ    NOT NULL DEFAULT now()
);
