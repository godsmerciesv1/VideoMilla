import type { LoginEmail } from './email_brevo';

/**
 * The login email in each of the 20 languages (blueprint F285): a short sentence, the code, a button for the web, and
 * a 15-minute notice, as HTML and plain text. Right-to-left for Arabic, Hebrew and Urdu.
 *
 * The wording is machine-written and has NOT been reviewed by a native speaker (the same "beta translation" status as
 * the app's strings, decision D-157); the language gate G7 cross-checks each one.
 */
export interface Strings {
  subject: string;
  intro: string;
  linkIntro: string;
  button: string;
  expiry: string;
  ignore: string;
}

export const RTL_LANGUAGES: ReadonlySet<string> = new Set(['ar', 'he', 'ur']);

export const TEMPLATES: Readonly<Record<string, Strings>> = {
  en: { subject: 'Your VideoMilla sign-in code', intro: 'Use this code to sign in to VideoMilla:', linkIntro: 'Or tap the button to sign in on the web:', button: 'Sign in', expiry: 'The code and the link expire in 15 minutes and work once.', ignore: 'If you did not request this, you can safely ignore this email.' },
  pt_BR: { subject: 'Seu código de acesso ao VideoMilla', intro: 'Use este código para entrar no VideoMilla:', linkIntro: 'Ou toque no botão para entrar na versão web:', button: 'Entrar', expiry: 'O código e o link expiram em 15 minutos e só funcionam uma vez.', ignore: 'Se você não pediu isso, pode ignorar este e-mail com segurança.' },
  es: { subject: 'Tu código de acceso a VideoMilla', intro: 'Usa este código para iniciar sesión en VideoMilla:', linkIntro: 'O toca el botón para iniciar sesión en la web:', button: 'Iniciar sesión', expiry: 'El código y el enlace caducan en 15 minutos y solo funcionan una vez.', ignore: 'Si no lo solicitaste, puedes ignorar este correo sin problema.' },
  hi: { subject: 'आपका VideoMilla साइन-इन कोड', intro: 'VideoMilla में साइन इन करने के लिए यह कोड इस्तेमाल करें:', linkIntro: 'या वेब पर साइन इन करने के लिए बटन दबाएँ:', button: 'साइन इन करें', expiry: 'कोड और लिंक 15 मिनट में समाप्त हो जाते हैं और केवल एक बार काम करते हैं।', ignore: 'अगर आपने यह अनुरोध नहीं किया था, तो इस ईमेल को अनदेखा कर दें।' },
  id: { subject: 'Kode masuk VideoMilla Anda', intro: 'Gunakan kode ini untuk masuk ke VideoMilla:', linkIntro: 'Atau ketuk tombol untuk masuk di web:', button: 'Masuk', expiry: 'Kode dan tautan kedaluwarsa dalam 15 menit dan hanya berlaku sekali.', ignore: 'Jika Anda tidak memintanya, abaikan saja email ini.' },
  ar: { subject: 'رمز تسجيل الدخول إلى VideoMilla', intro: 'استخدم هذا الرمز لتسجيل الدخول إلى VideoMilla:', linkIntro: 'أو اضغط على الزر لتسجيل الدخول على الويب:', button: 'تسجيل الدخول', expiry: 'تنتهي صلاحية الرمز والرابط بعد 15 دقيقة، ويعملان مرة واحدة فقط.', ignore: 'إذا لم تطلب ذلك، يمكنك تجاهل هذه الرسالة بأمان.' },
  tr: { subject: 'VideoMilla giriş kodunuz', intro: "VideoMilla'da oturum açmak için bu kodu kullanın:", linkIntro: "Ya da web'de oturum açmak için düğmeye dokunun:", button: 'Oturum aç', expiry: 'Kod ve bağlantı 15 dakika içinde sona erer ve yalnızca bir kez çalışır.', ignore: 'Bunu siz istemediyseniz bu e-postayı güvenle yok sayabilirsiniz.' },
  ru: { subject: 'Ваш код для входа в VideoMilla', intro: 'Используйте этот код, чтобы войти в VideoMilla:', linkIntro: 'Или нажмите кнопку, чтобы войти в веб-версии:', button: 'Войти', expiry: 'Код и ссылка действуют 15 минут и работают только один раз.', ignore: 'Если вы не запрашивали это, просто проигнорируйте письмо.' },
  ja: { subject: 'VideoMilla のログインコード', intro: 'VideoMilla にログインするには、このコードを使用してください:', linkIntro: 'または、ボタンをタップしてウェブでログインできます:', button: 'ログイン', expiry: 'コードとリンクの有効期限は15分で、1回のみ使用できます。', ignore: '心当たりがない場合は、このメールを無視してください。' },
  ko: { subject: 'VideoMilla 로그인 코드', intro: 'VideoMilla에 로그인하려면 이 코드를 사용하세요:', linkIntro: '또는 버튼을 눌러 웹에서 로그인하세요:', button: '로그인', expiry: '코드와 링크는 15분 후 만료되며 한 번만 사용할 수 있습니다.', ignore: '본인이 요청하지 않았다면 이 이메일을 무시하셔도 됩니다.' },
  de: { subject: 'Ihr VideoMilla-Anmeldecode', intro: 'Verwenden Sie diesen Code, um sich bei VideoMilla anzumelden:', linkIntro: 'Oder tippen Sie auf die Schaltfläche, um sich im Web anzumelden:', button: 'Anmelden', expiry: 'Code und Link laufen nach 15 Minuten ab und funktionieren nur einmal.', ignore: 'Wenn Sie das nicht angefordert haben, können Sie diese E-Mail einfach ignorieren.' },
  he: { subject: 'קוד הכניסה שלך ל-VideoMilla', intro: 'השתמשו בקוד הזה כדי להיכנס ל-VideoMilla:', linkIntro: 'או הקישו על הכפתור כדי להיכנס באתר:', button: 'כניסה', expiry: 'הקוד והקישור יפוגו בעוד 15 דקות וניתנים לשימוש פעם אחת בלבד.', ignore: 'אם לא ביקשתם זאת, אפשר להתעלם מהודעה זו.' },
  fr: { subject: 'Votre code de connexion VideoMilla', intro: 'Utilisez ce code pour vous connecter à VideoMilla :', linkIntro: 'Ou appuyez sur le bouton pour vous connecter sur le web :', button: 'Se connecter', expiry: "Le code et le lien expirent dans 15 minutes et ne fonctionnent qu'une seule fois.", ignore: "Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail." },
  it: { subject: 'Il tuo codice di accesso a VideoMilla', intro: 'Usa questo codice per accedere a VideoMilla:', linkIntro: 'Oppure tocca il pulsante per accedere dal web:', button: 'Accedi', expiry: 'Il codice e il link scadono tra 15 minuti e funzionano una sola volta.', ignore: "Se non l'hai richiesto, puoi ignorare questa email." },
  vi: { subject: 'Mã đăng nhập VideoMilla của bạn', intro: 'Dùng mã này để đăng nhập vào VideoMilla:', linkIntro: 'Hoặc nhấn nút để đăng nhập trên web:', button: 'Đăng nhập', expiry: 'Mã và liên kết hết hạn sau 15 phút và chỉ dùng được một lần.', ignore: 'Nếu bạn không yêu cầu, hãy bỏ qua email này.' },
  th: { subject: 'รหัสเข้าสู่ระบบ VideoMilla ของคุณ', intro: 'ใช้รหัสนี้เพื่อเข้าสู่ระบบ VideoMilla:', linkIntro: 'หรือแตะปุ่มเพื่อเข้าสู่ระบบบนเว็บ:', button: 'เข้าสู่ระบบ', expiry: 'รหัสและลิงก์จะหมดอายุใน 15 นาที และใช้ได้เพียงครั้งเดียว', ignore: 'หากคุณไม่ได้ขอ สามารถเพิกเฉยต่ออีเมลนี้ได้' },
  fil: { subject: 'Ang iyong VideoMilla sign-in code', intro: 'Gamitin ang code na ito para mag-sign in sa VideoMilla:', linkIntro: 'O pindutin ang button para mag-sign in sa web:', button: 'Mag-sign in', expiry: 'Mag-e-expire ang code at link sa loob ng 15 minuto at isang beses lang gagana.', ignore: 'Kung hindi ikaw ang humiling nito, maaari mo lang balewalain ang email na ito.' },
  bn: { subject: 'আপনার VideoMilla সাইন-ইন কোড', intro: 'VideoMilla-তে সাইন ইন করতে এই কোডটি ব্যবহার করুন:', linkIntro: 'অথবা ওয়েবে সাইন ইন করতে বোতামে ট্যাপ করুন:', button: 'সাইন ইন করুন', expiry: 'কোড ও লিংকের মেয়াদ ১৫ মিনিট পরে শেষ হবে এবং এটি একবারই কাজ করে।', ignore: 'আপনি এটি না চাইলে এই ইমেলটি উপেক্ষা করতে পারেন।' },
  ur: { subject: 'آپ کا VideoMilla سائن اِن کوڈ', intro: 'VideoMilla میں سائن اِن کرنے کے لیے یہ کوڈ استعمال کریں:', linkIntro: 'یا ویب پر سائن اِن کرنے کے لیے بٹن دبائیں:', button: 'سائن اِن کریں', expiry: 'کوڈ اور لنک 15 منٹ میں ختم ہو جاتے ہیں اور صرف ایک بار کام کرتے ہیں۔', ignore: 'اگر آپ نے یہ درخواست نہیں کی تو اس ای میل کو نظر انداز کر دیں۔' },
  zh_Hant: { subject: '您的 VideoMilla 登入驗證碼', intro: '請使用此驗證碼登入 VideoMilla:', linkIntro: '或點選按鈕在網頁上登入:', button: '登入', expiry: '驗證碼與連結將於 15 分鐘後失效,且只能使用一次。', ignore: '若您沒有提出此要求,請忽略這封郵件。' },
};

export const EMAIL_LANGUAGES: readonly string[] = Object.keys(TEMPLATES);

/**
 * Maps whatever the app sent (`pt-BR`, `pt_br`, `zh-TW`, `fil`, `he-IL`, `iw`...) to one of the 20 supported
 * languages, falling back to English. An unknown language is never an error.
 */
export function normalizeLanguage(input: unknown): string {
  if (typeof input !== 'string') return 'en';
  const raw = input.trim().replace(/-/g, '_');
  if (!raw) return 'en';
  const lower = raw.toLowerCase();
  if (lower === 'pt_br' || lower === 'pt') return 'pt_BR';
  if (lower === 'zh_hant' || lower === 'zh_tw' || lower === 'zh_hk' || lower === 'zh_mo' || lower === 'zh') return 'zh_Hant';
  if (lower === 'iw') return 'he';
  if (lower === 'tl') return 'fil';
  const base = lower.split('_')[0]!;
  // The only Portuguese template is Brazilian, which Portuguese-from-Portugal readers follow far more easily than English.
  if (base === 'pt') return 'pt_BR';
  return Object.hasOwn(TEMPLATES, base) ? base : 'en';
}

const escapeHtml = (s: string): string => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

// Brand tokens from the blueprint's design system (accent, text and surface colors), inline because email clients ignore stylesheets.
const ACCENT = '#4338CA';
const TEXT = '#111114';
const MUTED = '#55555F';
const SURFACE = '#F2F2F7';
const CARD = '#FFFFFF';

export interface LoginEmailInput {
  to: string;
  language: string;
  code: string;
  link: string;
}

/**
 * Builds the email. The code and the link are the only dynamic parts and are escaped. The code is always shown
 * left-to-right, including in right-to-left languages, so its digits never reorder.
 */
export function renderLoginEmail(i: LoginEmailInput): LoginEmail {
  const lang = normalizeLanguage(i.language);
  const t = TEMPLATES[lang] ?? TEMPLATES.en!;
  const dir = RTL_LANGUAGES.has(lang) ? 'rtl' : 'ltr';
  const align = dir === 'rtl' ? 'right' : 'left';
  const code = escapeHtml(i.code);
  const link = escapeHtml(i.link);
  const font = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,'Noto Sans','Noto Sans Arabic','Noto Sans Hebrew','Noto Sans Devanagari','Noto Sans Bengali','Noto Sans Thai','Noto Sans JP','Noto Sans KR','Noto Sans TC',sans-serif";
  const html = `<!doctype html>
<html lang="${lang === 'pt_BR' ? 'pt-BR' : lang === 'zh_Hant' ? 'zh-Hant' : lang}" dir="${dir}">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>${escapeHtml(t.subject)}</title></head>
<body style="margin:0;padding:0;background:${SURFACE};font-family:${font};color:${TEXT};">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:${SURFACE};"><tr><td align="center" style="padding:24px 12px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:480px;background:${CARD};border-radius:16px;">
<tr><td dir="${dir}" style="padding:32px 28px;text-align:${align};">
<p style="margin:0 0 20px;font-size:15px;font-weight:600;color:${ACCENT};">VideoMilla</p>
<p style="margin:0 0 16px;font-size:17px;line-height:1.5;">${escapeHtml(t.intro)}</p>
<p dir="ltr" style="margin:0 0 24px;font-family:'SFMono-Regular',Menlo,Consolas,'Courier New',monospace;font-size:34px;font-weight:700;letter-spacing:6px;text-align:center;background:${SURFACE};border-radius:12px;padding:16px 8px;">${code}</p>
<p style="margin:0 0 12px;font-size:15px;line-height:1.5;color:${MUTED};">${escapeHtml(t.linkIntro)}</p>
<p style="margin:0 0 24px;text-align:center;"><a href="${link}" style="display:inline-block;background:${ACCENT};color:#FFFFFF;text-decoration:none;font-size:16px;font-weight:600;padding:14px 28px;border-radius:12px;">${escapeHtml(t.button)}</a></p>
<p style="margin:0 0 8px;font-size:13px;line-height:1.4;color:${MUTED};">${escapeHtml(t.expiry)}</p>
<p style="margin:0;font-size:13px;line-height:1.4;color:${MUTED};">${escapeHtml(t.ignore)}</p>
</td></tr></table>
</td></tr></table>
</body></html>`;
  const text = [t.intro, '', i.code, '', t.linkIntro, i.link, '', t.expiry, t.ignore].join('\n');
  return { to: i.to, subject: t.subject, html, text };
}
