package com.waka.identity.files;

import java.util.UUID;

/**
 * Founder, 13 December 2026: the attachments received on assistance@ouimoon.com (images and PDF only), kept encrypted in
 * their own private folder, with keys of their own; never served by a public address. Each file is bound to its
 * identifier: a file copied under another name cannot be read.
 */
public final class SupportMailFiles {
    private static final String GATE = "support-mail-attachment-v1";
    private final PrivateFileStore store;

    public SupportMailFiles(PrivateFileStore store) { this.store = store; }

    public void write(UUID id, byte[] content) { store.write(id, GATE, content); }
    public byte[] read(UUID id) { return store.read(id, GATE); }
    /** When the database refused the record: no encrypted file stays without its record. */
    public void deleteQuietly(UUID id) { store.deleteQuietly(id); }

    @Override public String toString() { return "SupportMailFiles[REDACTED]"; }
}
