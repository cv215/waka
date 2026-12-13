// Founder, 13 December 2026: the e-mails of assistance@ouimoon.com. Each message is first forwarded to the founder's own
// mailbox (a copy, so that nothing is lost), then read and posted, signed, to the Ouimoon server, where the members he
// allows read and answer it in the administration. No content, address or secret is ever written to the logs.
import PostalMime from "postal-mime";
import { buildPayload, clean, cloudflareAuthenticated, sign } from "./payload.js";

export default {
  async email(message, env, ctx) {
    let raw = null;
    try { raw = await new Response(message.raw).arrayBuffer(); } catch { raw = null; }
    // A secret put from Windows PowerShell may end with a line break or start with a byte-order mark: both are removed.
    const forwardTo = clean(env.FORWARD_TO), secret = clean(env.SUPPORT_MAIL_SECRET);
    // The copy first: if it cannot be made, the message is refused for now and its sender's server tries again later.
    await message.forward(forwardTo);
    if (!raw || !secret || !env.SERVER_URL) { console.log("assistance: not posted (missing part)"); return; }
    try {
      const parsed = await PostalMime.parse(raw);
      const body = new TextEncoder().encode(JSON.stringify(buildPayload(message.from, parsed, cloudflareAuthenticated(raw))));
      const timestamp = Math.floor(Date.now() / 1000).toString();
      const signature = await sign(secret, timestamp, body);
      const answer = await fetch(env.SERVER_URL, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-Ouimoon-Timestamp": timestamp, "X-Ouimoon-Signature": signature },
        body,
      });
      console.log("assistance: server answered " + answer.status);
    } catch (failure) {
      console.log("assistance: not posted (" + (failure && failure.name ? failure.name : "error") + ")");
    }
  },
};
