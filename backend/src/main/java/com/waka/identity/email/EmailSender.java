package com.waka.identity.email;

/** Sends one e-mail (K41). An exception means the message may not have left: the caller answers 503. */
public interface EmailSender {
    void send(Message message) throws Exception;

    /**
     * One recipient, a subject and a plain-text body; the HTML version is built from the text by the sender. Headers:
     * only the one-click unsubscribe pair (RFC 2369 and RFC 8058), for reminders; codes carry none.
     */
    record Message(String to, String subject, String text, java.util.Map<String, String> headers) {
        public Message {
            if (to == null || subject == null || text == null || subject.length() > 200 || text.length() > 4000) {
                throw new IllegalArgumentException("EMAIL_MESSAGE");
            }
            headers = headers == null ? java.util.Map.of() : java.util.Map.copyOf(headers);
            for (var header : headers.entrySet()) {
                boolean allowed = switch (header.getKey()) {
                    case "List-Unsubscribe" -> header.getValue().matches("<https://[A-Za-z0-9./_-]{1,400}>");
                    case "List-Unsubscribe-Post" -> header.getValue().equals("List-Unsubscribe=One-Click");
                    default -> false;
                };
                if (!allowed) throw new IllegalArgumentException("EMAIL_MESSAGE");
            }
        }
        public Message(String to, String subject, String text) { this(to, subject, text, null); }
        @Override public String toString() { return "EmailMessage[REDACTED]"; }
    }
}
