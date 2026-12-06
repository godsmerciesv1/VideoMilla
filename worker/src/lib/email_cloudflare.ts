import type { Env } from '../env';
import { EmailSendError, type LoginEmail } from './email_brevo';

/**
 * One email through the Cloudflare Email Service binding (blueprint F284). Shape checked against Cloudflare's Workers
 * API reference: `send({ to, from, subject, html, text, replyTo })`, answering `{ messageId }`, and throwing an error
 * with a `code` (for example `E_SENDER_NOT_VERIFIED`) on failure. It needs the Workers Paid plan and a sending domain
 * on Cloudflare; the binding is declared when the domain exists (gate G16).
 */
export async function sendCloudflare(env: Env, msg: LoginEmail): Promise<void> {
  if (!env.SEND_EMAIL) throw new EmailSendError('cloudflare', 'not_configured');
  if (!env.EMAIL_FROM) throw new EmailSendError('cloudflare', 'no_sender');
  try {
    await env.SEND_EMAIL.send({
      to: msg.to,
      from: { email: env.EMAIL_FROM, name: 'VideoMilla' },
      subject: msg.subject,
      html: msg.html,
      text: msg.text,
      ...(env.EMAIL_REPLY_TO ? { replyTo: env.EMAIL_REPLY_TO } : {}),
    });
  } catch (e) {
    const code = typeof (e as { code?: unknown })?.code === 'string' ? (e as { code: string }).code : 'failed';
    throw new EmailSendError('cloudflare', code);
  }
}
