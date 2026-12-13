INSERT INTO account (account_id, currency, balance) VALUES
    ('FCY-001', 'USD', 0.00),
    ('FCY-002', 'JPY', 0.00),
    ('FCY-003', 'EUR', 0.00)
ON CONFLICT (account_id) DO NOTHING;
