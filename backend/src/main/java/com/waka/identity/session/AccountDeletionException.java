package com.waka.identity.session;

/** Why an account cannot be deleted now; the person sees what to finish first. */
public final class AccountDeletionException extends RuntimeException {
    private final AccountDeletions.Blocker blocker;
    public AccountDeletionException(AccountDeletions.Blocker blocker) {
        super(blocker.name(), null, false, false);
        this.blocker = blocker;
    }
    public AccountDeletions.Blocker blocker() { return blocker; }
}
