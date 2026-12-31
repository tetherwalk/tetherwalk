// SPDX-License-Identifier: GPL-3.0-or-later

export const KEYS = { A: 1, B: 2, Select: 4, Start: 8, Right: 16, Left: 32, Up: 64, Down: 128, R: 256, L: 512 };
export const SIZE = 64, PILL_H = 52, WIDE = 104, CORNER = 24, ROW_GAP = 12, CROSS = 192, DPAD_FLOOR = 120, GROW = 8, BAND_GAP = 4, DPAD_MIN = 156;
export const DEAD = 0.25; // the touch pad's default dead zone, a fraction of the D-pad's radius
export const KEEPALIVE_MS = 100; // the host releases every key after 250 ms without a message
export const RATIO = 1.5; // the picture's 240 x 160

export const rect = (x, y, w, h) => ({ x, y, w, h });
const has = (r, px, py, grow = 0) => px >= r.x - grow && px < r.x + r.w + grow && py >= r.y - grow && py < r.y + r.h + grow;

// The eight directions the D-pad gives for a vector in units of its radius ({x: right, y: down}); 0 inside the dead zone
export function dirMask(vx, vy, dead = DEAD) {
  if (Math.hypot(vx, vy) < dead) return 0;
  const sector = Math.round((((Math.atan2(vy, vx) % (2 * Math.PI)) + 2 * Math.PI) % (2 * Math.PI)) / (Math.PI / 4)) % 8;
  return [KEYS.Right, KEYS.Right | KEYS.Down, KEYS.Down, KEYS.Down | KEYS.Left, KEYS.Left, KEYS.Left | KEYS.Up, KEYS.Up, KEYS.Up | KEYS.Right][sector];
}

export function layout(view, insets = {}, scale = 1) {
  const i = { top: 0, right: 0, bottom: 0, left: 0, ...insets };
  const safe = rect(i.left, i.top, view.w - i.left - i.right, view.h - i.top - i.bottom);
  const upright = view.h > view.w;
  const pill = PILL_H * scale, wide = WIDE * scale, sh = SIZE * scale;
  const out = {};
  let pic;
  if (upright) {
    const ph = Math.min(safe.w / RATIO, safe.h * 0.55);
    pic = rect(safe.x + (safe.w - ph * RATIO) / 2, safe.y, ph * RATIO, ph);
    const ab = SIZE * scale;
    const d = Math.min(CROSS * scale, Math.max(DPAD_FLOOR, safe.w - 2 * ab - 16));
    const dpad = rect(safe.x, safe.y + safe.h - d, d, d);
    out.Dpad = dpad;
    const cy = dpad.y + d / 2;
    out.A = rect(safe.x + safe.w - ab, cy - ab * 0.9, ab, ab);
    out.B = rect(safe.x + safe.w - 2 * ab - 8, cy - ab * 0.9 + ab * 0.6, ab, ab);
    const row = dpad.y - ROW_GAP - pill;
    out.L = rect(safe.x, row, sh, pill);
    out.R = rect(safe.x + safe.w - sh, row, sh, pill);
    const pair = wide * 2 + 8, between = safe.w - 2 * sh - 16;
    const srow = between >= pair ? row : row - ROW_GAP - pill;
    const x0 = safe.x + safe.w / 2 - pair / 2;
    out.Select = rect(x0, srow, wide, pill);
    out.Start = rect(x0 + wide + 8, srow, wide, pill);
    return { upright, safe, picture: pic, overlay: false, rects: out };
  }
  const ph = safe.h, pw = ph * RATIO;
  const bandW = (safe.w - pw) / 2 - BAND_GAP;
  const overlay = bandW < DPAD_MIN * Math.min(scale, 1);
  let lb, rb;
  if (overlay) {
    const strip = Math.min((safe.h < 480 ? DPAD_MIN : CROSS) * scale, safe.w / 2);
    lb = rect(safe.x, safe.y, strip, safe.h);
    rb = rect(safe.x + safe.w - strip, safe.y, strip, safe.h);
    const w = Math.min(pw, safe.w);
    pic = rect(safe.x + (safe.w - w) / 2, safe.y, w, w / RATIO);
  } else {
    pic = rect(safe.x + (safe.w - pw) / 2, safe.y, pw, ph);
    lb = rect(safe.x, safe.y, Math.max(pic.x - BAND_GAP - safe.x, 0), safe.h);
    rb = rect(pic.x + pic.w + BAND_GAP, safe.y, Math.max(safe.x + safe.w - pic.x - pic.w - BAND_GAP, 0), safe.h);
  }
  const d = Math.min(CROSS * scale, lb.w);
  const ab = Math.min(SIZE * scale, Math.max((rb.w - 16) / 2, 0));
  const shw = Math.min(sh, lb.w, rb.w), wdw = Math.min(wide, lb.w, rb.w);
  const dy = Math.max(safe.y + safe.h - pill - ROW_GAP - d, safe.y + CORNER + pill + ROW_GAP);
  out.Dpad = rect(lb.x, dy, d, d);
  const cy = dy + d / 2;
  out.A = rect(rb.x + rb.w - ab, cy - ab * 0.9, ab, ab);
  out.B = rect(rb.x + rb.w - 2 * ab - 8, cy - ab * 0.9 + ab * 0.6, ab, ab);
  out.L = rect(lb.x + Math.min(CORNER, lb.w - shw), safe.y + CORNER, shw, pill);
  out.R = rect(rb.x + rb.w - shw - Math.min(CORNER, rb.w - shw), safe.y + CORNER, shw, pill);
  out.Select = rect(lb.x + lb.w - wdw, safe.y + safe.h - pill, wdw, pill);
  out.Start = rect(rb.x, safe.y + safe.h - pill, wdw, pill);
  return { upright, safe, picture: pic, overlay, rects: out };
}

// The pad: every finger on its own. press/move/lift return the mask now held (OR of every finger).
export class Pad {
  constructor(rects) { this.rects = rects; this.fingers = new Map(); this.dpadFinger = null; }
  setRects(rects) { this.rects = rects; }
  keyAt(x, y) {
    for (const k of ['A', 'B', 'L', 'R', 'Select', 'Start']) if (has(this.rects[k], x, y, GROW)) return k;
    return null;
  }
  dirAt(x, y) {
    const r = this.rects.Dpad, rad = r.w / 2;
    return dirMask((x - (r.x + rad)) / rad, (y - (r.y + rad)) / rad);
  }
  // a finger holds {key} or {dpad: bits} or nothing
  press(id, x, y) {
    const key = this.keyAt(x, y);
    if (key) this.fingers.set(id, { key });
    else if (this.dpadFinger === null && has(this.rects.Dpad, x, y, GROW)) { this.dpadFinger = id; this.fingers.set(id, { dpad: this.dirAt(x, y) }); }
    else this.fingers.set(id, {});
    return this.mask();
  }
  move(id, x, y) {
    const f = this.fingers.get(id);
    if (!f) return this.mask();
    this.fingers.set(id, id === this.dpadFinger ? { dpad: this.dirAt(x, y) } : this.keyAt(x, y) ? { key: this.keyAt(x, y) } : {});
    return this.mask();
  }
  lift(id) {
    if (id === this.dpadFinger) this.dpadFinger = null;
    this.fingers.delete(id);
    return this.mask();
  }
  releaseAll() { this.fingers.clear(); this.dpadFinger = null; return 0; }
  mask() {
    let m = 0;
    for (const f of this.fingers.values()) m |= f.key ? KEYS[f.key] : f.dpad || 0;
    return m;
  }
}

// The keys message: [1][mask lo][mask hi][seq lo][seq hi]
export function encodeKeys(mask, seq) {
  return new Uint8Array([1, mask & 0xff, (mask >> 8) & 0x03, seq & 0xff, (seq >> 8) & 0xff]);
}

// Decides when to send: on every change at once, and again when KEEPALIVE_MS passed since the last send (the host releases on silence)
export class Sender {
  constructor() { this.mask = 0; this.seq = 0; this.last = -Infinity; }
  change(mask, now) { // -> the message to send now, or null when nothing changed
    if (mask === this.mask) return null;
    this.mask = mask;
    this.seq = (this.seq + 1) & 0xffff;
    this.last = now;
    return encodeKeys(mask, this.seq);
  }
  tick(now) { // -> the keepalive when due, else null
    if (now - this.last < KEEPALIVE_MS) return null;
    this.last = now;
    return encodeKeys(this.mask, this.seq);
  }
  reset() { this.mask = 0; }
}

// The first message. A token (link), a typed code, or the key the host gave this phone to remember it (Home Screen icon)
export function hello({ token = '', code = '', key = '', ua = '' }) {
  return JSON.stringify({ t: 'hello', token, code: code.toUpperCase(), key, ua });
}

// Which credential to try: the link's token first, then a remembered key, then a typed code; '' = ask for the code
export function credential({ token, key, code }) {
  if (token) return 'token';
  if (key) return 'key';
  if (code) return 'code';
  return '';
}

// Reconnect delay (ms) after the nth failed try in a row: quick at first, then every 3 s
export function backoff(n) { return Math.min(3000, 400 * 2 ** Math.min(n, 4)); }

// Page strings: the page has no access to the host's string table, so it carries every app language itself (English is the base)
export const TEXT = {
  en: { play: 'Tap to play', code: 'Type the 4-character code shown on the computer.', join: 'Join', bad: 'That link or code is not valid any more. Type the code shown now.', wait: 'Too many wrong codes. Wait %d s, then type the code shown now.', lost: 'Connection lost. Reconnecting...', conn: 'Connected', full: 'Another phone is already playing on this seat. Close its page, or press Disconnect phone on the computer (Settings > Controls > Controller) and scan again.', note: 'Add this page to the Home Screen to open it as an app.' },
  es: { play: 'Toca para jugar', code: 'Escribe el código de 4 caracteres que muestra el ordenador.', join: 'Unirse', bad: 'Ese enlace o código ya no vale. Escribe el código que se muestra ahora.', wait: 'Demasiados códigos erróneos. Espera %d s y escribe el código que se muestra ahora.', lost: 'Conexión perdida. Reconectando...', conn: 'Conectado', full: 'Otro móvil ya juega en este puesto. Cierra su página, o pulsa Desconectar el móvil en el ordenador (Ajustes > Controles > Mando) y vuelve a escanear.', note: 'Añade esta página a la pantalla de inicio para abrirla como una app.' },
  fr: { play: 'Touchez pour jouer', code: "Saisissez le code à 4 caractères affiché sur l'ordinateur.", join: 'Rejoindre', bad: "Ce lien ou ce code n'est plus valable. Saisissez le code affiché maintenant.", wait: 'Trop de codes erronés. Attendez %d s, puis saisissez le code affiché.', lost: 'Connexion perdue. Reconnexion...', conn: 'Connecté', full: "Un autre téléphone joue déjà à cette place. Fermez sa page, ou appuyez sur Déconnecter le téléphone sur l'ordinateur (Réglages > Commandes > Manette) et scannez de nouveau.", note: "Ajoutez cette page à l'écran d'accueil pour l'ouvrir comme une app." },
  de: { play: 'Zum Spielen tippen', code: 'Gib den 4-stelligen Code ein, den der Computer zeigt.', join: 'Beitreten', bad: 'Dieser Link oder Code gilt nicht mehr. Gib den jetzt angezeigten Code ein.', wait: 'Zu viele falsche Codes. Warte %d s und gib dann den angezeigten Code ein.', lost: 'Verbindung verloren. Verbinde neu...', conn: 'Verbunden', full: 'Auf diesem Platz spielt schon ein anderes Handy. Schließe dessen Seite oder drücke am Computer Handy trennen (Einstellungen > Steuerung > Controller) und scanne erneut.', note: 'Füge diese Seite zum Home-Bildschirm hinzu, um sie als App zu öffnen.' },
  it: { play: 'Tocca per giocare', code: 'Digita il codice di 4 caratteri mostrato dal computer.', join: 'Entra', bad: 'Questo link o codice non è più valido. Digita il codice mostrato ora.', wait: 'Troppi codici errati. Attendi %d s, poi digita il codice mostrato ora.', lost: 'Connessione persa. Riconnessione...', conn: 'Connesso', full: 'Un altro telefono sta già giocando in questo posto. Chiudi la sua pagina, oppure premi Disconnetti il telefono sul computer (Impostazioni > Controlli > Controller) e scansiona di nuovo.', note: 'Aggiungi questa pagina alla schermata Home per aprirla come app.' },
  ru: { play: 'Нажмите, чтобы играть', code: 'Введите код из 4 символов, который показан на компьютере.', join: 'Войти', bad: 'Эта ссылка или код больше не действует. Введите код, который показан сейчас.', wait: 'Слишком много неверных кодов. Подождите %d с и введите код, который показан сейчас.', lost: 'Связь потеряна. Подключаемся заново...', conn: 'Подключено', full: 'На этом месте уже играет другой телефон. Закройте его страницу или нажмите «Отключить телефон» на компьютере (Настройки > Управление > Геймпад) и отсканируйте код снова.', note: 'Добавьте эту страницу на главный экран, чтобы открывать её как приложение.' },
  pt: { play: 'Toque para jogar', code: 'Digite o código de 4 caracteres mostrado no computador.', join: 'Entrar', bad: 'Esse link ou código não vale mais. Digite o código mostrado agora.', wait: 'Códigos errados demais. Espere %d s e digite o código mostrado agora.', lost: 'Conexão perdida. Reconectando...', conn: 'Conectado', full: 'Outro celular já está jogando neste lugar. Feche a página dele, ou toque em Desconectar celular no computador (Configurações > Controles > Controle) e escaneie de novo.', note: 'Adicione esta página à tela inicial para abri-la como um app.' },
  pl: { play: 'Dotknij, aby grać', code: 'Wpisz 4-znakowy kod widoczny na komputerze.', join: 'Dołącz', bad: 'Ten link lub kod już nie działa. Wpisz kod, który widać teraz.', wait: 'Za dużo błędnych kodów. Poczekaj %d s i wpisz kod, który widać teraz.', lost: 'Utracono połączenie. Łączenie ponownie...', conn: 'Połączono', full: 'Na tym miejscu gra już inny telefon. Zamknij jego stronę albo naciśnij Odłącz telefon na komputerze (Ustawienia > Sterowanie > Kontroler) i zeskanuj ponownie.', note: 'Dodaj tę stronę do ekranu głównego, aby otwierać ją jak aplikację.' },
  tr: { play: 'Oynamak için dokun', code: 'Bilgisayarda görünen 4 karakterlik kodu yaz.', join: 'Katıl', bad: 'Bu bağlantı veya kod artık geçerli değil. Şu anda görünen kodu yaz.', wait: 'Çok fazla yanlış kod. %d sn bekle, sonra şu anda görünen kodu yaz.', lost: 'Bağlantı koptu. Yeniden bağlanılıyor...', conn: 'Bağlandı', full: 'Bu yerde zaten başka bir telefon oynuyor. Onun sayfasını kapat ya da bilgisayarda Telefonu ayır düğmesine bas (Ayarlar > Kontroller > Kontrolcü) ve yeniden tara.', note: 'Uygulama gibi açmak için bu sayfayı ana ekrana ekle.' },
  id: { play: 'Ketuk untuk bermain', code: 'Ketik kode 4 karakter yang tampil di komputer.', join: 'Gabung', bad: 'Tautan atau kode itu sudah tidak berlaku. Ketik kode yang tampil sekarang.', wait: 'Terlalu banyak kode salah. Tunggu %d dtk, lalu ketik kode yang tampil sekarang.', lost: 'Koneksi terputus. Menyambung lagi...', conn: 'Tersambung', full: 'Ponsel lain sudah bermain di tempat ini. Tutup halamannya, atau tekan Putuskan ponsel di komputer (Pengaturan > Kontrol > Controller) lalu pindai lagi.', note: 'Tambahkan halaman ini ke layar utama untuk membukanya seperti aplikasi.' },
  ko: { play: '눌러서 플레이하기', code: '컴퓨터에 표시된 4자리 코드를 입력해 주세요.', join: '참가', bad: '이 링크나 코드는 더 이상 쓸 수 없어요. 지금 표시된 코드를 입력해 주세요.', wait: '틀린 코드를 너무 많이 입력했어요. %d초 기다린 뒤 지금 표시된 코드를 입력해 주세요.', lost: '연결이 끊겼어요. 다시 연결하는 중...', conn: '연결됨', full: '이 자리에서는 이미 다른 휴대폰이 플레이 중이에요. 그 휴대폰의 페이지를 닫거나, 컴퓨터에서 휴대폰 연결 끊기를 누른 뒤(설정 > 조작 > 컨트롤러) 다시 스캔해 주세요.', note: '이 페이지를 홈 화면에 추가하면 앱처럼 열 수 있어요.' },
};
export function text(lang) {
  const c = String(lang || 'en').slice(0, 2).toLowerCase();
  return TEXT[c === 'in' ? 'id' : c] || TEXT.en; // "in": old Android's code for Indonesian
}
