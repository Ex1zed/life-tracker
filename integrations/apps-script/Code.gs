const SUBJECTS = [
  'Life Tracker: код входа',
  'Life Tracker: подтверждение почты',
  'Life Tracker: восстановление пароля',
  'Life Tracker — Итоги недели',
];

function authorizeMail() {
  return MailApp.getRemainingDailyQuota();
}

function doPost(event) {
  let result = {};
  try {
    const raw = event.postData.contents;
    if (typeof raw !== 'string' || raw.length > 12000) throw Error();
    const {payload, signature} = JSON.parse(raw);
    const props = PropertiesService.getScriptProperties();
    const key = props.getProperty('MAIL_KEY');
    if (!/^[0-9a-f]{64}$/.test(key) || !/^[0-9a-f]{64}$/.test(signature)) throw Error();
    const mac = Utilities.computeHmacSha256Signature(payload, key, Utilities.Charset.UTF_8);
    let diff = 0;
    mac.forEach((value, i) => { diff |= (value & 255) ^ parseInt(signature.slice(2*i, 2*i+2), 16); });
    if (diff !== 0) throw Error();
    const fields = JSON.parse(payload);
    if (!Array.isArray(fields) || fields.length !== 5) throw Error();
    const [ts, nonce, address, subject, text] = fields;
    if (!Number.isSafeInteger(ts) || typeof nonce !== 'string' || !/^[0-9a-f]{32}$/.test(nonce) ||
        Math.abs(ts-Math.floor(Date.now()/1000)) > 60) throw Error();
    if (subject === 'health' && address === '' && text === '' && MailApp.getRemainingDailyQuota() > 0) {
      return reply({ready: nonce});
    }
    if (typeof address !== 'string' || address.length > 255 || !/^[^\s@,;<>\u0000-\u001f]+@[^\s@,;<>\u0000-\u001f]+\.[^\s@,;<>\u0000-\u001f]+$/.test(address) ||
        !SUBJECTS.includes(subject) || typeof text !== 'string' || !text.length || text.length > 4400) throw Error();

    const lock = LockService.getScriptLock();
    lock.waitLock(2000);
    try {
      const now = Math.floor(Date.now()/1000);
      if (Math.abs(ts-now) > 60 || MailApp.getRemainingDailyQuota() < 1) throw Error();
      const recent = JSON.parse(props.getProperty('MAIL_ACTIVITY') || '[]')
        .filter(row => now - row.at < 86400);
      const effectiveDailyLimit = Number(props.getProperty('MAIL_DAILY_LIMIT') || '50');
      if (!Number.isInteger(effectiveDailyLimit) || effectiveDailyLimit < 1 ||
          effectiveDailyLimit > 80 || recent.length >= effectiveDailyLimit ||
          recent.some(row => row.nonce === nonce) ||
          recent.filter(row => now-row.at < 60).length >= 5) throw Error();
      recent.push({at: now, nonce});
      props.setProperty('MAIL_ACTIVITY', JSON.stringify(recent));
    } finally {
      lock.releaseLock();
    }
    MailApp.sendEmail({to: address, subject, body: text, name: 'Life Tracker'});
    result = {sent: nonce};
  } catch (_) {
    // No errors, secrets, recipients or message bodies in response/logs.
  }
  return reply(result);
}

function reply(result) {
  return ContentService.createTextOutput(JSON.stringify(result))
    .setMimeType(ContentService.MimeType.JSON);
}
