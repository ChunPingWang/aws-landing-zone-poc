package poc.fx.position;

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
 * Saga 第 2 步：從銀行的外幣頭寸扣下要賣給客戶的數量，以及它的補償（釋放頭寸）。
 * 只給 fx-exchange-service 呼叫；沒有自己的身分驗證，靠 NetworkPolicy 限制來源。
 */
@RestController
@RequestMapping("/internal/reservations")
public class ReservationController {

    private static final Logger log = LoggerFactory.getLogger(ReservationController.class);

    record Command(UUID txId, String currency, BigDecimal foreignAmount) {}

    private final JdbcTemplate jdbc;

    ReservationController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @PostMapping
    @Transactional
    public Map<String, Object> reserve(@RequestBody Command cmd) {
        int inserted = jdbc.update(
                "INSERT INTO reservation (tx_id, currency, amount, status) VALUES (?, ?, ?, 'APPLIED') ON CONFLICT (tx_id) DO NOTHING",
                cmd.txId(), cmd.currency(), cmd.foreignAmount());
        if (inserted == 0) {
            log.info("txId={} reservation already processed", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "ALREADY_PROCESSED");
        }
        int updated = jdbc.update(
                "UPDATE position SET available = available - ? WHERE currency = ? AND available >= ?",
                cmd.foreignAmount(), cmd.currency(), cmd.foreignAmount());
        if (updated == 0) {
            throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY,
                    "insufficient position for " + cmd.currency());
        }
        log.info("txId={} reserved {} {}", cmd.txId(), cmd.foreignAmount(), cmd.currency());
        return Map.of("txId", cmd.txId(), "result", "APPLIED");
    }

    @PostMapping("/compensate")
    @Transactional
    public Map<String, Object> compensate(@RequestBody Command cmd) {
        List<Map<String, Object>> rows = jdbc.queryForList(
                "UPDATE reservation SET status = 'COMPENSATED' WHERE tx_id = ? AND status = 'APPLIED' RETURNING currency, amount",
                cmd.txId());
        if (rows.isEmpty()) {
            log.info("txId={} nothing to compensate", cmd.txId());
            return Map.of("txId", cmd.txId(), "result", "NOTHING_TO_COMPENSATE");
        }
        Map<String, Object> row = rows.get(0);
        jdbc.update("UPDATE position SET available = available + ? WHERE currency = ?", row.get("amount"), row.get("currency"));
        log.info("txId={} released {} {}", cmd.txId(), row.get("amount"), row.get("currency"));
        return Map.of("txId", cmd.txId(), "result", "COMPENSATED");
    }
}
