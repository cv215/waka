package com.waka.identity.application;

import com.waka.identity.google.GoogleIdTokenVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionGrant;
import java.util.Objects;
import java.util.UUID;

/**
 * Sign-in with Google (founder, 3 December 2026): everyone may open Ouimoon with a Google account instead of a number.
 * A phone account may link its Google account; a Google account adds a number, proved by SMS, before any withdrawal.
 * Without Ouimoon's OAuth client ids, Google sign-in is simply unavailable (503) and phone sign-in works as before.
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

    /** @param verifier null when no OAuth client id is configured */
    public GoogleSignInService(GoogleIdTokenVerifier verifier, PersistentSessionService sessions, PersistentOtpService otp) {
        this.verifier = verifier;
        this.sessions = Objects.requireNonNull(sessions);
        this.otp = Objects.requireNonNull(otp);
    }

    public boolean available() { return verifier != null; }

    public SessionGrant signIn(String idToken, String client) {
        var identity = check(idToken);
        return sessions.openGoogle(identity.subject(), idToken, identity.expiresAt(), client);
    }

    public void linkGoogle(char[] token, String client, String idToken) {
        var identity = check(idToken);
        sessions.linkGoogle(token, client, identity.subject(), idToken, identity.expiresAt());
    }

    /** The code was requested with the ordinary sign-in challenge; it is checked again here, then used once. */
    public void linkPhone(char[] token, String client, UUID challenge, UUID verificationKey, String phoneNumber, char[] code) {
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
