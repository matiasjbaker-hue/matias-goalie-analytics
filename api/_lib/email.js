// ============================================================
// Email helpers for the admin "Email recap" feature
// ============================================================
// Sends from the company Gmail account over SMTP using a Google
// APP PASSWORD (not the real account password). Required env vars:
//   RECAP_GMAIL_USER          the Gmail account the mail is sent from
//   RECAP_GMAIL_APP_PASSWORD  16-character Google app password
//                             (the spaces Google shows are ignored)
// Optional:
//   RECAP_FROM_NAME           display name (default "NETRIX")
//   RECAP_MAILING_ADDRESS     added to the footer if you want it there
//   RECAP_DRY_RUN=1           builds the email but sends nothing (testing)

import { SUPABASE_URL } from "./billing.js";

const SITE = "https://www.netrixapp.com";

function serviceHeaders(extra = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

// ---- settings (read at call time so a redeploy with new values just works) ----

// Mail goes out through whichever mailbox SMTP_USER names (the NETRIX
// Microsoft 365 mailbox). RECAP_GMAIL_USER / RECAP_GMAIL_APP_PASSWORD are the
// older names and are only used while SMTP_USER is not set.
// The new mailbox is used only when BOTH SMTP_USER and SMTP_PASSWORD are set,
// so adding one of them first can't break sending.
function useNetrixMailbox() {
  return !!(String(process.env.SMTP_USER || "").trim() && String(process.env.SMTP_PASSWORD || "").trim());
}

// Microsoft 365 sending through Microsoft Graph (no mailbox password needed).
// Needs an Entra app with the Mail.Send application permission:
//   MS_TENANT_ID, MS_CLIENT_ID, MS_CLIENT_SECRET, and SMTP_USER = the mailbox.
// Preferred over SMTP when all four are set.
export function graphConfigured() {
  return !!(
    String(process.env.SMTP_USER || "").trim() &&
    String(process.env.MS_TENANT_ID || "").trim() &&
    String(process.env.MS_CLIENT_ID || "").trim() &&
    String(process.env.MS_CLIENT_SECRET || "").trim()
  );
}

// Sending through Resend (HTTPS API, no Microsoft admin approval needed).
// RESEND_API_KEY alone: internal mail to the contact address (signup alerts,
// film links) goes out from Resend's test sender, which Resend only allows to
// the Resend account's own email (matias@netrixapp.com). Mail to anyone else
// (goalie recaps, invites) keeps using the mailbox transport below.
// Add RESEND_DOMAIN_VERIFIED=1 once netrixapp.com is verified in Resend and
// everything goes through Resend as matias@netrixapp.com.
export function resendConfigured() {
  return !!String(process.env.RESEND_API_KEY || "").trim();
}

export function resendReady() {
  return resendConfigured() && String(process.env.RESEND_DOMAIN_VERIFIED || "").trim() === "1";
}

export function gmailUser() {
  const netrix = graphConfigured() || useNetrixMailbox();
  return String((netrix ? process.env.SMTP_USER : process.env.RECAP_GMAIL_USER) || "").trim();
}

// Google displays app passwords as "abcd efgh ijkl mnop"; pasting with the
// spaces is the most common slip, so strip all whitespace.
export function gmailPassword() {
  const raw = useNetrixMailbox() ? process.env.SMTP_PASSWORD : process.env.RECAP_GMAIL_APP_PASSWORD;
  return String(raw || "").replace(/\s+/g, "");
}

export function dryRun() {
  return process.env.RECAP_DRY_RUN === "1";
}

export function emailConfigured() {
  return dryRun() || resendConfigured() || graphConfigured() || !!(gmailUser() && gmailPassword());
}

// ---- nodemailer is loaded lazily so a missing package gives a clear
// message here instead of crashing the whole endpoint at startup ----

export async function loadNodemailer() {
  try {
    const mod = await import("nodemailer");
    return mod.default || mod;
  } catch (err) {
    const e = new Error(
      "The email library (nodemailer) isn't installed on the server. Make sure package.json includes the nodemailer line, then redeploy."
    );
    e.code = "NO_NODEMAILER";
    throw e;
  }
}

export async function nodemailerAvailable() {
  try {
    await loadNodemailer();
    return { ok: true };
  } catch (err) {
    return { ok: false, error: err.message };
  }
}

// ---- Supabase helpers ----

// The login email for a user id (only the server can read this).
export async function getAuthUserEmail(userId) {
  const res = await fetch(
    `${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(userId)}`,
    { headers: serviceHeaders() }
  );
  if (!res.ok) throw new Error(`Supabase ${res.status} looking up the login`);
  const user = await res.json();
  return user && user.email ? user.email : null;
}

// Logging must never be the reason an email fails or is reported as failed.
export async function logRecap(row) {
  try {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/recap_emails`, {
      method: "POST",
      headers: serviceHeaders({ "Content-Type": "application/json", Prefer: "return=minimal" }),
      body: JSON.stringify(row),
    });
    if (!res.ok) console.error("recap log insert failed", res.status, await res.text());
  } catch (err) {
    console.error("recap log insert failed", err);
  }
}

// ---- building the message ----

export function escapeHtml(s) {
  return String(s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// Applied AFTER escaping, so it can only ever add our own <a> tag.
function autolink(escaped) {
  return escaped.replace(
    /\b((?:https?:\/\/)?(?:www\.)?(?:netrixapp|goalieiqanalytics)\.com)\b/gi,
    `<a href="${SITE}" style="color:#2a50cc;font-weight:600">$1</a>`
  );
}

// An ALL-CAPS line on its own (e.g. "THE HEADLINE") becomes a section heading.
const HEADING = /^[A-Z][A-Z0-9 &'\/\-]{2,48}$/;
const BULLET = /^\s*[•\-\*]\s+/;

function headingHtml(text) {
  return `<p style="margin:26px 0 8px;font-size:12px;font-weight:bold;letter-spacing:1.6px;color:#2a50cc">${escapeHtml(text)}</p>`;
}

// Plain text from the admin's textarea -> simple, safe HTML.
// Blank line = new paragraph; "• " lines = a bullet list; an ALL-CAPS
// first line = a section heading.
export function textToHtml(body) {
  return String(body)
    .replace(/\r\n/g, "\n")
    .split(/\n{2,}/)
    .map((block) => {
      let lines = block.split("\n").filter((l) => l.trim() !== "");
      if (!lines.length) return "";

      let out = "";

      if (HEADING.test(lines[0].trim())) {
        out += headingHtml(lines[0].trim());
        lines = lines.slice(1);
        if (!lines.length) return out;
      }

      if (lines.every((l) => BULLET.test(l))) {
        const items = lines
          .map(
            (l) =>
              `<li style="margin:0 0 10px;padding-left:2px">${autolink(escapeHtml(l.replace(BULLET, "")))}</li>`
          )
          .join("");
        return out + `<ul style="margin:0 0 16px;padding-left:22px">${items}</ul>`;
      }

      return out + `<p style="margin:0 0 16px">${lines.map((l) => autolink(escapeHtml(l))).join("<br>")}</p>`;
    })
    .join("");
}

function footerText() {
  const lines = [
    "You're getting this because you're a NETRIX customer.",
    'Don\'t want recap emails? Just reply "no recaps" and I\'ll stop them.',
  ];
  if (process.env.RECAP_MAILING_ADDRESS) lines.push(process.env.RECAP_MAILING_ADDRESS);
  return lines;
}

export function buildEmail({ subject, body }) {
  const cleanSubject = String(subject).replace(/[\r\n]+/g, " ").trim();
  const footer = footerText();

  const text = `${String(body).trim()}\n\n--\n${footer.join("\n")}\n`;

  const html = `<!doctype html>
<html><body style="margin:0;padding:0;background:#eef3f0">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#eef3f0;padding:24px 0">
<tr><td align="center">
<table role="presentation" width="580" cellpadding="0" cellspacing="0" style="width:100%;max-width:580px;background:#ffffff;border-radius:12px;overflow:hidden;font-family:Arial,Helvetica,sans-serif">
<tr><td style="background:#0a1633;padding:20px 30px;color:#ffffff;font-size:13px;font-weight:bold;letter-spacing:2px">NETRIX</td></tr>
<tr><td style="padding:30px 30px 12px;color:#1b2b24;font-size:16px;line-height:1.6">${textToHtml(body)}</td></tr>
<tr><td style="padding:16px 30px 26px;border-top:1px solid #e3ebe6;color:#7a8c83;font-size:12px;line-height:1.6">${footer.map(escapeHtml).join("<br>")}</td></tr>
</table>
</td></tr>
</table>
</body></html>`;

  return { subject: cleanSubject, text, html };
}

// ---- sending ----

let graphToken = { value: "", expires: 0 };

async function getGraphToken() {
  if (graphToken.value && Date.now() < graphToken.expires - 60000) return graphToken.value;
  const tenant = encodeURIComponent(String(process.env.MS_TENANT_ID).trim());
  const body = new URLSearchParams({
    client_id: String(process.env.MS_CLIENT_ID).trim(),
    client_secret: String(process.env.MS_CLIENT_SECRET).trim(),
    scope: "https://graph.microsoft.com/.default",
    grant_type: "client_credentials",
  });
  const r = await fetch(`https://login.microsoftonline.com/${tenant}/oauth2/v2.0/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.access_token) {
    const err = new Error(`Microsoft sign-in failed: ${j.error_description || j.error || r.status}`);
    err.code = "EAUTH";
    throw err;
  }
  graphToken = { value: j.access_token, expires: Date.now() + (Number(j.expires_in) || 3000) * 1000 };
  return graphToken.value;
}

function graphAddresses(v) {
  const list = Array.isArray(v) ? v : v ? String(v).split(",") : [];
  return list
    .map((x) => String(typeof x === "string" ? x : x && x.address || "").trim())
    .filter(Boolean)
    .map((address) => ({ emailAddress: { address } }));
}

// Same sendMail({from,to,replyTo,subject,text,html,attachments}) shape as nodemailer.
function makeGraphTransport() {
  return {
    async sendMail(m) {
      const token = await getGraphToken();
      const mailbox = encodeURIComponent(String(process.env.SMTP_USER).trim());
      const message = {
        subject: m.subject,
        body: m.html ? { contentType: "HTML", content: m.html } : { contentType: "Text", content: m.text || "" },
        toRecipients: graphAddresses(m.to),
        replyTo: graphAddresses(m.replyTo),
        ...(m.attachments && m.attachments.length
          ? {
              attachments: m.attachments.map((a) => ({
                "@odata.type": "#microsoft.graph.fileAttachment",
                name: a.filename,
                contentType: a.contentType || "application/octet-stream",
                contentBytes: Buffer.from(a.content).toString("base64"),
              })),
            }
          : {}),
      };
      const r = await fetch(`https://graph.microsoft.com/v1.0/users/${mailbox}/sendMail`, {
        method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message, saveToSentItems: true }),
      });
      if (!r.ok) {
        const text = await r.text().catch(() => "");
        const err = new Error(`Microsoft Graph ${r.status}: ${text.slice(0, 300)}`);
        if (r.status === 401 || r.status === 403) err.code = "EAUTH";
        throw err;
      }
      return { accepted: graphAddresses(m.to).map((x) => x.emailAddress.address) };
    },
  };
}

function resendAddresses(v) {
  const list = Array.isArray(v) ? v : v ? String(v).split(",") : [];
  return list.map((x) => String(typeof x === "string" ? x : (x && x.address) || "").trim()).filter(Boolean);
}

// Same sendMail({from,to,replyTo,subject,text,html,attachments}) shape as nodemailer.
function makeResendTransport() {
  return {
    async sendMail(m) {
      const f = m.from;
      const from = f && typeof f === "object" ? `${f.name || "NETRIX"} <${f.address}>` : String(f || gmailUser());
      const payload = {
        from,
        to: resendAddresses(m.to),
        subject: m.subject,
        ...(m.html ? { html: m.html } : {}),
        ...(m.text ? { text: m.text } : {}),
        ...(resendAddresses(m.replyTo).length ? { reply_to: resendAddresses(m.replyTo) } : {}),
        ...(m.attachments && m.attachments.length
          ? {
              attachments: m.attachments.map((a) => ({
                filename: a.filename,
                content: Buffer.from(a.content).toString("base64"),
              })),
            }
          : {}),
      };
      const r = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${String(process.env.RESEND_API_KEY).trim()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(payload),
      });
      if (!r.ok) {
        const text = await r.text().catch(() => "");
        const err = new Error(`Resend ${r.status}: ${text.slice(0, 300)}`);
        if (r.status === 401 || r.status === 403) err.code = "EAUTH";
        throw err;
      }
      return { accepted: payload.to };
    },
  };
}

export async function makeTransport() {
  if (dryRun() || !resendConfigured()) return makeBaseTransport();

  const resend = makeResendTransport();
  let base = null;
  const contact = contactAddress().toLowerCase();
  return {
    async sendMail(message) {
      const to = resendAddresses(message.to).map((x) => x.toLowerCase());
      const internalOnly = to.length > 0 && to.every((x) => x === contact);
      if (resendReady()) {
        const addr = String(process.env.RESEND_FROM || "").trim() || contactAddress();
        return resend.sendMail({ replyTo: contactAddress(), ...message, from: { name: "NETRIX", address: addr } });
      }
      if (internalOnly) {
        return resend.sendMail({ replyTo: contactAddress(), ...message, from: { name: "NETRIX", address: "onboarding@resend.dev" } });
      }
      base = base || (await makeBaseTransport());
      return base.sendMail(message);
    },
  };
}

async function makeBaseTransport() {
  const nodemailer = await loadNodemailer();

  if (dryRun()) {
    return nodemailer.createTransport({ jsonTransport: true });
  }

  if (graphConfigured()) {
    const g = makeGraphTransport();
    const sendGraph = g.sendMail.bind(g);
    g.sendMail = (message) => sendGraph({ replyTo: contactAddress(), ...message });
    return g;
  }

  // SMTP_USER set = the NETRIX Microsoft 365 mailbox (smtp.office365.com,
  // port 587 with STARTTLS). SMTP_HOST / SMTP_PORT override that for another host.
  const useSmtp = useNetrixMailbox();
  const host = process.env.SMTP_HOST || (useSmtp ? "smtp.office365.com" : "smtp.gmail.com");
  const port = Number(process.env.SMTP_PORT) || (useSmtp ? 587 : 465);
  const transport = nodemailer.createTransport({
    host,
    port,
    secure: port === 465,
    requireTLS: port !== 465,
    auth: { user: gmailUser(), pass: gmailPassword() },
    // nodemailer's defaults wait up to 2 minutes. Keep every step under
    // ~10 seconds so a problem comes back as a clear error, not a hang
    // (serverless functions get cut off around then anyway).
    connectionTimeout: 8000,
    greetingTimeout: 8000,
    socketTimeout: 9000,
  });
  // Mail is sent from the Gmail account, but replies and internal alerts go to
  // the NETRIX contact address.
  const send = transport.sendMail.bind(transport);
  transport.sendMail = (message, ...rest) => send({ replyTo: contactAddress(), ...message }, ...rest);
  return transport;
}

// Where replies, signup alerts and film links are sent.
export function contactAddress() {
  return String(process.env.CONTACT_EMAIL || "").trim() || "matias@netrixapp.com";
}

// Extra people who get a copy of internal alerts (signup alerts, film links).
// Override with INTERNAL_COPY_TO (comma separated); set it to "none" to turn off.
export function internalCopyAddresses() {
  const raw = process.env.INTERNAL_COPY_TO == null ? "nik@usedine.com" : String(process.env.INTERNAL_COPY_TO);
  if (raw.trim().toLowerCase() === "none") return [];
  const me = contactAddress().toLowerCase();
  return raw.split(",").map((x) => x.trim()).filter((x) => /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(x) && x.toLowerCase() !== me);
}

// Sends an internal alert to the contact address, then a separate copy to each
// extra address. A failed copy never blocks or fails the main alert.
export async function sendInternal(transport, message) {
  const result = await transport.sendMail({ ...message, to: contactAddress() });
  for (const addr of internalCopyAddresses()) {
    try {
      await transport.sendMail({ ...message, to: addr });
    } catch (err) {
      console.error("internal copy failed", addr, err);
    }
  }
  return result;
}

export function fromAddress() {
  const name = process.env.RECAP_FROM_NAME || "NETRIX";
  return { name, address: gmailUser() || "recap@example.invalid" };
}
