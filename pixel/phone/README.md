# Quiet: only the messages that need you, on your Kindle

A small Android app (14 and up). It reads your notifications, picks the few that
need you, and sends them sealed to the Kindle's dashboard. Everything else stays
on the phone and is only counted.

## How it decides

1. **Stays on the phone:** anything that looks like a login code or password, and what Android or
   the app marked as secret. When in doubt it stays, and **Sorting** says so.
2. **Shown:** people and apps you chose, priority conversations, missed calls, money, security and safety
   warnings, changed flights and trains, someone at the door, Google Tasks at their time, emails about something urgent today, emergencies, and messages to you that sound urgent.
3. **Counted only:** promotions, social apps, parcels, calendar reminders, most email, small talk ("ok", 😂), links from unknown
   numbers, group chats that don't mean you, the rest.
4. **Other messages to you:** if you give the app a Claude API key, Claude decides. The question is always the same:
   would you regret seeing this three hours late? Without Claude, talk that can clearly wait does, and the rest is shown.

`app/src/test/resources/examples.tsv` has some 200 made-up notifications with what should happen to them.

**Sorting** lists what came in with the reason, and lets you change it.

## The log

**Sorting > Open the log** shows the last 14 days: what came in, whether it was shown or had to wait, why, and
whether it reached the Kindle. Mark what was wrong. After three times it offers the choice that helps, such as
letting an app wait. **Copy summary** gives app names, reasons and counts to tune the rules with, no people or messages.

- It stays on the phone, encrypted with a key that only the phone's security chip can unlock, and out of backups.
  Opening it takes your fingerprint or PIN.
- Of a possible login code only the app's name is kept. Silent and ongoing notifications aren't logged.
- It keeps the first 200 characters, also of messages that are deleted later in the chat app itself.
- **Delete and stop the log** removes it, and the key with it.
- It's written along with a send, or at most once an hour, so it never wakes the phone.

## What keeps it private

| Where | What it can see |
|---|---|
| Phone | Everything. Kept for 14 days in the log, locked (see below); otherwise in memory only |
| Google script | Sealed text, a random name per message, its time, and how many others wait |
| Home Wi-Fi, while pairing | Sealed noise |
| Kindle | The messages shown. After a day they are hidden, and deleted the next time it wakes or sleeps |
| Claude (optional) | The text of an unclear message, or the start of an email that sounds urgent, without the sender's name, phone numbers, links and addresses; the hour and weekday; and what you wrote about what matters to you |

- **Sealed** means AES-256-GCM with a random key made on the phone. Only the Kindle gets a copy,
  over your own Wi-Fi, locked with a 16-character code that lives as long as the screen it's on.
- Keys are stored encrypted by a key that can't leave the phone's secure hardware, and left out of backups.
- Only encrypted connections, only to Google's script address, this project's GitHub releases for updates
  (and Anthropic, if you turn Claude on).
- Messages with words about money, codes or health are kept from Claude. A list of words can't catch
  everything, so leave Claude off if that matters. It can answer only yes or no, so a message can't
  trick it into anything else. At most 60 questions a day.
- Screenshots, and other apps drawing on top, are blocked.

What it can't protect: someone holding your unlocked phone, or your Kindle, which has no lock.
Turn on **Hide message text until tapped** there if that matters. If either is lost, run
`disconnectAll` in the Google script.

Names inside a message ("tell Sam…") are not recognised, so Claude would see those. The rules know
English, apart from login codes. Work profile messages are left alone.

## Battery

It never polls. Android wakes it when a notification arrives, most are dealt with in
memory, and only an important change uses the network. Twice a day it says "still here".

## Updates

When you open the app, at most every 6 hours, it reads the newest version number from the `quiet-app`
release here. There's no check in the background. One tap downloads and installs the new version.

- The app and then Android itself check that the update is signed with the same key, and is newer.
  Someone who gets into this GitHub repository still can't put anything on your phone without that key.
- Android wants you to allow this once ("install unknown apps"). The app uses it only for itself, and Android
  would still ask you before installing anything else.
- GitHub sees your network address and that something asked for the file. Nothing else is sent.

To publish: sign the tested build, put it in `pixel/quiet-release` as `quiet.apk` with its number in `version.txt`,
and merge that. A workflow checks the signature and puts both in the release.

## Build

`./gradlew :app:testDebugUnitTest :app:assembleRelease`. The APK is unsigned: sign it with a
key of your own, and never commit that key.
