package poc.fx.exchange;

import java.math.BigDecimal;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** Saga 的 transaction log：每一次狀態轉換都寫進資料庫，同時輸出一行帶 txId 的 log。 */
@Repository
public class SagaLog {

    private static final Logger log = LoggerFactory.getLogger(SagaLog.class);

    private final JdbcTemplate jdbc;

    SagaLog(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public void start(UUID txId, String requestedBy, ExchangeController.ExchangeRequest req, BigDecimal rate, BigDecimal twdAmount) {
        jdbc.update("""
                INSERT INTO saga (tx_id, requested_by, twd_account_id, fcy_account_id, currency, foreign_amount, rate, twd_amount, status)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'STARTED')""",
                txId, requestedBy, req.twdAccountId(), req.fcyAccountId(), req.currency(), req.foreignAmount(), rate, twdAmount);
        log.info("txId={} saga STARTED by={} buy {} {} for {} TWD", txId, requestedBy, req.foreignAmount(), req.currency(), twdAmount);
    }

    public void step(UUID txId, String step, String event, String detail) {
        jdbc.update("INSERT INTO saga_step_log (tx_id, step, event, detail) VALUES (?, ?, ?, ?)", txId, step, event, detail);
        log.info("txId={} step={} event={} {}", txId, step, event, detail == null ? "" : detail);
    }

    public void completed(UUID txId) {
        status(txId, "COMPLETED");
    }

    public void failed(UUID txId, String failedStep, String error) {
        jdbc.update("UPDATE saga SET status = 'COMPENSATING', failed_step = ?, error = ?, updated_at = now() WHERE tx_id = ?",
                failedStep, error, txId);
        log.warn("txId={} saga COMPENSATING failedStep={} error={}", txId, failedStep, error);
    }

    /** 所有補償都成功才算 COMPENSATED；只要有一個失敗就標成 COMPENSATION_FAILED，需要人工處理。 */
    public void compensationFinished(UUID txId) {
        Integer failures = jdbc.queryForObject(
                "SELECT count(*) FROM saga_step_log WHERE tx_id = ? AND event = 'COMPENSATION_FAILED'", Integer.class, txId);
        status(txId, failures != null && failures > 0 ? "COMPENSATION_FAILED" : "COMPENSATED");
    }

    private void status(UUID txId, String status) {
        jdbc.update("UPDATE saga SET status = ?, updated_at = now() WHERE tx_id = ?", status, txId);
        log.info("txId={} saga {}", txId, status);
    }

    /** 回傳一筆換匯的目前狀態與完整步驟軌跡；找不到時回傳 null。 */
    public Map<String, Object> find(UUID txId) {
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT tx_id::text AS "txId", status, requested_by AS "requestedBy",
                       twd_account_id AS "twdAccountId", fcy_account_id AS "fcyAccountId", currency,
                       foreign_amount AS "foreignAmount", rate, twd_amount AS "twdAmount",
                       failed_step AS "failedStep", error
                FROM saga WHERE tx_id = ?""", txId);
        if (rows.isEmpty()) {
            return null;
        }
        Map<String, Object> saga = new LinkedHashMap<>(rows.get(0));
        saga.put("steps", jdbc.queryForList(
                "SELECT step, event, detail, at::text AS at FROM saga_step_log WHERE tx_id = ? ORDER BY id", txId));
        return saga;
    }
}
