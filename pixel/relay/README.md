# Relay: calendar, messages and one good read

A small script that runs in your own Google account, for free. The phone app
([`pixel/phone`](../phone/README.md)) sends it the messages that need you, sealed
so that only your Kindle can open them. The Kindle asks it for those, your next
events and one article a day. There is no server to rent.

## Set it up (about 5 minutes, on a computer)

1. Open [script.google.com](https://script.google.com) and choose **New project**. Name it "Kindle relay".
2. Replace everything in `Code.gs` with this folder's [`Code.gs`](Code.gs).
3. In **Project Settings** (the gear), tick **Show "appsscript.json" manifest file in editor**.
   Back in the editor, replace that file with this folder's [`appsscript.json`](appsscript.json).
   Not in New York time? Change `timeZone` first, for example to `Europe/London`.
4. **Deploy > New deployment > Web app**. Execute as **Me**, access **Anyone**. Google asks for
   permission to read your calendar, fetch two websites and run every hour. It warns that
   the app isn't verified, because you are its developer: choose **Advanced**, then go on.
   Copy the address that ends in `/exec`.
5. Pick `setup` next to **Run**, and run it. The log shows a code of 8 digits.
6. In the phone app, choose **Connect Google** and give it the address and the code, within 10 minutes.

"Anyone" means anyone who has a secret key. Without one the script answers only `{"error":"key"}`.
Still, keep the address to yourself: a stranger who knows it could use up your account's daily limit.

## Good to know

- **Calendars:** it shows the ones you have ticked in Google Calendar, up to a week ahead, without events you declined.
- **Messages** are deleted when you mark them done, when they leave your phone's notifications, or after 24 hours.
  Google only ever holds sealed text, a random name, the time, and how many others are waiting.
- **Articles** come from the sites in `READS` at the top of `Code.gs`. Any RSS feed works; add its
  address to `urlFetchWhitelist` in `appsscript.json`, and to `READ_HOSTS` in `frontend/pixel/brief.lua`.
- **After changing the script:** Deploy > Manage deployments > Edit > New version. The address stays the same.
- **New phone, or the app was reinstalled?** Run `pair` for a new code. The old keys stop working once the new phone is connected.
- **Lost the Kindle or the phone?** Run `disconnectAll`. Every key stops working at once.

`node pixel/relay/test.js` checks the script without a Google account.
