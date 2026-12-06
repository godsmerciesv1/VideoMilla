import type { Env } from '../env';

/** One email ready to send. The text part is used by senders that accept it. */
export interface LoginEmail {
  to: string;
  subject: string;
  html: string;
  text: string;
}

/** Thrown by a sender; the router treats any of them as "this sender failed". */
export class EmailSendError extends Error {
  constructor(
    readonly provider: 'brevo' | 'cloudflare',
    readonly detail: string,
  ) {
    super(`${provider}: ${detail}`);
  }
}

const BREVO_URL = 'https://api.brevo.com/v3/smtp/email';
const FROM_NAME = 'VideoMilla';
const TIMEOUT_MS = 15_000;

/**
 * One transactional email through Brevo (blueprint F283). Shape checked against Brevo's reference: `POST /v3/smtp/email`,
 * header `api-key`, body with `sender`, `to`, `subject` and ONE body type (Brevo's documentation says to pick one of
 * `htmlContent`, `textContent` or a template), so the HTML part is sent. A 2xx answer is success. Brevo's own
 * behaviour for mail beyond its daily allowance is why the router counts sends instead of waiting for an error.
 */
export async function sendBrevo(env: Env, msg: LoginEmail): Promise<void> {
  if (!env.BREVO_API_KEY) throw new EmailSendError('brevo', 'not_configured');
  if (!env.EMAIL_FROM) throw new EmailSendError('brevo', 'no_sender');
  const body: Record<string, unknown> = {
    sender: { name: FROM_NAME, email: env.EMAIL_FROM },
    to: [{ email: msg.to }],
    subject: msg.subject,
    htmlContent: msg.html,
  };
  if (env.EMAIL_REPLY_TO) body.replyTo = { email: env.EMAIL_REPLY_TO };
  let res: Response;
  try {
    res = await fetch(BREVO_URL, {
      method: 'POST',
      headers: { 'api-key': env.BREVO_API_KEY, accept: 'application/json', 'content-type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch {
    throw new EmailSendError('brevo', 'network');
  }
  if (!res.ok) throw new EmailSendError('brevo', `http_${res.status}`);
}
