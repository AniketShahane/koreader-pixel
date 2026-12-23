# Quiet: only the messages that need you, on your Kindle

A small Android app (14 and up). It reads your notifications, picks the few that
need you, and sends them sealed to the Kindle's dashboard. Everything else stays
on the phone and is only counted.

## How it decides

1. **Never sent anywhere:** login codes, and anything Android marked as sensitive.
2. **Shown:** people and apps you chose, priority conversations, missed calls,
   money warnings ("was this you?"), deliveries today, changed flights, and
   messages to you that sound urgent.
3. **Counted only:** promotions, social apps, group chats, small talk ("ok", 😂), the rest.
4. **Unclear messages to you:** shown, or, if you give the app a Claude API key, Claude decides.

**Sorting** lists what came in with the reason, and lets you change it.

## What keeps it private

| Where | What it can see |
|---|---|
| Phone | Everything, in memory only. No message is ever saved or logged |
| Google script | Sealed text, a random name per message, its time, and how many others wait |
| Home Wi-Fi, while pairing | Sealed noise |
| Kindle | The messages shown, for a day at most |
| Claude (optional) | The text of an unclear message, without the sender's name, numbers, links and addresses |

- **Sealed** means AES-256-GCM with a random key made on the phone. Only the Kindle gets a copy,
  over your own Wi-Fi, locked with a 16-character code that lives as long as the screen it's on.
- Keys are stored encrypted by a key inside the phone's security chip, and left out of backups.
- Only encrypted connections, only to Google's script address (and Anthropic, if you turn Claude on).
- Money, passwords and health never go to Claude. It can answer only yes or no, so a message
  can't trick it into anything else. At most 60 questions a day.
- Screenshots, and other apps drawing on top, are blocked.

What it can't protect: someone holding your unlocked phone, or your Kindle, which has no lock.
Turn on **Hide message text until tapped** there if that matters. If either is lost, run
`disconnectAll` in the Google script.

Names inside a message ("tell Sam…") are not recognised, so Claude would see those. The rules know English only.

## Battery

It never polls. Android wakes it when a notification arrives, most are dealt with in
memory, and only an important change uses the network. Twice a day it says "still here".

## Build

`./gradlew :app:testDebugUnitTest :app:assembleRelease`. The APK is unsigned: sign it with a
key of your own, and never commit that key.
