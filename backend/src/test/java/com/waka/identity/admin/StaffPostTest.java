package com.waka.identity.admin;

import com.waka.identity.admin.StaffPost.Level;
import org.junit.jupiter.api.Test;

import static com.waka.identity.admin.StaffPost.*;
import static org.junit.jupiter.api.Assertions.*;

/** K42: who may give which post, decided on the server only. */
class StaffPostTest {

    @Test void noPostEverGivesTheSuperAdministratorFunctionAndTheDeputyHasNoMoney() {
        for (StaffPost post : values()) {
            for (Level level : Level.values()) {
                assertFalse(post.functions(level).contains(AdminFunction.HABILITATIONS), post + " " + level);
                // Founder, 13 December 2026: the reset of the statistics is entrusted by him only, member by member.
                assertFalse(post.functions(level).contains(AdminFunction.STATISTICS_RESET), post + " " + level);
            }
        }
        assertFalse(SUPPLEANT.functions(Level.CHEF).contains(AdminFunction.FINANCE), "founder, 4 December 2026: no money by default");
        assertTrue(SUPPLEANT.functions(Level.CHEF).containsAll(java.util.EnumSet.of(AdminFunction.ADMISSION, AdminFunction.ASSISTANCE,
                AdminFunction.PRIVACY, AdminFunction.AUDIT, AdminFunction.TEAM)));
        assertFalse(SUPPLEANT.accepts(Level.MEMBRE), "a single deputy level");
        assertTrue(SERVICE_CLIENT.functions(Level.CHEF).contains(AdminFunction.TEAM));
        assertFalse(SERVICE_CLIENT.functions(Level.MEMBRE).contains(AdminFunction.TEAM));
        assertFalse(DESIGNER.functions(Level.CHEF).contains(AdminFunction.ASSISTANCE), "no personal data for design");
    }

    /** Founder, 16 December 2026: « moi ou le chef des finance ou l'admin adjoint » accept a launch offer, nobody else. */
    @Test void onlyTheDeputyAndTheChiefOfFinancesAcceptTheOffersOfOthers() {
        for (StaffPost post : values()) {
            for (Level level : Level.values()) {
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

    @Test void theInvitationEmailHasNoLinkAndNamesThePost() {
        String text = AdminTeam.invitationText(SERVICE_CLIENT, Level.CHEF);
        assertFalse(text.contains("http"), "no link in an e-mail: links are what phishing copies");
        assertTrue(text.contains("Service client, responsable"));
        assertTrue(text.contains("admin.ouimoon.com"));
        assertTrue(text.length() < 4000);
    }
}
