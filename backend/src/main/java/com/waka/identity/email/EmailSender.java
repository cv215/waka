package com.waka.identity.email;

/** Sends one e-mail (K41). An exception means the message may not have left: the caller answers 503. */
public interface EmailSender {
    void send(Message message) throws Exception;

    /** One recipient, a subject and a plain-text body; the HTML version is built from the text by the sender. */
    record Message(String to, String subject, String text) {
        public Message {
            if (to == null || subject == null || text == null || subject.length() > 200 || text.length() > 4000) {
                throw new IllegalArgumentException("EMAIL_MESSAGE");
            }
        }
        @Override public String toString() { return "EmailMessage[REDACTED]"; }
    }
}
