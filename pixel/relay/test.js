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
  Utilities: { getUuid: () => require('crypto').randomUUID(), formatDate: (d) => d.toISOString().slice(0, 10) },
  Session: { getScriptTimeZone: () => 'UTC' },
  UrlFetchApp: { fetch: (u) => { if (!g.feeds[u]) throw new Error('down'); return { getContentText: () => g.feeds[u] }; } },
  XmlService: { parse: (x) => ({ getRootElement: () => el(x) }) },
});
vm.runInContext(fs.readFileSync(path.join(__dirname, 'Code.gs'), 'utf8'), ctx);

const get = (o = {}) => ctx.doGet({ parameter: { key: g.props.KINDLE_KEY, ...o } });
const post = (o) => ctx.doPost({ postData: { contents: JSON.stringify({ key: g.props.PHONE_KEY, ...o }) } });
const msg = (id, o = {}) => ({ id, who: 'Maya', app: 'Messages', text: 'Call me', at: g.now - 60, ...o });
const rss = (...links) => links.map((l) => `<item><title>T ${l}</title><link>${l}</link></item>`).join('');
const same = (a, b) => assert.deepStrictEqual(JSON.parse(JSON.stringify(a)), b);

// Nothing works before setup, not even an empty key
assert.strictEqual(ctx.doGet({ parameter: {} }).error, 'key');
assert.strictEqual(ctx.doGet().error, 'key');
g.feeds['https://www.quantamagazine.org/feed/'] = rss('https://q/1', 'https://q/2');
g.feeds['https://aeon.co/feed.rss'] = rss('https://aeon.co/videos/x', 'https://aeon.co/essays/a');
ctx.setup(); ctx.setup();
same(g.triggers, ['hourly']);
assert(/^[0-9a-f]{32}$/.test(g.props.KINDLE_KEY) && g.props.KINDLE_KEY !== g.props.PHONE_KEY);

// Each key does only its own job
assert.strictEqual(ctx.doGet({ parameter: { key: g.props.PHONE_KEY } }).error, 'key');
assert.strictEqual(post({ key: g.props.KINDLE_KEY, needs: [] }).error, 'key');
assert.strictEqual(ctx.doPost({ postData: { contents: 'not json' } }).error, 'key');
assert.strictEqual(post({}).error, 'needs');

// Messages: newest first, dealt with on the phone = gone, bad ones refused
post({ waiting: 14, needs: [msg('a', { at: g.now - 600 }), msg('b'), msg('bad id!'), msg('c', { who: '' }), msg('old', { at: g.now - 90000 })] });
let r = get();
same(r.needs.map((m) => m.id), ['b', 'a']);
assert.strictEqual(r.waiting, 14);
assert.strictEqual(r.phone_at, g.now);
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

// Long, wide text stays inside Google's limit and never splits an emoji
post({ needs: Array.from({ length: 30 }, (_, i) => msg('n' + i, { text: '👋🏽'.repeat(900), at: g.now - i })) });
r = get();
assert.strictEqual(r.needs.length, 10);
assert.strictEqual(r.needs[0].id, 'n0');
assert(!/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/.test(r.needs[0].text));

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

// New keys lock the old ones out
const lost = g.props.KINDLE_KEY;
ctx.resetKeys(); ctx.setup();
assert.strictEqual(ctx.doGet({ parameter: { key: lost } }).error, 'key');

// No message text in the log
assert(!g.logs.join().includes('Call me'));
console.log('relay: all good');
module.exports = { ctx, g }; // for trying the script behind a real web server
