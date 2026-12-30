package com.waka.identity.api;

import com.waka.identity.admin.ProviderRatesAdmin;
import com.waka.identity.api.ExactBody.Type;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K108 (founder, 30 December 2026: « une alerte sur les frais saspay … et le mettre dans l'app pour recalculer au cas où »),
 * CONTROLS only, by the rules of {@link AdminControlsController}. {@code rates}: the short line of {@code ProviderRates}.
 * 409 PRICES_CHANGED when somebody answered meanwhile; 422 SETTING_OUT_OF_RANGE for rates that cannot be applied here.
 */
@RestController
public final class AdminProviderRatesController {
    private static final String PATH = "/api/v1/admin/controls/provider-rates";
    private final ObjectProvider<ProviderRatesAdmin> rates;
    public AdminProviderRatesController(ObjectProvider<ProviderRatesAdmin> rates) { this.rates = rates; }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ProviderRatesAdmin.RatesView> view(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return answer(request, (token, client, adminToken) -> rates().view(token, client, adminToken));
    }

    /** {@code {"rates"}}: what they would make of the withdrawals and of the rides, without applying them. */
    @PostMapping(path = PATH + "/preview", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ProviderRatesAdmin.Preview> preview(HttpServletRequest request) throws IOException {
        String asked = ExactBody.read(request, 256, Map.of("rates", Type.TEXT)).text("rates");
        return answer(request, (token, client, adminToken) -> rates().preview(token, client, adminToken, asked));
    }

    /** {@code {"from": the version looked at, "rates"}}: the next withdrawals follow at once. */
    @PutMapping(path = PATH, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ProviderRatesAdmin.RatesView> apply(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        ExactBody body = ExactBody.read(request, 256, Map.of("from", Type.TEXT, "rates", Type.TEXT));
        return answer(request, (token, client, adminToken) -> rates().apply(token, client, adminToken, key, body.text("from"), body.text("rates")));
    }

    /** {@code {"notice": the difference looked at}}: the rates stay as they are. */
    @PutMapping(path = PATH + "/kept", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ProviderRatesAdmin.RatesView> keep(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request), notice = LoginRequestReader.uuid(ExactBody.read(request, 256, Map.of("notice", Type.TEXT)).text("notice"));
        return answer(request, (token, client, adminToken) -> rates().keep(token, client, adminToken, key, notice));
    }

    private interface Asked<T> { T of(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> answer(HttpServletRequest request, Asked<T> asked) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> asked.of(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private ProviderRatesAdmin rates() {
        var service = rates.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
