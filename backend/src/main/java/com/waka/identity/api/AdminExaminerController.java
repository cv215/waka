package com.waka.identity.api;

import com.waka.identity.admin.ExaminerSwitch;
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
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** K96: the founder's switch « Compte d'examen » on the sheet of an account. 409 EXAMINER_NOT_POSSIBLE says why in the view. */
@RestController
public final class AdminExaminerController {
    private static final String PATH = "/api/v1/admin/accounts/{accountId}/examiner";
    private final ObjectProvider<ExaminerSwitch> services;
    public AdminExaminerController(ObjectProvider<ExaminerSwitch> services) { this.services = services; }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ExaminerSwitch.ExaminerView> view(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        MeRequestReader.emptyGet(request);
        return answer(id, request, null);
    }

    /** {@code {"examiner": true | false}}: asking twice for the same thing changes nothing more. */
    @PutMapping(path = PATH, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ExaminerSwitch.ExaminerView> change(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        return answer(id, request, ExactBody.read(request, 256, Map.of("examiner", Type.BOOLEAN)).flag("examiner"));
    }

    private ResponseEntity<ExaminerSwitch.ExaminerView> answer(UUID id, HttpServletRequest request, Boolean on) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            ExaminerSwitch service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> on == null
                    ? service.view(token, client, adminToken, id) : service.change(token, client, adminToken, id, on)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
}
