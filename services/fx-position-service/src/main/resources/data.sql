INSERT INTO position (currency, available) VALUES
    ('USD', 100000.00),
    ('JPY', 10000000.00),
    ('EUR', 1000.00)             -- 刻意放很少，用來示範第 2 步失敗
ON CONFLICT (currency) DO NOTHING;
