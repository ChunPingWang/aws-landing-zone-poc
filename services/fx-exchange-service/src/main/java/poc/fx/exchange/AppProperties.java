package poc.fx.exchange;

import java.math.BigDecimal;
import java.util.Map;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("app")
public record AppProperties(Map<String, BigDecimal> rates, Participants participants) {

    public record Participants(String twdAccountUrl, String fxPositionUrl, String fcyAccountUrl) {}
}
