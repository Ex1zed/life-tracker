const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const vm = require('node:vm');

const key = 'a'.repeat(64);
const props = new Map([['MAIL_KEY', key], ['MAIL_DAILY_LIMIT', '6']]);
let now = 1760000000;
let remaining = 20;
let refuse = false;
const outbox = [];
const digest = (payload, secret) => crypto.createHmac('sha256', secret).update(payload).digest();
const context = {
  Date: {now: () => now*1000},
  Utilities: {
    Charset: {UTF_8: 'utf8'}, computeHmacSha256Signature: digest,
    base64Decode: encoded => Buffer.from(encoded, 'base64'),
    newBlob: (bytes, type, name) => ({bytes, type, name}),
  },
  PropertiesService: {getScriptProperties: () => ({
    getProperty: k => props.get(k), setProperty: (k,v) => props.set(k,v),
  })},
  LockService: {getScriptLock: () => ({waitLock() {}, releaseLock() {}})},
  MailApp: {getRemainingDailyQuota: () => remaining, sendEmail(mail) {
    if (refuse) throw Error('mock quota');
    outbox.push(mail);
  }},
  ContentService: {MimeType: {JSON: 'JSON'}, createTextOutput: text => ({setMimeType: () => JSON.parse(text)})},
};
vm.runInNewContext(fs.readFileSync(__dirname + '/Code.gs', 'utf8'), context);
function envelope(to = 'one@example.ru', subject = 'Life Tracker: код входа', body = 'Разовый код') {
  const nonce = crypto.randomBytes(16).toString('hex');
  const payload = JSON.stringify([now, nonce, to, subject, body]);
  return {payload, signature: digest(payload,key).toString('hex')};
}
function run(message) {
  return context.doPost({postData: {contents: JSON.stringify(message)}});
}
const valid = envelope(undefined, undefined, 'Код входа в Life Tracker: 012345\n\n<img src=x onerror=alert(1)>');
assert.equal(run({...valid,signature: '0'.repeat(64)}).sent, undefined);
assert.equal(run(envelope('one@example.ru,other@example.com')).sent, undefined);
assert.ok(run(envelope('', 'health', '')).ready);
assert.equal(outbox.length,0);
assert.ok(run(valid).sent);
assert.equal(outbox[0].body, JSON.parse(valid.payload)[4]);
assert.match(outbox[0].htmlBody, /012345/);
assert.match(outbox[0].htmlBody, /КОД/);
assert.match(outbox[0].htmlBody, /10 минут/);
assert.match(outbox[0].htmlBody, /#FFFEFA/);
assert.match(outbox[0].htmlBody, /#FFF0D9/);
assert.match(outbox[0].htmlBody, /Используйте код, чтобы войти в приложение\./);
assert.doesNotMatch(outbox[0].htmlBody, /onerror|https?:/);
assert.equal(outbox[0].inlineImages.lifeTrackerMark.type, 'image/png');
assert.equal(context.escapeHtml('<"&\'>'), '&lt;&quot;&amp;&#39;&gt;');
assert.equal(run(valid).sent,undefined);
assert.ok(run(envelope('two@example.com','Life Tracker — Итоги недели')).sent);
remaining=0;
assert.equal(run(envelope()).sent,undefined);
assert.equal(run(envelope('', 'health','')).ready,undefined);
remaining=20;
assert.equal(outbox[1].htmlBody, undefined);
for (const [subject, wording] of [
  ['подтверждение почты', 'Используйте код, чтобы подтвердить почту.'],
  ['восстановление пароля', 'Используйте код, чтобы восстановить доступ.'],
]) {
  const text = 'Код: 00123456\n\nКод действует 10 минут.';
  assert.ok(run(envelope(undefined, 'Life Tracker: ' + subject, text)).sent);
  const mail = outbox.at(-1);
  assert.equal(mail.subject, 'Life Tracker: ' + subject);
  assert.equal(mail.body, text);
  assert.match(mail.htmlBody, /00123456/);
  assert.match(mail.htmlBody, /КОД/);
  assert.match(mail.htmlBody, /10 минут/);
  assert.match(mail.htmlBody, /#FFF0D9/);
  assert.ok(mail.htmlBody.includes(wording));
  assert.match(mail.htmlBody, /Если вы не запрашивали код, ничего делать не нужно\./);
}
assert.ok(run(envelope(undefined, undefined, 'Код: <script>')).sent);
assert.equal(outbox.at(-1).htmlBody, undefined);
assert.equal(run(envelope()).sent,undefined);
now+=61;
refuse=true;
const failed=envelope();
assert.equal(run(failed).sent,undefined);
refuse=false;
assert.equal(run(failed).sent,undefined);
assert.equal(run(envelope()).sent,undefined);
assert.equal(outbox.length,5);
now+=86400;
assert.ok(run(envelope()).sent);
assert.equal(outbox.length,6);
