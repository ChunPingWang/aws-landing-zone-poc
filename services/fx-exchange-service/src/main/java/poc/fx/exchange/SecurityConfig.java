package poc.fx.exchange;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationConverter;
import org.springframework.security.oauth2.server.resource.authentication.JwtGrantedAuthoritiesConverter;
import org.springframework.security.web.SecurityFilterChain;

/**
 * 驗證 Amazon Cognito 簽發的 JWT，並依使用者所屬的 Cognito group 授權。
 *
 *   POST /api/v1/exchanges        需要 FX_CUSTOMER
 *   GET  /api/v1/exchanges/{txId} 需要 FX_CUSTOMER 或 FX_VIEWER
 *   沒有 token → 401；有 token 但 group 不符 → 403
 */
@Configuration
public class SecurityConfig {

    @Bean
    SecurityFilterChain filterChain(HttpSecurity http,
                                    @Value("${app.security.jwt-enabled}") boolean jwtEnabled) throws Exception {
        http.csrf(csrf -> csrf.disable())
            .sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS));

        if (!jwtEnabled) {          // 僅供本機測試
            http.authorizeHttpRequests(a -> a.anyRequest().permitAll());
            return http.build();
        }

        http.authorizeHttpRequests(a -> a
                .requestMatchers("/actuator/health/**").permitAll()     // 給 ALB 與 kubelet 的健康檢查
                .requestMatchers(HttpMethod.POST, "/api/v1/exchanges").hasRole("FX_CUSTOMER")
                .requestMatchers(HttpMethod.GET, "/api/v1/exchanges/*").hasAnyRole("FX_CUSTOMER", "FX_VIEWER")
                .anyRequest().denyAll())
            .oauth2ResourceServer(o -> o.jwt(jwt -> jwt.jwtAuthenticationConverter(cognitoGroupsConverter())));
        return http.build();
    }

    /** Cognito 把使用者的 group 放在 cognito:groups claim；轉成 ROLE_<group>。 */
    private JwtAuthenticationConverter cognitoGroupsConverter() {
        JwtGrantedAuthoritiesConverter groups = new JwtGrantedAuthoritiesConverter();
        groups.setAuthoritiesClaimName("cognito:groups");
        groups.setAuthorityPrefix("ROLE_");
        JwtAuthenticationConverter converter = new JwtAuthenticationConverter();
        converter.setJwtGrantedAuthoritiesConverter(groups);
        return converter;
    }
}
