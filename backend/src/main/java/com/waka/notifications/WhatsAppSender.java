package com.waka.notifications;

/**
 * K118 (founder, 1 January 2027: « un message sur le whatsapp du client est lancé », by form « À la main, puis automatique »):
 * one fixed message of Ouimoon, already accepted by WhatsApp, to one number. Never throws, never logs the number.
 */
@FunctionalInterface public interface WhatsAppSender {
    /** Without an account at WhatsApp nothing leaves by itself: the team writes by hand. */
    WhatsAppSender NONE = number -> false;
    /** « Es-tu bien arrivé ? » to this international number; false when WhatsApp did not accept it. */
    boolean askArrival(String number);
}
