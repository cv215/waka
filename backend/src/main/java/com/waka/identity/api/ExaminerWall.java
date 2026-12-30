package com.waka.identity.api;

import com.waka.controls.ExaminerAccountException;
import com.waka.controls.ExaminerAccounts;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Consumer;
import java.util.regex.Pattern;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

/**
 * Founder, 25 December 2026 (« Compte d'examen isolé »): what an examiner's account may ask of the server. Every signed-in
 * request passes here ({@code PersistentSessionService.keptApart}), so whatever is not on the list below is refused, and
 * so is anything added later: a ride, a booking, a voyage, a payment, a withdrawal, a driver file, a code, a report, the
 * administration. Reading its own account stays open; so do the account's own settings and the searches that write nothing.
 */
public final class ExaminerWall implements Consumer<UUID> {
    /** Method and path; everything else that is not a GET is closed. */
    private static final List<Pattern> OPEN = List.of(
            Pattern.compile("POST /api/v1/auth/sessions/[^/]+/revocations"),
            Pattern.compile("PATCH /api/v1/me"),
            Pattern.compile("PUT /api/v1/me/(nickname|device|connection-zone|notification-language|contact-number)"),
            Pattern.compile("POST /api/v1/me/(changes|push-devices|push-devices/forget|notification-preferences|welcome|referral-invitation|account-deletion-codes)"),
            Pattern.compile("POST /api/v1/me/account-deletion-codes/[^/]+/verifications"),
            // To his own phone only.
            Pattern.compile("POST /api/v1/me/activity-notifications/(opened|trial)"),
            Pattern.compile("POST /api/v1/places/(suggestions|locations)"),
            Pattern.compile("POST /api/v1/voyage-places/search"),
            Pattern.compile("POST /api/v1/voyage-times"),
            Pattern.compile("POST /api/v1/voyages/search"));

    private final ExaminerAccounts examiners;

    public ExaminerWall(ExaminerAccounts examiners) { this.examiners = Objects.requireNonNull(examiners); }

    @Override public void accept(UUID account) {
        if (!examiners.is(account)) return;
        // Without a request to look at, closed: a signed-in account only ever comes with one.
        if (!(RequestContextHolder.getRequestAttributes() instanceof ServletRequestAttributes asked)
                || !open(asked.getRequest().getMethod(), asked.getRequest().getRequestURI())) {
            throw new ExaminerAccountException();
        }
    }

    static boolean open(String method, String path) {
        // An address written another way (« %61dmin », « ;x ») is never one the app sends.
        if (path == null || path.startsWith("/api/v1/admin") || path.contains("%") || path.contains(";") || path.contains("//")) return false;
        if ("GET".equals(method)) return true;
        String asked = method + " " + path;
        return OPEN.stream().anyMatch(one -> one.matcher(asked).matches());
    }
}
