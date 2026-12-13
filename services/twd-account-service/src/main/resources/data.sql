INSERT INTO account (account_id, balance) VALUES
    ('TWD-001', 1000000.00),
    ('TWD-002', 500.00)          -- 餘額很少，用來示範第 1 步失敗
ON CONFLICT (account_id) DO NOTHING;
