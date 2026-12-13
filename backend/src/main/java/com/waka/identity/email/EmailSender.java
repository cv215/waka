package com.waka.identity.email;

/** Sends one e-mail (K41). An exception means the message may not have left: the caller answers 503. */
public interface EmailSender {
    void send(Message message) throws Exception;

    /**
     * Founder, 13 December 2026 (assistance mailbox): sends, then gives the Message-ID the service put on the e-mail (with
     * its angle brackets), or null when the service does not tell it. The replies of a correspondent quote it.
     */
    default String sendForId(Message message) throws Exception { send(message); return null; }

    /**
     * One recipient, a subject and a plain-text body; the HTML version is built from the text by the sender. Headers:
     * only the one-click unsubscribe pair (RFC 2369 and RFC 8058), for reminders, and the two threading headers of a
     * reply from the assistance mailbox (RFC 5322: In-Reply-To, References), each a list of message identifiers; codes
     * carry none. No header value may hold a line break, so nothing typed can add a header.
     */
    record Message(String to, String subject, String text, java.util.Map<String, String> headers) {
        public Message {
            if (to == null || subject == null || text == null || subject.length() > 200 || text.length() > 20000
                    || subject.chars().anyMatch(c -> c < 0x20 || c == 0x7f)) {
                throw new IllegalArgumentException("EMAIL_MESSAGE");
            }
            headers = headers == null ? java.util.Map.of() : java.util.Map.copyOf(headers);
            for (var header : headers.entrySet()) {
                boolean allowed = switch (header.getKey()) {
                    case "List-Unsubscribe" -> header.getValue().matches("<https://[A-Za-z0-9./_-]{1,400}>");
                    case "List-Unsubscribe-Post" -> header.getValue().equals("List-Unsubscribe=One-Click");
                    case "In-Reply-To" -> header.getValue().matches(MESSAGE_ID);
                    case "References" -> header.getValue().length() <= 2000 && header.getValue().matches(MESSAGE_ID + "( " + MESSAGE_ID + "){0,9}");
                    default -> false;
                };
                if (!allowed) throw new IllegalArgumentException("EMAIL_MESSAGE");
            }
        }
        public Message(String to, String subject, String text) { this(to, subject, text, null); }
        /** One message identifier with its angle brackets: printable ASCII, no space, no bracket inside, one "@". */
        public static final String MESSAGE_ID = "<[!-;=?-~&&[^@]]{1,190}@[!-;=?-~&&[^@]]{1,60}>";
        @Override public String toString() { return "EmailMessage[REDACTED]"; }
    }
}
