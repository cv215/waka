package com.waka.identity.admin;

import com.waka.identity.admin.StaffPost.Level;
import org.junit.jupiter.api.Test;

import static com.waka.identity.admin.StaffPost.*;
import static org.junit.jupiter.api.Assertions.*;

/** K42: who may give which post, decided on the server only. */
class StaffPostTest {

    /**
     * Founder, 30 December 2026 (« donnes lui les acces deja »): the deputy has every access but the one that makes the founder.
     * Every other post keeps what it had: neither the founder's own pages nor what he gives person by person.
     */
    @Test void theDeputyHasEverythingButTheFoundersOwnRightAndNoOtherPostHasMore() {
        var personByPerson = java.util.EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.EMAIL_BUDGET, AdminFunction.CONNECTION_ZONES,
                AdminFunction.STATISTICS_RESET, AdminFunction.SUPPORT_MAIL, AdminFunction.CONTROLS, AdminFunction.LIVE_RIDES,
                AdminFunction.SETTINGS, AdminFunction.MAPS, AdminFunction.FOUNDER_NOTES, AdminFunction.DIRECTION);
        for (StaffPost post : values()) {
            for (Level level : Level.values()) {
                assertFalse(post.functions(level).contains(AdminFunction.HABILITATIONS), post + " " + level);
                if (post != SUPPLEANT) assertTrue(java.util.Collections.disjoint(post.functions(level), personByPerson), post + " " + level);
            }
        }
        assertEquals(java.util.EnumSet.complementOf(java.util.EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.PROSPECTION)), SUPPLEANT.functions(Level.CHEF));
        assertFalse(SUPPLEANT.accepts(Level.MEMBRE), "a single deputy level");
        assertTrue(SERVICE_CLIENT.functions(Level.CHEF).contains(AdminFunction.TEAM));
        assertFalse(SERVICE_CLIENT.functions(Level.MEMBRE).contains(AdminFunction.TEAM));
        assertFalse(DESIGNER.functions(Level.CHEF).contains(AdminFunction.ASSISTANCE), "no personal data for design");
    }

    /** Founder, 16 December 2026: « moi ou le chef des finance ou l'admin adjoint » accept a launch offer, nobody else. */
    @Test void onlyTheDeputyAndTheChiefOfFinancesAcceptTheOffersOfOthers() {
        for (StaffPost post : values()) {
            for (Level level : Level.values()) {
                if (!post.accepts(level)) continue; // the deputy has a single level
                boolean expected = level == Level.CHEF && (post == SUPPLEANT || post == FINANCES);
                assertEquals(expected, post.functions(level).contains(AdminFunction.PROMOTION_APPROVAL), post + " " + level);
            }
        }
        assertFalse(FINANCES.functions(Level.CHEF).contains(AdminFunction.PROMOTIONS), "the chief of finances accepts, he does not create");
    }

    @Test void deputyFinancesAndAuditAreGivenByTheSuperAdministratorOnly() {
        for (StaffPost actor : values()) {
            for (Level actorLevel : Level.values()) {
                for (StaffPost reserved : new StaffPost[] { SUPPLEANT, FINANCES, AUDITEUR }) {
                    for (Level level : Level.values()) {
                        assertFalse(mayManage(actor, actorLevel, reserved, level), actor + " " + actorLevel + " -> " + reserved);
                    }
                }
            }
        }
    }

    @Test void eachPostRecruitsOnlyBelowItself() {
        assertTrue(mayManage(SUPPLEANT, Level.CHEF, RH, Level.CHEF));
        assertTrue(mayManage(SUPPLEANT, Level.CHEF, MARKETING, Level.MEMBRE));

        assertTrue(mayManage(RH, Level.CHEF, RH, Level.MEMBRE));
        assertFalse(mayManage(RH, Level.CHEF, RH, Level.CHEF), "an HR chief never makes another HR chief");
        assertTrue(mayManage(RH, Level.CHEF, SERVICE_CLIENT, Level.CHEF));
        assertTrue(mayManage(RH, Level.MEMBRE, SERVICE_CLIENT, Level.MEMBRE));
        assertFalse(mayManage(RH, Level.MEMBRE, SERVICE_CLIENT, Level.CHEF), "an HR member gives member posts only");
        assertFalse(mayManage(RH, Level.MEMBRE, RH, Level.MEMBRE));

        assertTrue(mayManage(SERVICE_CLIENT, Level.CHEF, SERVICE_CLIENT, Level.MEMBRE));
        assertFalse(mayManage(SERVICE_CLIENT, Level.CHEF, SERVICE_CLIENT, Level.CHEF));
        assertFalse(mayManage(SERVICE_CLIENT, Level.CHEF, EXAMINATEUR, Level.MEMBRE), "a chief recruits in their own service only");
        assertFalse(mayManage(SERVICE_CLIENT, Level.MEMBRE, SERVICE_CLIENT, Level.MEMBRE), "a member recruits nobody");
        assertFalse(mayManage(null, null, MARKETING, Level.MEMBRE));
        assertFalse(mayManage(SUPPLEANT, Level.CHEF, SUPPLEANT, Level.MEMBRE));
    }

    /** Founder, 5 December 2026 (« Vous, puis le chef examinateur »): the super administrator is checked before this. */
    @Test void examinersAreAppointedByTheSuperAdministratorThenByTheChiefExaminerOnly() {
        for (StaffPost actor : values()) {
            for (Level actorLevel : Level.values()) {
                assertFalse(mayManage(actor, actorLevel, EXAMINATEUR, Level.CHEF), actor + " " + actorLevel + " -> chief examiner");
                boolean chiefExaminer = actor == EXAMINATEUR && actorLevel == Level.CHEF;
                assertEquals(chiefExaminer, mayManage(actor, actorLevel, EXAMINATEUR, Level.MEMBRE), actor + " " + actorLevel + " -> examiner");
            }
        }
        assertFalse(mayManage(RH, Level.CHEF, EXAMINATEUR, Level.MEMBRE), "not human resources");
        assertFalse(mayManage(RH, Level.MEMBRE, EXAMINATEUR, Level.MEMBRE));
        assertFalse(mayManage(SUPPLEANT, Level.CHEF, EXAMINATEUR, Level.MEMBRE), "not the deputy");
        assertFalse(mayManage(EXAMINATEUR, Level.MEMBRE, EXAMINATEUR, Level.MEMBRE), "an examiner member appoints nobody");
        assertFalse(mayManage(EXAMINATEUR, Level.CHEF, SERVICE_CLIENT, Level.MEMBRE), "a chief examiner stays in his service");
    }

    /** K119 (founder, 1 January 2027): a prospector sees his own people and nothing else, and only two people name one. */
    @Test void aProspectorHasHisOwnPageOnlyAndIsNamedByTheFounderOrTheDeputy() {
        assertEquals(java.util.Set.of(AdminFunction.PROSPECTION), PROSPECTEUR.functions(Level.MEMBRE));
        assertFalse(PROSPECTEUR.accepts(Level.CHEF), "no chief of the prospectors");
        for (StaffPost post : values()) {
            assertEquals(post == PROSPECTEUR, post.possible().contains(AdminFunction.PROSPECTION), post + " never opens somebody else's page");
            assertFalse(post.possible().contains(AdminFunction.HABILITATIONS), post + " never gives the founder's role");
            for (Level level : Level.values()) {
                assertEquals(post == SUPPLEANT, mayManage(post, level, PROSPECTEUR, Level.MEMBRE), post + " " + level);
                assertFalse(mayManage(PROSPECTEUR, Level.MEMBRE, post, level), "a prospector recruits nobody");
            }
        }
        String text = AdminTeam.invitationText(PROSPECTEUR, Level.MEMBRE);
        assertFalse(text.contains("http"));
        assertTrue(text.contains("admin.ouimoon.com") && text.contains("Mes inscrits") && text.contains("code de parrainage"));
    }

    @Test void theInvitationEmailHasNoLinkAndNamesThePost() {
        String text = AdminTeam.invitationText(SERVICE_CLIENT, Level.CHEF);
        assertFalse(text.contains("http"), "no link in an e-mail: links are what phishing copies");
        assertTrue(text.contains("Service client, responsable"));
        assertTrue(text.contains("admin.ouimoon.com"));
        assertTrue(text.length() < 4000);
    }
}
