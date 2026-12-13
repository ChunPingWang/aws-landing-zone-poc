package poc.fx.fcyaccount;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Saga 第 3 步：外幣帳戶入帳，以及它的補償（沖正）。
 * 只給 fx-exchange-service 呼叫；沒有自己的身分驗證，靠 NetworkPolicy 限制來源。
 */
@RestController
@RequestMapping("/internal/credits")
public class CreditController {

    private static final Logger log = LoggerFactory.getLogger(CreditController.class);

    record Command(UUID txId, String fcyAccountId, String currency, BigDecimal foreignAmount) {}

    private final JdbcTemplate jdbc;

    CreditController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @PostMapping
    @Transactional
    public Map<String, Object> credit(@RequestBody Command cmd) {
        // 帳戶不存在或幣別不符時直接拒絕（示範第 3 步失敗、前兩步被補償）
        Integer matching = jdbc.queryForObject(
                "SELECT count(*) FROM account WHERE account_id = ? AND currency = ?",
                Integer.class, cmd.fcyAccountId(), cmd.currency());
        if (matching == null || matching == 0) {
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY,
                    "unknown account or currency mismatch: " + cmd.fcyAccountId() + " / " + cmd.currency());
        }
        int inserted = jdbc.update(
                "INSERT INTO credit (tx_id, account_id, amount, status) VALUES (?, ?, ?, 'APPLIED') ON CONFLICT (tx_id) DO NOTHING",
                cmd.txId(), cmd.fcyAccountId(), cmd.foreignAmount());
        if (inserted == 0) {
            log.info("txId={} credit already processed", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "ALREADY_PROCESSED");
        }
        jdbc.update("UPDATE account SET balance = balance + ? WHERE account_id = ?", cmd.foreignAmount(), cmd.fcyAccountId());
        log.info("txId={} credited {} {} to {}", cmd.txId(), cmd.foreignAmount(), cmd.currency(), cmd.fcyAccountId());
        return Map.of("txId", cmd.txId(), "result", "APPLIED");
    }

    @PostMapping("/compensate")
    @Transactional
    public Map<String, Object> compensate(@RequestBody Command cmd) {
        List<Map<String, Object>> rows = jdbc.queryForList(
                "UPDATE credit SET status = 'COMPENSATED' WHERE tx_id = ? AND status = 'APPLIED' RETURNING account_id, amount",
                cmd.txId());
        if (rows.isEmpty()) {
            log.info("txId={} nothing to compensate", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "NOTHING_TO_COMPENSATE");
        }
        Map<String, Object> row = rows.get(0);
        jdbc.update("UPDATE account SET balance = balance - ? WHERE account_id = ?", row.get("amount"), row.get("account_id"));
        log.info("txId={} reversed {} from {}", cmd.txId(), row.get("amount"), row.get("account_id"));
        return Map.of("txId", cmd.txId(), "result", "COMPENSATED");
    }
}
