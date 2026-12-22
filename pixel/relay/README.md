# Relay: calendar, messages and one good read

A small script that runs in your own Google account, for free. The Kindle asks
it for your next events, one article a day, and (once the phone app is set up)
the messages that need you. There is no server to rent.

## Set it up (about 5 minutes, on a computer)

1. Open [script.google.com](https://script.google.com) and choose **New project**. Name it "Kindle relay".
2. Replace everything in `Code.gs` with this folder's [`Code.gs`](Code.gs).
3. In **Project Settings** (the gear), tick **Show "appsscript.json" manifest file in editor**.
   Back in the editor, replace that file with this folder's [`appsscript.json`](appsscript.json).
   Not in New York time? Change `timeZone` first, for example to `Europe/London`.
4. Pick `setup` next to **Run**, and run it. Google asks for permission to read your
   calendar, fetch web pages and run every hour. It warns that the app isn't
   verified, because you are its developer: choose **Advanced**, then go on.
5. The log now shows two keys. Keep them private.
6. **Deploy > New deployment > Web app**. Execute as **Me**, access **Anyone**. Copy the address that ends in `/exec`.
7. Put one line in `koreader/dashboard_feed.txt` on the Kindle: that address, then the `?key=...` from the log.

"Anyone" means anyone who has the secret key. Without it the script answers only `{"error":"key"}`.

## Good to know

- **Calendars:** it shows the ones you have ticked in Google Calendar, up to a week ahead, without events you declined.
- **Messages** are deleted when you mark them done, when they leave your phone's notifications, or after 24 hours.
- **Articles** come from the sites in `READS` at the top of `Code.gs`. Any RSS feed works.
- **After changing the script:** Deploy > Manage deployments > Edit > New version. The address stays the same.
- **Lost the Kindle?** Run `resetKeys`, then `setup`, and use the new key.

`node pixel/relay/test.js` checks the script without a Google account.
