/**
 * The relay between your phone and the Kindle dashboard.
 *
 * It runs in your own Google account. The phone sends it the few notifications
 * that matter; the Kindle asks it for those, your next calendar events and one
 * article a day. Setup steps are in README.md next to this file.
 *
 * Privacy:
 * - Every request needs a secret key. The phone's key can only write, the
 *   Kindle's key can only read and mark messages done.
 * - A message is deleted when you mark it done, when it leaves your phone's
 *   notification shade, or after 24 hours.
 * - Nothing you receive is ever written to the script's log.
 */

/** Where the daily article comes from. `only` keeps links that contain it. */
const READS = [
  { name: 'Quanta', url: 'https://www.quantamagazine.org/feed/' },
  { name: 'Aeon', url: 'https://aeon.co/feed.rss', only: '/essays/' },
];

const HOUR = 3600;
const DAY = 24 * HOUR;
const KEEP = DAY;          // seconds a message may stay here
const MAX_NEEDS = 10;      // the Kindle shows five
const MAX_TEXT = 500;      // characters of one message
const MAX_EVENTS = 6;
const DAYS_AHEAD = 7;
const CALENDAR_CACHE = 300; // seconds

/** Run this once by hand. It makes the keys and prints them. */
function setup() {
  const props = PropertiesService.getScriptProperties();
  ['PHONE_KEY', 'KINDLE_KEY'].forEach((name) => {
    if (!props.getProperty(name)) props.setProperty(name, newKey_());
  });
  ScriptApp.getProjectTriggers()
    .filter((t) => t.getHandlerFunction() === 'hourly')
    .forEach((t) => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('hourly').timeBased().everyHours(1).create();
  hourly();
  CalendarApp.getAllCalendars(); // asks for calendar access now, not later
  console.log('Kindle: put this after your web app address:  ?key=' + props.getProperty('KINDLE_KEY'));
  console.log('Phone key:  ' + props.getProperty('PHONE_KEY'));
}

/** Lost the Kindle or the phone? Run this, then setup() again. Old keys stop working. */
function resetKeys() {
  const props = PropertiesService.getScriptProperties();
  props.deleteProperty('PHONE_KEY');
  props.deleteProperty('KINDLE_KEY');
}

/** Runs every hour: forget old messages, and find today's article. */
function hourly() {
  withLock_(() => forgetOld_(now_()));
  pickRead_(now_());
}

// ---------------------------------------------------------------- the Kindle

/** GET ?key=...&done=id,id  ->  the dashboard's data */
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
  return reply_({
    at: now,
    phone_at: phone.at,
    waiting: phone.waiting,
    needs: messages_(state),
    events: events_(now),
    read: read ? { title: read.title, url: read.url, source: read.source } : undefined,
  });
}

// ----------------------------------------------------------------- the phone

/**
 * POST { key, waiting, needs: [{ id, who, app, text, at }] }
 * `needs` is everything important on the phone right now, so a message you
 * dealt with on the phone also leaves the Kindle.
 */
function doPost(e) {
  const d = parse_(e && e.postData && e.postData.contents);
  if (!d || !allowed_(d.key, 'PHONE_KEY')) return reply_({ error: 'key' });
  if (!Array.isArray(d.needs)) return reply_({ error: 'needs' });
  const now = now_();
  const kept = withLock_(() => {
    const props = PropertiesService.getScriptProperties();
    const old = readAll_();
    const done = parse_(old.done) || {};
    const fresh = {};
    d.needs
      .filter((m) => m && goodId_(m.id) && !done[m.id] && m.who)
      .map((m) => ({
        id: m.id,
        who: cut_(m.who, 60),
        app: cut_(m.app, 30),
        text: cut_(m.text, MAX_TEXT),
        at: Math.min(Math.floor(Number(m.at)) || now, now),
      }))
      .filter((m) => now - m.at < KEEP)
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
  return Boolean(real) && key === real;
}
function reply_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
function withLock_(work) {
  const lock = LockService.getScriptLock();
  lock.waitLock(10000);
  try { return work(); } finally { lock.releaseLock(); }
}
