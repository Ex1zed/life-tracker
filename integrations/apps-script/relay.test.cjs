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
  Utilities: {Charset: {UTF_8: 'utf8'}, computeHmacSha256Signature: digest},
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
const valid = envelope();
assert.equal(run({...valid,signature: '0'.repeat(64)}).sent, undefined);
assert.equal(run(envelope('one@example.ru,other@example.com')).sent, undefined);
assert.ok(run(envelope('', 'health', '')).ready);
assert.equal(outbox.length,0);
assert.ok(run(valid).sent);
assert.equal(run(valid).sent,undefined);
assert.ok(run(envelope('two@example.com','Life Tracker — Итоги недели')).sent);
remaining=0;
assert.equal(run(envelope()).sent,undefined);
assert.equal(run(envelope('', 'health','')).ready,undefined);
remaining=20;
for (let i=0; i<3; i++) assert.ok(run(envelope()).sent);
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
