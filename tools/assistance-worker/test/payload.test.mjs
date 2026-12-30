// Checks the Worker's pure part with Node: the message sent to the server, its limits, and the signature the server checks.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createHmac, randomBytes } from "node:crypto";
import { buildPayload, clean, cloudflareAuthenticated, sign, MAX_ATTACHMENTS, MAX_ATTACHMENT_BYTES } from "../src/payload.js";

const parsed = (extra = {}) => ({
  from: { address: "herve.manga@example.org", name: "Hervé Manga" },
  replyTo: [{ address: "herve.manga@example.org" }],
  subject: "Remboursement de ma course",
  messageId: "<CAF1234@mail.gmail.com>",
  inReplyTo: "<cf-1@ouimoon.com>",
  references: ["<cf-0@ouimoon.com>", "<cf-1@ouimoon.com>"],
  text: "Bonjour, ma course de mardi a été payée deux fois.",
  html: "<p>Bonjour</p>",
  attachments: [],
  ...extra,
});

test("the fields the server reads, the HTML only without text", () => {
  const payload = buildPayload("bounce@mail.gmail.com", parsed());
  assert.deepEqual(Object.keys(payload).sort(), ["attachments", "authenticated", "dropped", "from", "headerFrom", "html", "inReplyTo",
    "messageId", "references", "replyTo", "subject", "text"]);
  assert.equal(payload.authenticated, false);
  assert.equal(buildPayload("bounce@mail.gmail.com", parsed(), true).authenticated, true);
  assert.equal(payload.from, "bounce@mail.gmail.com");
  assert.equal(payload.headerFrom, "herve.manga@example.org");
  assert.equal(payload.references, "<cf-0@ouimoon.com> <cf-1@ouimoon.com>");
  assert.equal(payload.html, null);
  assert.equal(buildPayload("a@b.cm", parsed({ text: "  " })).html, "<p>Bonjour</p>");
});

test("five attachments at most, 5 MB each, the rest counted as left out", () => {
  const small = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const attachments = Array.from({ length: 7 }, (_, i) => ({ filename: `photo-${i}.png`, content: small }));
  attachments.push({ filename: "film.mp4", content: new Uint8Array(MAX_ATTACHMENT_BYTES + 1) });
  attachments.push({ filename: "vide.txt", content: new Uint8Array(0) });
  const payload = buildPayload("a@b.cm", parsed({ attachments }));
  assert.equal(payload.attachments.length, MAX_ATTACHMENTS);
  assert.equal(payload.dropped, 4);
  assert.equal(Buffer.from(payload.attachments[0].content, "base64").toString("hex"), "89504e470d0a1a0a");
});

test("the whole message stays under what the server accepts", () => {
  const big = new Uint8Array(4 * 1024 * 1024).fill(65);
  const payload = buildPayload("a@b.cm", parsed({ attachments: [1, 2, 3].map((i) => ({ filename: `scan-${i}.pdf`, content: big })) }));
  assert.ok(new TextEncoder().encode(JSON.stringify(payload)).length < 11_000_000);
  assert.equal(payload.attachments.length + payload.dropped, 3);
  assert.ok(payload.dropped >= 1);
});

test("the signature is HMAC-SHA256 of timestamp.body, as the server computes it", async () => {
  const secret = randomBytes(32).toString("base64url"); // drawn for this run only
  const body = new TextEncoder().encode(JSON.stringify(buildPayload("a@b.cm", parsed())));
  const expected = createHmac("sha256", secret).update("1765616400.").update(body).digest("hex");
  assert.equal(await sign(secret, "1765616400", body), expected);
  assert.notEqual(await sign(secret, "1765616401", body), expected);
});

test("only Cloudflare's own first Authentication-Results field, with DMARC pass, makes the address authentic", () => {
  const mail = (head) => new TextEncoder().encode(head.join("\r\n") + "\r\n\r\nBonjour");
  const cloudflare = "Authentication-Results: mx.cloudflare.net;\r\n dkim=pass header.d=gmail.com;\r\n spf=pass; dmarc=pass header.from=gmail.com";
  assert.equal(cloudflareAuthenticated(mail([cloudflare, "From: Hervé Manga <herve.manga@example.org>", "Subject: Remboursement"])), true);
  // DMARC failed or absent.
  assert.equal(cloudflareAuthenticated(mail(["Authentication-Results: mx.cloudflare.net; spf=pass; dmarc=fail", "From: a@exemple.cm"])), false);
  assert.equal(cloudflareAuthenticated(mail(["Authentication-Results: mx.cloudflare.net; spf=pass; dmarc=none", "From: a@exemple.cm"])), false);
  // A field written by the sender, below Cloudflare's, never counts; nor one from another server.
  assert.equal(cloudflareAuthenticated(mail(["Authentication-Results: mx.cloudflare.net; dmarc=fail", "Authentication-Results: mx.cloudflare.net; dmarc=pass",
    "From: a@exemple.cm"])), false);
  assert.equal(cloudflareAuthenticated(mail(["Authentication-Results: mx.exemple.cm; dmarc=pass", "From: a@exemple.cm"])), false);
  assert.equal(cloudflareAuthenticated(mail(["Authentication-Results: mx.cloudflare.net (dmarc=pass); dmarc=fail", "From: a@exemple.cm"])), false);
  // Two From fields: which one DMARC checked is unknown.
  assert.equal(cloudflareAuthenticated(mail([cloudflare, "From: herve.manga@example.org", "From: victime@exemple.cm"])), false);
  // In the body only, or no header at all.
  assert.equal(cloudflareAuthenticated(new TextEncoder().encode("From: a@exemple.cm\r\n\r\nAuthentication-Results: mx.cloudflare.net; dmarc=pass")), false);
  assert.equal(cloudflareAuthenticated(new Uint8Array(0)), false);
});

test("a secret put from Windows loses its line break and byte-order mark, nothing else", () => {
  assert.equal(clean("\uFEFFherve.manga@example.org\r\n"), "herve.manga@example.org");
  assert.equal(clean("  Ab_9-x \n"), "Ab_9-x");
  assert.equal(clean(undefined), "");
});
