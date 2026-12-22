package com.waka.identity.application;

import com.waka.identity.google.GoogleIdTokenVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionGrant;
import java.util.Objects;
import java.util.UUID;

/**
 * Sign-in with Google (founder, 3 December 2026): everyone may open Ouimoon with a Google account.
 * Since K41 (4 December 2026), a verified Google address opens the account of the same e-mail address, and a new
 * Google account keeps its address (to send codes). Without Ouimoon's OAuth client ids, Google sign-in answers 503.
 */
public final class GoogleSignInService {
    /** Google sign-in is not configured on this server, or Google's keys could not be read. */
    public static final class Unavailable extends RuntimeException {
        public Unavailable() { super("GOOGLE_SIGN_IN_UNAVAILABLE", null, false, false); }
    }
    /** The Google token is not a valid Ouimoon sign-in. */
    public static final class Refused extends RuntimeException {
        public Refused() { super("GOOGLE_SIGN_IN_REFUSED", null, false, false); }
    }

    private final GoogleIdTokenVerifier verifier;
    private final PersistentSessionService sessions;
    private final PersistentOtpService otp;
    private final EmailAccounts emails;

    /** @param verifier null when no OAuth client id is configured */
    public GoogleSignInService(GoogleIdTokenVerifier verifier, PersistentSessionService sessions, PersistentOtpService otp) {
        this(verifier, sessions, otp, null);
    }

    /** @param emails null keeps the K40 behaviour (the Google account only, no address kept) */
    public GoogleSignInService(GoogleIdTokenVerifier verifier, PersistentSessionService sessions, PersistentOtpService otp, EmailAccounts emails) {
        this.verifier = verifier;
        this.sessions = Objects.requireNonNull(sessions);
        this.otp = Objects.requireNonNull(otp);
        this.emails = emails;
    }

    public boolean available() { return verifier != null; }

    public SessionGrant signIn(String idToken, String client) {
        var identity = check(idToken);
        if (emails != null) return emails.openGoogle(identity.subject(), identity.verifiedEmail(), idToken, identity.expiresAt(), client);
        return sessions.openGoogle(identity.subject(), idToken, identity.expiresAt(), client);
    }

    /** @param password the one of the signed-in account, asked when it has one (EmailAccounts); null when none was given */
    public void linkGoogle(char[] token, String client, char[] password, String idToken) {
        var identity = check(idToken);
        if (emails != null) emails.linkGoogle(token, client, password, identity.subject(), idToken, identity.expiresAt());
        else sessions.linkGoogle(token, client, identity.subject(), idToken, identity.expiresAt());
    }

    /** K81: the new address of an account without a password; the Google account that opens it is the proof. */
    public UUID startAddressChange(char[] token, String client, String newEmail, String idToken, String network) {
        if (emails == null) throw new Unavailable();
        var identity = check(idToken);
        return emails.startAddressChange(token, client, newEmail, identity.subject(), idToken, identity.expiresAt(), network);
    }

    /** The code was requested with the ordinary sign-in challenge; it is checked again here, then used once. */
    public void linkPhone(char[] token, String client, UUID challenge, UUID verificationKey, String phoneNumber, char[] code) {
        // K41: the withdrawal number is now set with a code by e-mail (EmailAccounts), never by SMS.
        if (emails != null) throw new com.waka.identity.otp.OtpException(com.waka.identity.otp.OtpException.Code.SERVICE_UNAVAILABLE);
        String phone = CameroonMobilePhoneFormat.normalize(phoneNumber);
        var proof = otp.verifyBound(challenge, client, verificationKey, phone, code);
        sessions.linkPhone(token, client, proof, phone);
    }

    public PersistentSessionService.SignInMethods methods(char[] token, String client) { return sessions.signInMethods(token, client); }

    private GoogleIdTokenVerifier.Identity check(String idToken) {
        if (verifier == null) throw new Unavailable();
        try {
            return verifier.verify(idToken);
        } catch (GoogleIdTokenVerifier.Failure failure) {
            throw failure.code() == GoogleIdTokenVerifier.Failure.Code.UNAVAILABLE ? new Unavailable() : new Refused();
        }
    }

    @Override public String toString() { return "GoogleSignInService[REDACTED]"; }
}
