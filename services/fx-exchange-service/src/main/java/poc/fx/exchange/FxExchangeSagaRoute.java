package poc.fx.exchange;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;

import org.apache.camel.Exchange;
import org.apache.camel.builder.RouteBuilder;
import org.apache.camel.http.base.HttpOperationFailedException;
import org.apache.camel.model.ProcessorDefinition;
import org.apache.camel.model.dataformat.JsonLibrary;
import org.springframework.stereotype.Component;

/**
 * 線上換匯的 Saga（Orchestration）。
 *
 *   步驟          服務                   動作             補償
 *   twd-debit     twd-account-service    臺幣帳戶扣款     回沖扣款
 *   fx-reserve    fx-position-service    扣外幣頭寸       釋放頭寸
 *   fcy-credit    fcy-account-service    外幣帳戶入帳     沖正
 *
 * 三步依序執行；任何一步失敗，就把「已經成功」的步驟依反向順序補償。
 * 失敗的那一步如果結果不明（逾時、連線中斷、5xx），對方可能其實已經執行，所以也一併補償；
 * 各服務的補償在「沒有東西可補償」時會直接回覆成功，多補償一次是安全的。
 *
 * Exchange property：
 *   txId            這筆換匯的唯一識別碼，也是各服務的 idempotency key
 *   payload         送給各服務的 JSON 內容（每個服務只取自己需要的欄位）
 *   completedSteps  需要補償的步驟名稱（已成功的，加上結果不明的），補償時反向走訪
 */
@Component
public class FxExchangeSagaRoute extends RouteBuilder {

    public static final String START = "direct:fx-exchange-saga";

    private final SagaLog sagaLog;
    private final AppProperties.Participants urls;

    FxExchangeSagaRoute(SagaLog sagaLog, AppProperties props) {
        this.sagaLog = sagaLog;
        this.urls = props.participants();
    }

    @Override
    public void configure() {
        // 不使用 Camel 預設的 error handler：例外直接往上丟，交給下面的 doTry / doCatch 處理
        errorHandler(noErrorHandler());

        from(START).routeId("fx-exchange-saga")
            .process(e -> e.setProperty("completedSteps", new ArrayList<String>()))
            .doTry()
                .to("direct:twd-debit")
                .to("direct:fx-reserve")
                .to("direct:fcy-credit")
                .process(e -> sagaLog.completed(txId(e)))
            .doCatch(Exception.class)
                .process(e -> {
                    String step = e.getProperty("step", String.class);
                    Exception cause = e.getProperty(Exchange.EXCEPTION_CAUGHT, Exception.class);
                    String error = describe(cause);
                    sagaLog.step(txId(e), step, "FAILED", error);
                    if (!rejected(cause)) {
                        completedSteps(e).add(step);
                    }
                    sagaLog.failed(txId(e), step, error);
                })
                .to("direct:compensate")
            .end();

        step("twd-debit", urls.twdAccountUrl() + "/internal/debits");
        step("fx-reserve", urls.fxPositionUrl() + "/internal/reservations");
        step("fcy-credit", urls.fcyAccountUrl() + "/internal/credits");

        from("direct:compensate").routeId("compensate")
            .process(e -> {
                List<String> reversed = new ArrayList<>(completedSteps(e));
                Collections.reverse(reversed);
                e.getMessage().setBody(reversed);
            })
            .split(body())                                  // 每個已成功的步驟各補償一次，依序執行
                .setProperty("step", body())
                .doTry()
                    .toD("direct:${exchangeProperty.step}-compensate")
                    .process(e -> sagaLog.step(txId(e), e.getProperty("step", String.class), "COMPENSATED", null))
                .doCatch(Exception.class)
                    // 補償失敗不中斷：繼續補償其餘步驟，最後整筆標成 COMPENSATION_FAILED
                    .process(e -> sagaLog.step(txId(e), e.getProperty("step", String.class), "COMPENSATION_FAILED",
                            describe(e.getProperty(Exchange.EXCEPTION_CAUGHT, Exception.class))))
                .end()
            .end()
            .process(e -> sagaLog.compensationFinished(txId(e)));
    }

    /** 定義一個步驟的兩條 route：direct:<name>（動作）與 direct:<name>-compensate（補償）。 */
    private void step(String name, String url) {
        postJson(from("direct:" + name).routeId(name)
                    .process(e -> {
                        e.setProperty("step", name);
                        sagaLog.step(txId(e), name, "STARTED", null);
                    }),
                url)
            .process(e -> {
                completedSteps(e).add(name);
                sagaLog.step(txId(e), name, "SUCCEEDED", null);
            });

        postJson(from("direct:" + name + "-compensate").routeId(name + "-compensate"), url + "/compensate");
    }

    /** 把 payload 以 JSON POST 到指定網址；回應不是 2xx 時 Camel 會丟出 HttpOperationFailedException。 */
    private ProcessorDefinition<?> postJson(ProcessorDefinition<?> route, String url) {
        return route
            .setBody(exchangeProperty("payload"))
            .marshal().json(JsonLibrary.Jackson)
            .removeHeaders("*")
            .setHeader(Exchange.HTTP_METHOD, constant("POST"))
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"))
            .to(url)
            .convertBodyTo(String.class);
    }

    private static UUID txId(Exchange e) {
        return e.getProperty("txId", UUID.class);
    }

    @SuppressWarnings("unchecked")
    private static List<String> completedSteps(Exchange e) {
        return e.getProperty("completedSteps", List.class);
    }

    /** 對方明確拒絕（HTTP 4xx）代表它沒有執行任何動作；其他錯誤都視為結果不明。 */
    private static boolean rejected(Exception ex) {
        return ex instanceof HttpOperationFailedException http && http.getStatusCode() >= 400 && http.getStatusCode() < 500;
    }

    private static String describe(Exception ex) {
        if (ex instanceof HttpOperationFailedException http) {
            return "HTTP " + http.getStatusCode() + " " + http.getResponseBody();
        }
        return String.valueOf(ex);
    }
}
