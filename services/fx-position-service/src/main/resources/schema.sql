-- 銀行自己持有、可以賣給客戶的外幣數量
CREATE TABLE IF NOT EXISTS position (
    currency  TEXT PRIMARY KEY,
    available NUMERIC(18, 2) NOT NULL CHECK (available >= 0)
);

CREATE TABLE IF NOT EXISTS reservation (
    tx_id      UUID PRIMARY KEY,
    currency   TEXT           NOT NULL REFERENCES position,
    amount     NUMERIC(18, 2) NOT NULL,
    status     TEXT           NOT NULL,          -- APPLIED / COMPENSATED
    created_at TIMESTAMPTZ    NOT NULL DEFAULT now()
);
