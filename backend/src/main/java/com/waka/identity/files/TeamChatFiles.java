package com.waka.identity.files;

import java.time.Duration;
import java.time.Instant;
import java.util.UUID;
import java.util.function.Predicate;

/**
 * K114 (founder, 31 December 2026): the pictures the team sends each other, encrypted in their own private folder with keys
 * of their own, never served by a public address. A picture is made again before it is kept: no GPS position, no hidden data.
 */
public final class TeamChatFiles {
    /** A picture without its message is an upload the database refused: gone after this. */
    private static final Duration ABANDONED = Duration.ofHours(1);
    private static final String GATE = "team-chat-picture-v1";
    private final PrivateFileStore store;
    public TeamChatFiles(PrivateFileStore store) { this.store = store; }

    /** Any picture somebody may want to show, not only a legible document: from 16 pixels on each side. */
    public static PhotoSanitizer.Sanitized clean(byte[] received, String declaredType) { return PhotoSanitizer.sanitize(received, declaredType, 16, 16); }
    public void write(UUID id, byte[] jpeg) { store.write(id, GATE, jpeg); }
    public byte[] read(UUID id) { return store.read(id, GATE); }
    public void deleteQuietly(UUID id) { store.deleteQuietly(id); }

    /** Files older than an hour that no message shows. */
    public int sweep(Instant now, Predicate<UUID> shown) {
        int removed = 0;
        for (PrivateFileStore.StoredFile file : store.files()) {
            if (!file.modifiedAt().isBefore(now.minus(ABANDONED)) || file.id() != null && shown.test(file.id())) continue;
            if (store.delete(file)) removed++;
        }
        return removed;
    }
    @Override public String toString() { return "TeamChatFiles[REDACTED]"; }
}
