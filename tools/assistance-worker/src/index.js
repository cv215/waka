// Founder, 13 December 2026: the e-mails of assistance@ouimoon.com. Each message is first forwarded to the founder's own
// mailbox (a copy, so that nothing is lost), then read and posted, signed, to the Ouimoon server, where the members he
// allows read and answer it in the administration. No content, address or secret is ever written to the logs.
import PostalMime from "postal-mime";
import { buildPayload, cloudflareAuthenticated, sign } from "./payload.js";

export default {
  async email(message, env, ctx) {
    let raw = null;
    try { raw = await new Response(message.raw).arrayBuffer(); } catch { raw = null; }
    // The copy first: if it cannot be made, the message is refused for now and its sender's server tries again later.
    await message.forward(env.FORWARD_TO);
    if (!raw || !env.SUPPORT_MAIL_SECRET || !env.SERVER_URL) { console.log("assistance: not posted (missing part)"); return; }
    try {
      const parsed = await PostalMime.parse(raw);
      const body = new TextEncoder().encode(JSON.stringify(buildPayload(message.from, parsed, cloudflareAuthenticated(raw))));
      const timestamp = Math.floor(Date.now() / 1000).toString();
      const signature = await sign(env.SUPPORT_MAIL_SECRET, timestamp, body);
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
