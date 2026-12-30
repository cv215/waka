package com.waka.identity.admission;

import com.waka.identity.admission.AdmissionReviewService.DocumentReview;
import com.waka.identity.admission.PersistentDriverApplicationService.RequirementStatus;
import java.util.Set;

/** What an attentive examiner sends: for an accepted identity document or licence, the date printed on it, here the driver's. */
public final class EndDates {
    private static final Set<String> READ = Set.of("IDENTITY", "DRIVING_LICENCE");
    private EndDates() { }
    public static boolean asked(String code) { return READ.contains(code); }
    public static DocumentReview judged(RequirementStatus piece, String result, String reason) {
        return new DocumentReview(piece.documentId(), null, result, reason,
                "acceptable".equals(result) && asked(piece.code()) ? new EndDate(piece.validUntil()) : null);
    }
    public static DocumentReview accepted(RequirementStatus piece) { return judged(piece, "acceptable", null); }
}
