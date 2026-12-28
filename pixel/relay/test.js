// Runs Code.gs against stand-ins for Google's services:  node pixel/relay/test.js
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const T0 = Date.UTC(2026, 11, 22, 14, 0) / 1000;
const g = { now: T0, props: {}, cache: {}, triggers: [], locked: 0, logs: [], feeds: {}, calendars: [] };
const date = (s) => new Date(s * 1000);
const event = (o) => ({
  getId: () => o.id, getTitle: () => o.title, isAllDayEvent: () => !!o.allDay,
  getStartTime: () => date(o.start), getEndTime: () => date(o.end),
  getAllDayStartDate: () => { assert(o.allDay); return date(o.start); },
  getAllDayEndDate: () => { assert(o.allDay); return date(o.end); },
  getMyStatus: () => o.status || 'OWNER',
});
// Drive, as far as a script sees it that may only touch its own files
const drive = { files: [], made: 0, down: false };
const Drive = { Files: {
  create: (meta, blob) => {
    if (drive.down) throw new Error('down');
    const f = { ...meta, id: 'f' + drive.made++, text: blob && blob.text, trashed: false };
    drive.files.push(f);
    return { id: f.id };
  },
  list: ({ q, orderBy }) => {
    const inside = (/^'(\w+)' in parents/.exec(q) || [])[1];
    const name = (/name = '([^']+)'/.exec(q) || [])[1];
    const files = drive.files.filter((f) => !f.trashed && (inside ? (f.parents || []).includes(inside) : f.name === name));
    if (orderBy) files.sort((a, b) => (a.name < b.name ? 1 : -1));
    return { files };
  },
  get: (id) => {
    const f = drive.files.find((x) => x.id === id);
    const all = [f, ...drive.files.filter((x) => (f.parents || []).includes(x.id))].flatMap((x) => x.sharedWith || []);
    return { shared: all.length > 0, permissions: [{ type: 'user', role: 'owner' }, ...all] };
  },
  remove: (id) => { drive.files.splice(drive.files.findIndex((f) => f.id === id), 1); },
} };
const props = {
  getProperty: (k) => (k in g.props ? g.props[k] : null),
  getProperties: () => ({ ...g.props }),
  setProperty: (k, v) => {
    assert.strictEqual(typeof v, 'string');
    assert(Buffer.byteLength(v) <= 9 * 1024, k + ' is over the 9 KB limit');
    g.props[k] = v;
  },
  setProperties: (o) => Object.entries(o).forEach(([k, v]) => props.setProperty(k, v)),
  deleteProperty: (k) => { delete g.props[k]; },
};
class FakeDate extends Date { static now() { return g.now * 1000; } }
const el = (xml) => ({
  getChild: () => el(xml),
  getChildren: () => (xml.match(/<item>.*?<\/item>/gs) || []).map(el),
  getChildText: (t) => { const m = xml.match(new RegExp(`<${t}>(.*?)</${t}>`, 's')); return m && m[1]; },
});
const ctx = vm.createContext({
  Date: FakeDate,
  console: { log: (s) => g.logs.push(s), warn: (s) => g.logs.push(s) },
  PropertiesService: { getScriptProperties: () => props },
  CacheService: { getScriptCache: () => ({
    get: (k) => (g.cache[k] && g.cache[k].until > g.now ? g.cache[k].v : null),
    put: (k, v, s) => { g.cache[k] = { v, until: g.now + s }; },
  }) },
  LockService: { getScriptLock: () => ({
    waitLock: () => { assert.strictEqual(g.locked, 0); g.locked = 1; }, releaseLock: () => { g.locked = 0; },
  }) },
  ScriptApp: {
    getProjectTriggers: () => g.triggers.map((f) => ({ getHandlerFunction: () => f })),
    deleteTrigger: (t) => { g.triggers.splice(g.triggers.indexOf(t.getHandlerFunction()), 1); },
    newTrigger: (f) => ({ timeBased: () => ({ everyHours: () => ({ create: () => g.triggers.push(f) }) }) }),
  },
  CalendarApp: { getAllCalendars: () => g.calendars, GuestStatus: { NO: 'NO' } },
  ContentService: { MimeType: { JSON: 'json' }, createTextOutput: (s) => ({ setMimeType: () => JSON.parse(s) }) },
  Utilities: {
    DigestAlgorithm: { SHA_256: 'sha256' }, base64Encode: (b) => b.toString('base64'),
    computeDigest: (a, t) => require('crypto').createHash(a).update(t).digest(),
    newBlob: (text) => ({ text }), getUuid: () => require('crypto').randomUUID(), formatDate: (d) => d.toISOString().slice(0, 10),
  },
  Drive,
  Session: { getScriptTimeZone: () => 'UTC' },
  UrlFetchApp: { fetch: (u) => { if (!g.feeds[u]) throw new Error('down'); return { getContentText: () => g.feeds[u] }; } },
  XmlService: { parse: (x) => ({ getRootElement: () => el(x) }) },
});
vm.runInContext(fs.readFileSync(path.join(__dirname, 'Code.gs'), 'utf8'), ctx);

const get = (o = {}) => ctx.doGet({ parameter: { key: g.props.KINDLE_KEY, ...o } });
const post = (o) => ctx.doPost({ postData: { contents: JSON.stringify({ key: g.props.PHONE_KEY, ...o }) } });
const msg = (id, o = {}) => ({ id, box: 'c2VhbGVk', at: g.now - 60, ...o });
const redeem = (pair) => ctx.doPost({ postData: { contents: JSON.stringify({ pair }) } });
const code = () => g.logs[g.logs.length - 1].match(/\d{8}$/)[0];
const rss = (...links) => links.map((l) => `<item><title>T ${l}</title><link>${l}</link></item>`).join('');
const same = (a, b) => assert.deepStrictEqual(JSON.parse(JSON.stringify(a)), b);

// Nothing works before setup, not even an empty key
assert.strictEqual(ctx.doGet({ parameter: {} }).error, 'key');
assert.strictEqual(ctx.doGet().error, 'key');
g.feeds['https://www.quantamagazine.org/feed/'] = rss('https://q/1', 'https://q/2');
g.feeds['https://aeon.co/feed.rss'] = rss('https://aeon.co/videos/x', 'https://aeon.co/essays/a');
ctx.setup(); ctx.setup();
same(g.triggers, ['hourly']);

// A code gives the keys once; before that there are none
assert(!g.props.KINDLE_KEY && !g.props.PHONE_KEY);
const keys = redeem(code());
assert(/^[0-9a-f]{32}$/.test(keys.kindle) && /^[0-9a-f]{32}$/.test(keys.phone) && keys.kindle !== keys.phone);
assert.strictEqual(redeem(code()).error, 'expired');
// Five wrong tries, or ten minutes, and it's gone, even for the right code
ctx.pair();
for (let i = 0; i < 5; i++) assert.strictEqual(redeem('0000000' + i).error, 'code');
assert.strictEqual(redeem(code()).error, 'expired');
ctx.pair();
for (let i = 0; i < 9; i++) assert.strictEqual(redeem('junk' + i).error, 'code'); // not a try
g.now += 601;
assert.strictEqual(redeem(code()).error, 'expired');
assert.strictEqual(g.props.KINDLE_KEY, keys.kindle); // failed tries change nothing

// Each key does only its own job
assert.strictEqual(ctx.doGet({ parameter: { key: g.props.PHONE_KEY } }).error, 'key');
assert.strictEqual(post({ key: g.props.KINDLE_KEY, needs: [] }).error, 'key');
assert.strictEqual(ctx.doPost({ postData: { contents: 'not json' } }).error, 'key');
assert.strictEqual(post({}).error, 'needs');

// Messages: newest first, dealt with on the phone = gone, bad ones refused
post({ waiting: 14, needs: [msg('a', { at: g.now - 600 }), msg('b'), msg('bad id!'), msg('c', { box: '<b>' }), msg('e', { box: 7 }), msg('f', { at: 'x' }), msg('g', { at: g.now + 9999 }), msg('old', { at: g.now - 90000 })] });
let q = get();
same(q.needs.map((m) => m.id), ['b', 'a']);
assert.strictEqual(q.waiting, 14);
assert.strictEqual(q.phone_at, g.now);
post({ waiting: 2, needs: [msg('a', { at: g.now - 600 })] });
same(get().needs.map((m) => m.id), ['a']);

// Done on the Kindle: gone, and the phone can't bring it back
same(get({ done: 'a,../x' }).needs, []);
post({ waiting: 2, needs: [msg('a'), msg('d')] });
same(get().needs.map((m) => m.id), ['d']);

// Deleted after 24 hours, by the hourly run alone
g.now += 86400;
ctx.hourly();
assert(!Object.keys(g.props).some((k) => k.startsWith('m_')));
assert.strictEqual(g.props.done, '{}');

// Too many, too long, too big
post({ needs: Array.from({ length: 15 }, (_, i) => msg('n' + i, { box: 'A'.repeat(i === 3 ? 4001 : 4000), at: g.now - i })) });
let r = get();
assert.strictEqual(r.needs.length, 10);
assert(!r.needs.some((m) => m.id === 'n3'));
same(r.needs[0], { id: 'n0', at: g.now, box: 'A'.repeat(4000) });
assert.strictEqual(post({ needs: [msg('z', { box: 'A'.repeat(100001) })] }).error, 'key');

// Calendar: ticked calendars only, no declined events or doubles, soonest first
const shared = event({ id: 'x', title: 'Dentist', start: g.now + 3600, end: g.now + 7200 });
g.cache = {};
g.calendars = [
  { isSelected: () => true, isHidden: () => false, getEvents: () => [
    event({ id: 'late', title: 'Dinner', start: g.now + 30000, end: g.now + 33000 }), shared,
    event({ id: 'no', title: 'Declined', start: g.now + 60, end: g.now + 90, status: 'NO' }),
    event({ id: 'day', title: 'Trip', start: g.now - 3600, end: g.now + 80000, allDay: true })] },
  { isSelected: () => true, isHidden: () => false, getEvents: () => [shared] },
  { isSelected: () => false, isHidden: () => false, getEvents: () => { throw new Error('not ticked'); } },
];
same(get().events.map((e) => [e.title, e.all_day]), [['Trip', true], ['Dentist', false], ['Dinner', false]]);
g.calendars = [];
g.now += 200;
assert.strictEqual(get().events.length, 3); // from the cache
g.now += 200;
assert.strictEqual(get().events.length, 0);

// One article a day, never the same twice, never a video; a dead site is no problem
delete g.props.read; delete g.props.seen;
const picks = [];
for (let i = 0; i < 5; i++) { g.now += 86400; ctx.hourly(); ctx.hourly(); picks.push(get().read.url); }
assert.strictEqual(new Set(picks).size, 3, picks.join()); // three are new; then the last one stays
assert(picks.every((u) => !u.includes('/videos/')));
g.feeds = {};
g.now += 86400;
ctx.hourly();
assert(get().read.url);

// Your own reading list: links only, whatever the export escapes, and sent once per version
assert.strictEqual(get().list, undefined);
const DOC = 'https://docs.google.com/document/d/1_abcdefghijklmnopqrstuvwxyz/export?format=md';
g.props.READING_LIST = 'https://docs.google.com/document/d/1_abcdefghijklmnopqrstuvwxyz/edit?usp=sharing';
assert.strictEqual(get().list, undefined); // the doc isn't shared
g.feeds[DOC] = '| 6 Dec | • \\["Was \\*He\\* Right"\\](https://a.com/p/right) — Ann, \\*Being\\*• \\["Blurry"\\]([https://b.com/x_y](https://b.com/x_y)) — Kevin Blake• "No link" — X |\n'
  + '[Plain](http://c.com/a_(b)) - *Mag*\n[Again](https://a.com/p/right)\n[Front page](https://d.com/)\n[Bad](javascript:alert(1))\n';
let l = get().list;
same(l.items, [['Was *He* Right', 'https://a.com/p/right', 'Being'], ['Blurry', 'https://b.com/x_y', 'Kevin Blake'], ['Plain', 'https://c.com/a_(b)', 'Mag']]);
assert(/^\w{12}$/.test(l.v));
assert.strictEqual(get({ list: l.v }).list, undefined);
g.feeds[DOC] += '[New](https://e.com/new)\n';
ctx.hourly();
same(get({ list: l.v }).list.items[3], ['New', 'https://e.com/new', '']);
delete g.feeds[DOC];
ctx.hourly();
assert.strictEqual(get().list.items.length, 4); // unreachable: the last one stays

// The Kindle's logs: only with its own key, one file each, not too often, not too many
const log = (o = {}) => ctx.doPost({ postData: { contents: JSON.stringify({ key: g.props.KINDLE_KEY, v: 2, log: 'line 1\nline 2', ...o }) } });
const reports = () => drive.files.filter((f) => f.text && !f.trashed);
assert.strictEqual(log({ key: g.props.PHONE_KEY }).error, 'key');
assert.strictEqual(log({ key: undefined }).error, 'key');
assert.strictEqual(log({ log: '' }).error, 'size');
assert.strictEqual(log({ log: 'x'.repeat(100001) }).error, 'size');
assert.strictEqual(log({ v: undefined }).error, 'old');
assert.strictEqual(drive.files.length, 0);
drive.down = true;
assert.strictEqual(log().error, 'drive');
drive.down = false;
same(log({ log: 'line\n'.repeat(19000) }), { saved: true });
assert(/^kindle-log 20\d\d-\d\d-\d\d \d{4}\.txt$/.test(reports()[0].name) && reports()[0].text.endsWith('line\n'));
assert.strictEqual(log().error, 'soon');
for (let i = 0; i < 34; i++) { g.now += 86400; same(log({ log: 'day ' + i }), { saved: true }); }
assert.strictEqual(reports().length, 14);
assert(reports().some((f) => f.text.endsWith('day 33')) && !reports().some((f) => f.text.endsWith('day 19')));
assert.strictEqual(drive.files.filter((f) => f.name === 'Kindle logs').length, 1);

// A shared folder, by link or with a person, gets nothing more; private again, it does
const folder = drive.files.find((f) => f.name === 'Kindle logs');
for (const who of [{ type: 'anyone', role: 'reader' }, { type: 'user', role: 'reader' }]) {
  g.now += 86400;
  folder.sharedWith = [who];
  assert.strictEqual(log({ log: 'secret' }).error, 'shared');
  assert(!drive.files.some((f) => /secret/.test(f.text || '')));
}
folder.sharedWith = [];
same(log(), { saved: true });

// Connecting again locks the old keys out and drops the old messages
post({ needs: [msg('left')] });
const lost = g.props.KINDLE_KEY;
ctx.pair();
redeem(code());
assert.strictEqual(ctx.doGet({ parameter: { key: lost } }).error, 'key');
same(get().needs, []);
ctx.disconnectAll();
assert.strictEqual(ctx.doGet({ parameter: { key: undefined } }).error, 'key');
assert.deepStrictEqual(Object.keys(g.props).sort(), ['READING_LIST', 'read', 'seen']);
ctx.pair();
redeem(code());

// No key was ever logged
assert(!/[0-9a-f]{32}/.test(g.logs.join()));
console.log('relay: all good');
module.exports = { ctx, g }; // for trying the script behind a real web server
