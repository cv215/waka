// Founder, 13 December 2026: what the assistance mailbox Worker sends to the Ouimoon server, and how it is signed.
// Pure functions, without Cloudflare, so that they can be checked with Node (test/payload.test.mjs).

/** Attachments: 5 at most, 5 MB each, and the whole message under what the server accepts (11 MB). */
export const MAX_ATTACHMENTS = 5;
export const MAX_ATTACHMENT_BYTES = 5 * 1024 * 1024;
export const MAX_BODY_BYTES = 10_500_000;

const cut = (value, max) => (typeof value === "string" ? (value.length > max ? value.slice(0, max) : value) : null);

function base64(bytes) {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(binary);
}

/**
 * The message as the server reads it. `envelopeFrom` is the SMTP sender given by Cloudflare; `parsed` is what
 * postal-mime read. The HTML is sent only when the message has no text: the server makes a text of it and never shows it.
 */
export function buildPayload(envelopeFrom, parsed, authenticated = false) {
  const text = cut(parsed.text, 1_000_000);
  const payload = {
    from: cut(envelopeFrom, 400),
    headerFrom: cut(parsed.from && parsed.from.address, 400),
    replyTo: cut(Array.isArray(parsed.replyTo) && parsed.replyTo[0] ? parsed.replyTo[0].address : null, 400),
    subject: cut(parsed.subject, 2000),
    messageId: cut(parsed.messageId, 1000),
    inReplyTo: cut(parsed.inReplyTo, 20_000),
    references: cut(Array.isArray(parsed.references) ? parsed.references.join(" ") : parsed.references, 20_000),
    text,
    html: text && text.trim() ? null : cut(parsed.html, 2_000_000),
    attachments: [],
    dropped: 0,
    authenticated: authenticated === true,
  };
  let size = new TextEncoder().encode(JSON.stringify(payload)).length;
  for (const part of parsed.attachments || []) {
    const bytes = part.content instanceof Uint8Array ? part.content : new Uint8Array(part.content || new ArrayBuffer(0));
    const encoded = bytes.length > 0 && bytes.length <= MAX_ATTACHMENT_BYTES ? base64(bytes) : null;
    const name = cut(part.filename, 200);
    const cost = encoded ? encoded.length + (name ? name.length : 0) + 40 : 0;
    if (!encoded || payload.attachments.length >= MAX_ATTACHMENTS || size + cost > MAX_BODY_BYTES) { payload.dropped++; continue; }
    payload.attachments.push({ filename: name, content: encoded });
    size += cost;
  }
  return payload;
}

/**
 * Whether Cloudflare found the sender's address authentic. Its documentation (Email Workers, « Authentication results »):
 * read only the first Authentication-Results field of the raw message, the one Cloudflare prepends, with the authserv-id
 * mx.cloudflare.net; never headers.get(), which a sender could fill. Here: DMARC pass, and a single From field.
 */
export function cloudflareAuthenticated(raw) {
  const bytes = raw instanceof Uint8Array ? raw : new Uint8Array(raw || new ArrayBuffer(0));
  const head = new TextDecoder("latin1").decode(bytes.subarray(0, Math.min(bytes.length, 256 * 1024)));
  let end = head.search(/\r?\n\r?\n/);
  if (end < 0) return false;
  const fields = head.slice(0, end).replace(/\r?\n[ \t]+/g, " ").split(/\r?\n/);
  const results = fields.find((line) => /^authentication-results\s*:/i.test(line));
  if (fields.filter((line) => /^from\s*:/i.test(line)).length !== 1 || !results) return false;
  const value = results.slice(results.indexOf(":") + 1).replace(/\([^)]*\)/g, " ");
  const parts = value.split(";").map((part) => part.trim().toLowerCase());
  if (parts[0] !== "mx.cloudflare.net") return false;
  return parts.slice(1).some((part) => /^dmarc\s*=\s*pass(\s|$)/.test(part));
}

/** A secret as put: without the spaces, line breaks and byte-order mark a Windows pipe may add around it. */
export function clean(value) {
  return typeof value === "string" ? value.replace(/^[\s\uFEFF]+|[\s\uFEFF]+$/g, "") : "";
}

/** Hex HMAC-SHA256 of "{timestamp}.{body}" with the shared secret: what the server checks. */
export async function sign(secret, timestamp, body) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const prefix = new TextEncoder().encode(timestamp + ".");
  const data = new Uint8Array(prefix.length + body.length);
  data.set(prefix, 0);
  data.set(body, prefix.length);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, data));
  return Array.from(mac, (b) => b.toString(16).padStart(2, "0")).join("");
}
