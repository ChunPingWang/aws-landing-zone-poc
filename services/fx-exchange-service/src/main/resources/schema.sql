-- 每筆換匯一列：目前狀態
CREATE TABLE IF NOT EXISTS saga (
    tx_id          UUID PRIMARY KEY,
    requested_by   TEXT,
    twd_account_id TEXT           NOT NULL,
    fcy_account_id TEXT           NOT NULL,
    currency       TEXT           NOT NULL,
    foreign_amount NUMERIC(18, 2) NOT NULL,
    rate           NUMERIC(18, 6) NOT NULL,
    twd_amount     NUMERIC(18, 2) NOT NULL,
    status         TEXT           NOT NULL,      -- STARTED / COMPLETED / COMPENSATING / COMPENSATED / COMPENSATION_FAILED
    failed_step    TEXT,
    error          TEXT,
    created_at     TIMESTAMPTZ    NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ    NOT NULL DEFAULT now()
);

-- 每個步驟的每次狀態轉換一列：只新增、不修改，作為稽核軌跡
CREATE TABLE IF NOT EXISTS saga_step_log (
    id     BIGSERIAL PRIMARY KEY,
    tx_id  UUID        NOT NULL REFERENCES saga,
    step   TEXT        NOT NULL,
    event  TEXT        NOT NULL,                 -- STARTED / SUCCEEDED / FAILED / COMPENSATED / COMPENSATION_FAILED
    detail TEXT,
    at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
