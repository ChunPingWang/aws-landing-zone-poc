package poc.fx.exchange;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.security.Principal;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;

import org.apache.camel.Exchange;
import org.apache.camel.ProducerTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** 對外的 API：送出換匯、查詢換匯結果。整個系統只有這個服務經由 ALB 對外。 */
@RestController
@RequestMapping("/api/v1/exchanges")
public class ExchangeController {

    public record ExchangeRequest(
            @NotBlank String twdAccountId,
            @NotBlank String fcyAccountId,
            @NotBlank String currency,
            @NotNull @Positive BigDecimal foreignAmount) {}

    private final ProducerTemplate camel;
    private final SagaLog sagaLog;
    private final AppProperties props;

    ExchangeController(ProducerTemplate camel, SagaLog sagaLog, AppProperties props) {
        this.camel = camel;
        this.sagaLog = sagaLog;
        this.props = props;
    }

    /**
     * 同步執行整個 Saga 後回覆：
     *   201 + status=COMPLETED    換匯成功
     *   422 + status=COMPENSATED  某一步失敗，已完成的步驟都已補償
     *   500 + status=COMPENSATION_FAILED  補償本身失敗，需要人工處理
     */
    @PostMapping
    public ResponseEntity<Map<String, Object>> exchange(@Valid @RequestBody ExchangeRequest req, Principal principal) {
        BigDecimal rate = props.rates().get(req.currency());
        if (rate == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "unsupported currency: " + req.currency());
        }
        UUID txId = UUID.randomUUID();
        BigDecimal twdAmount = req.foreignAmount().multiply(rate).setScale(2, RoundingMode.HALF_UP);
        sagaLog.start(txId, principal == null ? null : principal.getName(), req, rate, twdAmount);

        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("txId", txId.toString());
        payload.put("twdAccountId", req.twdAccountId());
        payload.put("fcyAccountId", req.fcyAccountId());
        payload.put("currency", req.currency());
        payload.put("foreignAmount", req.foreignAmount());
        payload.put("twdAmount", twdAmount);

        Exchange result = camel.request(FxExchangeSagaRoute.START, e -> {
            e.setProperty("txId", txId);
            e.setProperty("payload", payload);
        });
        if (result.getException() != null) {
            throw new IllegalStateException("saga " + txId + " ended unexpectedly", result.getException());
        }

        Map<String, Object> saga = sagaLog.find(txId);
        HttpStatus status = switch (String.valueOf(saga.get("status"))) {
            case "COMPLETED" -> HttpStatus.CREATED;
            case "COMPENSATED" -> HttpStatus.UNPROCESSABLE_ENTITY;
            default -> HttpStatus.INTERNAL_SERVER_ERROR;
        };
        return ResponseEntity.status(status).body(saga);
    }

    @GetMapping("/{txId}")
    public Map<String, Object> get(@PathVariable UUID txId) {
        Map<String, Object> saga = sagaLog.find(txId);
        if (saga == null) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND, "no such exchange: " + txId);
        }
        return saga;
    }
}
