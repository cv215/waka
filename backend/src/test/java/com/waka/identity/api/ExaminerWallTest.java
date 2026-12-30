package com.waka.identity.api;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.ClassPathScanningCandidateComponentProvider;
import org.springframework.core.annotation.AnnotatedElementUtils;
import org.springframework.core.type.filter.AnnotationTypeFilter;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestMethod;
import org.springframework.web.bind.annotation.RestController;

import static org.junit.jupiter.api.Assertions.*;

/** Founder, 25 December 2026 (« Compte d'examen isolé »): every route of the server, one by one, seen by an examiner. */
class ExaminerWallTest {
    /** All that an examiner's account may send; a route added later is closed until it is written here and in the wall. */
    private static final Set<String> OPEN = Set.of(
            "POST /api/v1/auth/sessions/{sessionId}/revocations", "PATCH /api/v1/me", "PUT /api/v1/me/nickname", "PUT /api/v1/me/device",
            "PUT /api/v1/me/connection-zone", "PUT /api/v1/me/notification-language", "PUT /api/v1/me/contact-number", "POST /api/v1/me/changes", "POST /api/v1/me/push-devices",
            "POST /api/v1/me/push-devices/forget", "POST /api/v1/me/notification-preferences", "POST /api/v1/me/welcome", "POST /api/v1/me/referral-invitation",
            "POST /api/v1/me/account-deletion-codes", "POST /api/v1/me/account-deletion-codes/{codeId}/verifications",
            "POST /api/v1/me/activity-notifications/opened", "POST /api/v1/me/activity-notifications/trial",
            "POST /api/v1/places/suggestions", "POST /api/v1/places/locations", "POST /api/v1/voyage-places/search", "POST /api/v1/voyage-times",
            "POST /api/v1/voyages/search");

    @Test void aListReadWhileTheFounderChangesItIsNeverKept() {
        var paul = java.util.UUID.randomUUID();
        var written = new ArrayList<java.util.UUID>();
        var known = new com.waka.controls.ExaminerAccounts[1];
        var jdbc = new org.springframework.jdbc.core.JdbcTemplate() {
            @SuppressWarnings("unchecked")
            @Override public <T> List<T> query(String sql, org.springframework.jdbc.core.RowMapper<T> mapper, Object... args) {
                var seen = List.copyOf(written);
                // Switched on just after this reading looked at the table.
                if (written.isEmpty()) { written.add(paul); known[0].changed(); }
                return (List<T>) seen;
            }
        };
        known[0] = new com.waka.controls.ExaminerAccounts(jdbc, "gate", java.time.Clock.systemUTC());
        assertTrue(known[0].is(paul));
    }

    @Test void everythingThatIsNotOnTheListIsClosedAndTheListOnlyNamesRoutesThatExist() throws Exception {
        var scanner = new ClassPathScanningCandidateComponentProvider(false);
        scanner.addIncludeFilter(new AnnotationTypeFilter(RestController.class));
        List<String> writing = new ArrayList<>(), opened = new ArrayList<>();
        int read = 0;
        for (var candidate : scanner.findCandidateComponents("com.waka")) {
            for (var method : Class.forName(candidate.getBeanClassName()).getDeclaredMethods()) {
                RequestMapping mapping = AnnotatedElementUtils.findMergedAnnotation(method, RequestMapping.class);
                if (mapping == null) continue;
                for (String path : mapping.path()) for (RequestMethod verb : mapping.method()) {
                    String asked = path.replaceAll("\\{[^}]+}", "3f2a6b1c-8d4e-4f5a-9b7c-1d2e3f4a5b6c");
                    boolean open = ExaminerWall.open(verb.name(), asked);
                    if (path.startsWith("/api/v1/admin")) assertFalse(open, verb + " " + path);
                    else if (verb == RequestMethod.GET) { assertTrue(open, path); read++; }
                    else { writing.add(verb + " " + path); if (open) opened.add(verb + " " + path); }
                }
            }
        }
        assertTrue(read > 20 && writing.size() > 60, read + " / " + writing.size());
        assertEquals(new java.util.TreeSet<>(OPEN), new java.util.TreeSet<>(opened));
    }

    @Test void theRidesAndTheMoneyAreClosedUnderEverySpelling() {
        for (String path : List.of("/api/v1/searches", "/api/v1/payments", "/api/v1/withdrawals", "/api/v1/voyages", "/api/v1/subscription-purchases",
                "/api/v1/driver-applications", "/api/v1/me/offer-codes", "/api/v1/emergency-alerts", "/api/v1/payments/", "/api/v1/me/../payments",
                "/api/v1/voyages/search/../../payments", "//api/v1/payments")) {
            assertFalse(ExaminerWall.open("POST", path), path);
        }
        assertFalse(ExaminerWall.open("PUT", "/api/v1/driver/presence"));
        assertFalse(ExaminerWall.open("GET", "/api/v1/admin/me"));
        assertFalse(ExaminerWall.open("GET", null));
        for (String disguised : java.util.List.of("/api/v1/%61dmin/me", "/api/v1;x/admin/me", "/api/v1//admin/me")) assertFalse(ExaminerWall.open("GET", disguised), disguised);
    }
}
