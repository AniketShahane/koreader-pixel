/**
 * The relay between your phone and the Kindle dashboard.
 *
 * It runs in your own Google account. The phone sends it the few notifications
 * that matter; the Kindle asks it for those, your next calendar events and one
 * article a day. Setup steps are in README.md next to this file.
 *
 * Safety:
 * - Messages arrive sealed. The key is on the phone and the Kindle only, so
 *   neither this script nor anyone who gets into it can read them.
 * - Every request needs a secret key. The phone's key can only write, the
 *   Kindle's key can only read, mark messages done and leave its logs.
 * - Keys are never shown or logged. The phone gets them once, for a code that
 *   works for ten minutes and five tries.
 * - The Kindle's logs, without messages or keys, go to a private folder "Kindle logs" in your Drive.
 *   If that folder is ever shared with anyone, nothing more is saved there.
 *   The permission for that covers only files this script made, none of your others.
 * - A message is deleted when you mark it done, when it leaves your phone's
 *   notification shade, or after 24 hours.
 */

/**
 * Your own reading list: a Google Doc with links, shared as "Anyone with the link: Viewer".
 * Put its address in Project Settings > Script properties, as READING_LIST. Without one, or
 * when everything on it is read, the daily article comes from these sites.
 * `only` keeps links that contain it.
 */
const READS = [
  { name: 'Quanta', url: 'https://www.quantamagazine.org/feed/' },
  { name: 'Aeon', url: 'https://aeon.co/feed.rss', only: '/essays/' },
];

const HOUR = 3600;
const DAY = 24 * HOUR;
const KEEP = DAY;          // seconds a message may stay here
const MAX_NEEDS = 10;      // the Kindle shows five
const MAX_BOX = 4000;      // characters of one sealed message
const MAX_POST = 100000;   // characters of one request
const PAIR_SECONDS = 600;
const PAIR_TRIES = 5;
const MAX_EVENTS = 6;
const DAYS_AHEAD = 7;
const CALENDAR_CACHE = 300; // seconds
const MAX_LIST = 400;       // articles on the reading list
const MAX_LOG = 100000;     // characters of one report from the Kindle
const LOG_GAP = 300;        // seconds between two reports
const KEEP_LOGS = 14;       // reports; older ones are deleted for good
const LOG_FOLDER = 'Kindle logs';

/** Run this once by hand. It ends with a code for the phone app. */
function setup() {
  ScriptApp.getProjectTriggers()
    .filter((t) => t.getHandlerFunction() === 'hourly')
    .forEach((t) => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('hourly').timeBased().everyHours(1).create();
  hourly();
  CalendarApp.getAllCalendars(); // asks for calendar access now, not later
  pair();
}

/**
 * Run this to connect a phone. Once it is connected, the one before stops working.
 * Lost a phone? Then run disconnectAll, which works at once.
 */
function pair() {
  // Eight digits from a random UUID, without favouring any of them
  const code = String(parseInt(newKey_().slice(0, 12), 16) % 100000000).padStart(8, '0');
  PropertiesService.getScriptProperties().setProperty('pairing',
    JSON.stringify({ code, until: now_() + PAIR_SECONDS, tries: 0 }));
  console.log('Type this code in the phone app within 10 minutes:  ' + code);
}

/** Lost the Kindle or the phone? Run this. Every key stops working at once. */
function disconnectAll() {
  const props = PropertiesService.getScriptProperties();
  withLock_(() => Object.keys(readAll_())
    .filter((k) => k !== 'read' && k !== 'seen' && k !== 'READING_LIST')
    .forEach((k) => props.deleteProperty(k)));
}

/** Runs every hour: forget old messages, find today's article, look for new ones on your list. */
function hourly() {
  withLock_(() => forgetOld_(now_()));
  pickRead_(now_());
  readingList_(true);
}

// ---------------------------------------------------------------- the Kindle

/** GET ?key=...&done=id,id&list=version  ->  the dashboard's data */
function doGet(e) {
  const p = (e && e.parameter) || {};
  if (!allowed_(p.key, 'KINDLE_KEY')) return reply_({ error: 'key' });
  const now = now_();
  const state = withLock_(() => {
    markDone_(String(p.done || '').split(',').filter(goodId_), now);
    forgetOld_(now);
    return readAll_();
  });
  const phone = parse_(state.phone) || { at: 0, waiting: 0 };
  const read = parse_(state.read);
  const list = readingList_(false);
  return reply_({
    at: now,
    phone_at: phone.at,
    waiting: phone.waiting,
    needs: messages_(state),
    events: events_(now),
    read: read ? { title: read.title, url: read.url, source: read.source } : undefined,
    // Only when the Kindle doesn't have this version yet
    list: list && list.v !== p.list ? list : undefined,
  });
}

// ----------------------------------------------------------------- the phone

/** The phone trades the code from pair() for new keys, once. */
function redeem_(code, now) {
  // Strangers get no further than this, so they can't hold the lock or fill the storage
  if (!/^\d{8}$/.test(String(code))) return { error: 'code' };
  if (!PropertiesService.getScriptProperties().getProperty('pairing')) return { error: 'expired' };
  return withLock_(() => {
    const props = PropertiesService.getScriptProperties();
    const p = parse_(props.getProperty('pairing'));
    if (!p || now > p.until || p.tries >= PAIR_TRIES) {
      props.deleteProperty('pairing');
      return { error: 'expired' };
    }
    if (String(code) !== p.code) {
      p.tries += 1;
      props.setProperty('pairing', JSON.stringify(p));
      return { error: 'code' };
    }
    props.deleteProperty('pairing');
    // A new phone means a new sealing key, so older messages can't be opened
    Object.keys(readAll_()).filter((k) => /^(m_|phone$|done$)/.test(k)).forEach((k) => props.deleteProperty(k));
    const keys = { PHONE_KEY: newKey_(), KINDLE_KEY: newKey_() };
    props.setProperties(keys);
    return { phone: keys.PHONE_KEY, kindle: keys.KINDLE_KEY };
  });
}

/**
 * POST { key, waiting, needs: [{ id, at, box }] }, or { pair: code }
 * `needs` is everything important on the phone right now, so a message you
 * dealt with on the phone also leaves the Kindle.
 */
function doPost(e) {
  const body = String((e && e.postData && e.postData.contents) || '');
  // Room for a report whose every line end takes two characters
  const d = body.length <= MAX_LOG * 1.5 ? parse_(body) : null;
  if (d && typeof d.log === 'string') return reply_(allowed_(d.key, 'KINDLE_KEY') ? saveLog_(d.log, d.v, now_()) : { error: 'key' });
  if (body.length > MAX_POST) return reply_({ error: 'key' });
  if (d && d.pair) return reply_(redeem_(d.pair, now_()));
  if (!d || !allowed_(d.key, 'PHONE_KEY')) return reply_({ error: 'key' });
  if (!Array.isArray(d.needs)) return reply_({ error: 'needs' });
  const now = now_();
  const kept = withLock_(() => {
    const props = PropertiesService.getScriptProperties();
    const old = readAll_();
    const done = parse_(old.done) || {};
    const fresh = {};
    d.needs
      .filter((m) => m && goodId_(m.id) && !done[m.id] && Number.isInteger(m.at)
        && typeof m.box === 'string' && m.box.length <= MAX_BOX && /^[A-Za-z0-9+/=]+$/.test(m.box))
      // `at` is sealed into the box too, so it must arrive on the Kindle unchanged
      .map((m) => ({ id: m.id, at: m.at, box: m.box }))
      .filter((m) => now - m.at < KEEP && m.at < now + HOUR)
      .sort((a, b) => b.at - a.at)
      .slice(0, MAX_NEEDS)
      .forEach((m) => { fresh['m_' + m.id] = JSON.stringify(m); });
    Object.keys(old)
      .filter((k) => k.startsWith('m_') && !fresh[k])
      .forEach((k) => props.deleteProperty(k));
    fresh.phone = JSON.stringify({ at: now, waiting: Math.max(0, Math.floor(Number(d.waiting)) || 0) });
    props.setProperties(fresh);
    return Object.keys(fresh).length - 1;
  });
  return reply_({ ok: true, kept });
}

// ----------------------------------------------------------- the Kindle's logs

/** Keep a report as a text file in Drive. Someone with the Kindle's key can't fill it up. */
function saveLog_(text, v, now) {
  // Version 1 cut private parts out of raw logs. Version 2 sends only a fixed list of facts.
  if (v !== 2) return { error: 'old' };
  if (!text || text.length > MAX_LOG) return { error: 'size' };
  const cache = CacheService.getScriptCache();
  return withLock_(() => {
    if (cache.get('log')) return { error: 'soon' };
    const phone = parse_(PropertiesService.getScriptProperties().getProperty('phone'));
    const about = 'relay: phone last heard ' + (phone ? Math.round((now - phone.at) / 360) / 10 + ' h ago' : 'never')
      + ', reading list ' + (cache.get('list') ? 'ok' : 'not loaded') + '\n';
    try {
      const folder = logFolder_();
      if (!private_(folder)) return { error: 'shared' };
      // The name sorts by time, in UTC
      const name = 'kindle-log ' + new Date(now * 1000).toISOString().slice(0, 16).replace('T', ' ').replace(':', '') + '.txt';
      const file = Drive.Files.create({ name, parents: [folder] }, Utilities.newBlob(about + text, 'text/plain', name));
      if (!private_(file.id)) {
        Drive.Files.remove(file.id);
        return { error: 'shared' };
      }
      cache.put('log', '1', LOG_GAP);
      const all = Drive.Files.list({
        q: "'" + folder + "' in parents and trashed = false", orderBy: 'name desc', pageSize: 100, fields: 'files(id,name)',
      }).files || [];
      all.filter((f) => /^kindle-log /.test(f.name)).slice(KEEP_LOGS)
        .forEach((f) => Drive.Files.remove(f.id));
      return { saved: true };
    } catch (err) {
      console.warn('Kindle log: ' + err);
      return { error: 'drive' };
    }
  });
}

/** Only you can open it: not shared with a person, a group or by link. When in doubt: false. */
function private_(id) {
  const f = Drive.Files.get(id, { fields: 'shared,permissions(type,role)' });
  return f.shared === false && Array.isArray(f.permissions) && f.permissions.length === 1
    && f.permissions[0].type === 'user' && f.permissions[0].role === 'owner';
}

/** The folder this script made. (It can't see any other, even one with the same name.) */
function logFolder_() {
  const type = 'application/vnd.google-apps.folder';
  const found = Drive.Files.list({
    q: "name = '" + LOG_FOLDER + "' and mimeType = '" + type + "' and trashed = false", fields: 'files(id)',
  }).files || [];
  return (found[0] || Drive.Files.create({ name: LOG_FOLDER, mimeType: type })).id;
}

/** Run this once by hand after adding the logs: it asks for the permission and leaves a first file. */
function testLog() {
  console.log(JSON.stringify(saveLog_('A test, made by hand.', 2, now_())));
}

// ------------------------------------------------------------------ messages

function messages_(state) {
  return Object.keys(state)
    .filter((k) => k.startsWith('m_'))
    .map((k) => parse_(state[k]))
    .filter(Boolean)
    .sort((a, b) => b.at - a.at);
}

/** Delete these, and remember them so the phone can't bring them back. */
function markDone_(ids, now) {
  if (!ids.length) return;
  const props = PropertiesService.getScriptProperties();
  const done = parse_(props.getProperty('done')) || {};
  ids.forEach((id) => {
    done[id] = now;
    props.deleteProperty('m_' + id);
  });
  props.setProperty('done', JSON.stringify(done));
}

function forgetOld_(now) {
  const props = PropertiesService.getScriptProperties();
  const state = readAll_();
  messages_(state)
    .filter((m) => now - m.at >= KEEP)
    .forEach((m) => props.deleteProperty('m_' + m.id));
  const done = parse_(state.done) || {};
  // A message is refused after KEEP anyway, so its "done" mark can go then too
  const live = Object.keys(done).filter((id) => now - done[id] < KEEP);
  if (live.length < Object.keys(done).length) {
    props.setProperty('done', JSON.stringify(Object.fromEntries(live.map((id) => [id, done[id]]))));
  }
}

// ------------------------------------------------------------------ calendar

/** The next few events from the calendars you have ticked in Google Calendar. */
function events_(now) {
  const cache = CacheService.getScriptCache();
  const saved = parse_(cache.get('events'));
  if (saved) return saved.filter((ev) => ev.end > now).slice(0, MAX_EVENTS);
  const from = new Date(now * 1000);
  const to = new Date((now + DAYS_AHEAD * DAY) * 1000);
  const seen = {};
  const out = [];
  CalendarApp.getAllCalendars()
    .filter((c) => c.isSelected() && !c.isHidden())
    .forEach((c) => c.getEvents(from, to).forEach((ev) => {
      if (ev.getMyStatus() === CalendarApp.GuestStatus.NO) return;
      const allDay = ev.isAllDayEvent();
      const start = seconds_(allDay ? ev.getAllDayStartDate() : ev.getStartTime());
      const end = seconds_(allDay ? ev.getAllDayEndDate() : ev.getEndTime());
      const same = ev.getId() + '@' + start; // one event in two calendars
      if (seen[same] || end <= now) return;
      seen[same] = true;
      out.push({ title: cut_(ev.getTitle() || 'Busy', 80), start, end, all_day: allDay });
    }));
  out.sort((a, b) => a.start - b.start);
  // A few spare, so the list stays full as events end
  cache.put('events', JSON.stringify(out.slice(0, MAX_EVENTS * 2)), CALENDAR_CACHE);
  return out.slice(0, MAX_EVENTS);
}

// ------------------------------------------------------------- one good read

/** Choose today's article, once a day. If no site answers, yesterday's stays. */
function pickRead_(now) {
  const props = PropertiesService.getScriptProperties();
  const today = Utilities.formatDate(new Date(now * 1000), Session.getScriptTimeZone(), 'yyyy-MM-dd');
  const old = parse_(props.getProperty('read'));
  if (old && old.day === today) return;
  const seen = parse_(props.getProperty('seen')) || [];
  const first = Math.floor(now / DAY); // a different site each day
  for (let i = 0; i < READS.length; i++) {
    const site = READS[(first + i) % READS.length];
    let items = [];
    try {
      items = rss_(UrlFetchApp.fetch(site.url).getContentText());
    } catch (err) {
      console.warn('No articles from ' + site.name + ': ' + err);
    }
    const item = items.find((a) => a.title && /^https:\/\//.test(a.url)
      && (!site.only || a.url.includes(site.only)) && !seen.includes(a.url));
    if (item) {
      props.setProperty('read', JSON.stringify({
        day: today, title: cut_(item.title, 120), url: item.url, source: site.name,
      }));
      props.setProperty('seen', JSON.stringify([item.url].concat(seen).slice(0, 40)));
      return;
    }
  }
}

/** The reading list: { v: its version, items: [[title, url, where], ...] }, or null */
function readingList_(fresh) {
  const id = (/[A-Za-z0-9_-]{25,}/.exec(
    PropertiesService.getScriptProperties().getProperty('READING_LIST') || '') || [])[0];
  if (!id) return null;
  const cache = CacheService.getScriptCache();
  const saved = parse_(cache.get('list'));
  if (saved && !fresh) return saved;
  try {
    const items = links_(UrlFetchApp.fetch(
      'https://docs.google.com/document/d/' + id + '/export?format=md').getContentText());
    if (!items.length) throw new Error('no links in it. Is it shared as "Anyone with the link"?');
    const list = { v: hash_(JSON.stringify(items)).replace(/\W/g, '').slice(0, 12), items };
    cache.put('list', JSON.stringify(list), 21600);
    return list;
  } catch (err) {
    console.warn('Reading list: ' + err);
    return saved;
  }
}

/** Every [title](address) in a text, with what follows the dash: author, *magazine* */
function links_(text) {
  const plain = text.replace(/\\([^\w\s])/g, '$1') // the export escapes [ ] ( ) *
    .replace(/\[(https?:\/\/[^\]\s]+)\]\([^)\s]*\)/g, '$1'); // an address linked to itself
  const found = /\[([^\]\n]+)\]\((https?:\/\/(?:[^\s()]|\([^\s()]*\))+)\)([^•|\n[]*)/g;
  const seen = {};
  const out = [];
  for (const [, title, address, rest] of plain.matchAll(found)) {
    const url = address.replace(/^http:/, 'https:');
    const name = cut_(title.replace(/[*_]{2,}|^\W*?["“]|["”]\W*?$/g, ''), 120);
    // A site's front page isn't an article
    if (!name || seen[url] || url.length > 500 || /^https:\/\/[^/]+\/?$/.test(url)) continue;
    seen[url] = true;
    const by = rest.replace(/^[\s—–-]+/, '');
    out.push([name, url, cut_((/\*([^*]+)\*/.exec(by) || [])[1] || by.replace(/[*_]/g, ''), 40)]);
  }
  return out.slice(0, MAX_LIST);
}

function rss_(xml) {
  return XmlService.parse(xml).getRootElement().getChild('channel').getChildren('item')
    .map((i) => ({ title: i.getChildText('title'), url: String(i.getChildText('link') || '').trim() }));
}

// -------------------------------------------------------------- small helpers

function now_() { return Math.floor(Date.now() / 1000); }
function seconds_(date) { return Math.floor(date.getTime() / 1000); }
function newKey_() { return Utilities.getUuid().replace(/-/g, ''); }
function goodId_(id) { return typeof id === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(id); }
function cut_(s, n) {
  const chars = Array.from(String(s || '').replace(/\s+/g, ' ').trim()); // never splits an emoji
  return chars.length > n ? chars.slice(0, n - 1).join('') + '…' : chars.join('');
}
function parse_(s) {
  try { return s ? JSON.parse(s) : null; } catch (err) { return null; }
}
function readAll_() { return PropertiesService.getScriptProperties().getProperties(); }
function allowed_(key, name) {
  const real = PropertiesService.getScriptProperties().getProperty(name);
  // Compare hashes, so the time it takes says nothing about the key
  return Boolean(real) && typeof key === 'string' && hash_(key) === hash_(real);
}
function hash_(s) {
  return Utilities.base64Encode(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, s));
}
function reply_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
function withLock_(work) {
  const lock = LockService.getScriptLock();
  lock.waitLock(10000);
  try { return work(); } finally { lock.releaseLock(); }
}
