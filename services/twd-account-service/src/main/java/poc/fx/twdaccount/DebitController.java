package poc.fx.twdaccount;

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
 * Saga 第 1 步：臺幣帳戶扣款，以及它的補償（回沖）。
 * 只給 fx-exchange-service 呼叫；沒有自己的身分驗證，靠 NetworkPolicy 限制來源。
 */
@RestController
@RequestMapping("/internal/debits")
public class DebitController {

    private static final Logger log = LoggerFactory.getLogger(DebitController.class);

    record Command(UUID txId, String twdAccountId, BigDecimal twdAmount) {}

    private final JdbcTemplate jdbc;

    DebitController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @PostMapping
    @Transactional
    public Map<String, Object> debit(@RequestBody Command cmd) {
        // 先登記這筆 txId：已存在代表是重送，直接回覆，不再扣款
        int inserted = jdbc.update(
                "INSERT INTO debit (tx_id, account_id, amount, status) VALUES (?, ?, ?, 'APPLIED') ON CONFLICT (tx_id) DO NOTHING",
                cmd.txId(), cmd.twdAccountId(), cmd.twdAmount());
        if (inserted == 0) {
            log.info("txId={} debit already processed", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "ALREADY_PROCESSED");
        }
        int updated = jdbc.update(
                "UPDATE account SET balance = balance - ? WHERE account_id = ? AND balance >= ?",
                cmd.twdAmount(), cmd.twdAccountId(), cmd.twdAmount());
        if (updated == 0) {
            // 丟出例外讓 transaction rollback，上面登記的那一列也會一併取消
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY,
                    "insufficient balance or unknown account: " + cmd.twdAccountId());
        }
        log.info("txId={} debited {} TWD from {}", cmd.txId(), cmd.twdAmount(), cmd.twdAccountId());
        return Map.of("txId", cmd.txId(), "result", "APPLIED");
    }

    @PostMapping("/compensate")
    @Transactional
    public Map<String, Object> compensate(@RequestBody Command cmd) {
        // 只有狀態仍是 APPLIED 的扣款才回沖；找不到或已回沖過都視為成功（補償必須可重複執行）
        List<Map<String, Object>> rows = jdbc.queryForList(
                "UPDATE debit SET status = 'COMPENSATED' WHERE tx_id = ? AND status = 'APPLIED' RETURNING account_id, amount",
                cmd.txId());
        if (rows.isEmpty()) {
            log.info("txId={} nothing to compensate", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "NOTHING_TO_COMPENSATE");
        }
        Map<String, Object> row = rows.get(0);
        jdbc.update("UPDATE account SET balance = balance + ? WHERE account_id = ?", row.get("amount"), row.get("account_id"));
        log.info("txId={} refunded {} TWD to {}", cmd.txId(), row.get("amount"), row.get("account_id"));
        return Map.of("txId", cmd.txId(), "result", "COMPENSATED");
    }
}
