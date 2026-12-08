# CLAUDE.md: maxi

Everything a future session needs to keep building maxi.

## What maxi is

maxi ("maximizing") is a planner for students who also work, do clinicals or volunteer. The owner is a nursing student. It brings lectures, studying, clinicals, shifts, volunteering and life into one calendar, and aims to beat Apple Calendar, Google Calendar and Notion for this kind of student.

- **iPad version (current build):** the full digital planner, with Apple Pencil handwriting on day and week spreads, plus Study, Money and Import.
- **iPhone version (built Dec 7 2026, same `index.html`):** a lighter companion, not a copy. It turns on by screen size, so the same link and account work on both. Bottom tabs: Today, Calendar (Week/Month), a coral + (event, Snap shifts, to-do, study time), Timer, More (Study, Money, Import, labels, Settings). No spreads or handwriting on the phone.

## Where it lives

| What | Where |
|---|---|
| Live app | Claude artifact "Maxi", slug `8faee1e9-a716-40b6-885e-02005a3af6a0`, https://claude.ai/artifact/Jk58M4yPD6BpfxTG8hGrpX |
| Source | `index.html` in this repo, a single self-contained file of about 1,170 lines, plus `api/canvas.js` (Canvas feed fetcher) and `api/read-shot.js` (screenshot reader) on Vercel, with `package.json` for the Anthropic SDK |
| Plans | `ROADMAP.md` |
| Privacy & terms | `privacy.html` (www.maxicalendar.com/privacy), same text as the in-app `#privacy` view |
| Public website | Vercel project `maxi` (team `maxi-28ce`), https://maxi-calendar.vercel.app (renamed from maxi-smoky, which no longer exists). It deploys `index.html` from `main` automatically on every push. |
| Accounts and cloud saving | Supabase project `bhuiqfgqppynxzcxmskz` ("tanjorin3's Project"), table `public.planner_docs` |

The live artifact and `index.html` in this repo must stay identical.

## How to make an update

1. Edit `index.html` in this repo.
2. Test it in a headless browser (Playwright) at iPad sizes: landscape 1366×1024 and 1180×820, portrait 1024×1366 and 820×1180, and at iPhone sizes (Playwright's `iPhone 15 Pro`, `iPhone SE` and `iPhone 15 Pro landscape`). Check light and dark mode. Outside Claude the sign-in screen covers the app, so tests hide `#home,#auth` and clear `#app.inert`. The previous session took screenshots and looked at them before every publish.
3. Publish to the artifact with `publish_files` (slug above, `as: index.html`). Get `base_version` from `get_artifact` first. The artifact's capabilities (`db`, `sample` with images, `user`) are already declared and carry forward, so don't re-declare them unless you add a new one.
4. Commit and push to `main` here, so GitHub matches the live page. This also redeploys the Vercel site.
5. Tell the owner what changed in plain language, with the artifact link.

If the artifact was changed outside this repo, pull it back first with `read_file` (`paths: ["index.html"]`) and compare it to `index.html`.

## Code map (`index.html`)

- **`<head>` / CSS (lines 1–~420):** the design brief is in the comment at the top of `<style>`. Colors are CSS variables using `light-dark()`. Breakpoints: under 1100px Study and Money drop to one column, under 900px the sidebar is hidden and nav moves to a top strip (`.mnav`), under 700px the pages stack.
- **HTML:** the sidebar (`.side`) has the logo, nav, mini month and labels. The main area has the top bar (`#top`) and one `<section class="view" id="v-…">` per tab: `planner`, `study`, `money`, `import` and `prefs`. There are modals for events and labels, and a toast with Undo.
- **Script (from line ~473):**
  - Helpers: `$`, `esc`, `dk` (date key `YYYY-MM-DD`), `pd` (parse), `iso`, `addD`, `sod`, `mon`/`wkStart` (week start honors `S.settings.weekStart`), `fT` (format time), `uid`.
  - `seed()`: sample data for first launch (`sample:true`).
  - State and persistence: global `S`, `save()` (localStorage, then `pushDb()` after a delay), handwriting in `ink`, `saveInk`, `loadInk`.
  - `occ(a,b)`: expands events, including `repeat`, into occurrences in a range. Use it for anything that lists events. Repeats (Dec 8 2026) go through `reps(r,s0,a,b)`: `repeat.every` is `day`, `weekday`, `week` (or missing, for older data), `2week`, `month`, `year` or `custom` (`n`, `unit` d/w/m, `days` 0–6 for weekly). Months that lack the date are skipped (like Apple). `repeat.skip` lists dates (`YYYY-MM-DD`) removed from the series when one occurrence was moved on its own.
  - Event form Repeat is a dropdown (`#eRep`: No repeat, Every day, Every weekday, Every week, Every 2 weeks, Every month, Every year, Custom…); Custom shows `#eCust` (every N days/weeks/months, plus weekday circles `#eCd` for weeks). `repOf()` builds the object.
  - Drag (Dec 8 2026, iPad/laptop only, not on phones or while writing): on day and week spreads, hold an event (~0.4s touch, 0.18s mouse) to move it (15 min snap, other day columns too); the little curve `.grip` at the bottom stretches or shrinks it (dragging into another column makes it end on that day). Due chips in week view and chips in month view can be held and dropped on another day (`data-dropday`). A tap on the curve that doesn't move still opens the editor. Repeating events ask "Just this one" (adds to `repeat.skip` and makes a standalone copy) or "All of them" (`#rpScrim`). Every change has Undo. Rendered blocks carry `data-os` (occurrence start). The code is the `D` / `dMove` / `dApply` block before `dayRec()`.
  - Routing: the hash (`#day`, `#week`, `#month`, `#study`, `#money`, `#import`, `#prefs`) feeds `route()`, then `render()`. `go(h)` re-routes even when the hash is the same.
  - Planner: `dayView`, `weekView` (long due lists collapse with "+N more"), `monthView` (more than 3 items shows 2 plus "+N more").
  - Ink: `<canvas id="ink">`. It's Pencil-only (`pointerType==='pen'`), and fingers scroll or tap through. Floating pen button `#wTog` toggles `.writing` and the `#inkbar`. Key `inkKey()` is `d:YYYY-MM-DD` or `w:<weekStart>`.
  - Events: `openEv`, plus the label editor (`renderLabList`). The event form's label dropdown ends with "+ New label…" (`evLabOpts`); picking it shows the `#eNewLab` row (tap the dot to cycle unused colors, `nlCreate()` makes the label; Save also creates it if a name was typed).
  - Study: `EXAMY`/`BIGY` regexes choose suggestions. `trueCourse()` strips codes and sections from course labels. Nothing is planned automatically (owner's request): tapping an exam/assignment, the form's "Pick times", or a goal card calls `openPick()`, which opens the `#pkScrim` picker. `daySlots()` lists free start times per day up to the due time (it respects commitments, 30 min buffer around shift/clinical/volunteer, 10 min otherwise, settings' earliest/latest). The person taps times (session length 30m–2h), can tap "Suggest times" to preselect an even spread, and can tap an existing session to remove it. Only "Add" writes events (back-to-back picks merge) and creates the goal; `g.hours` is set to what was picked, and `goalMins()` treats `need` as studied+planned. `renderStudy()` draws the tab (study plan card first, Pomodoro second). Then the Pomodoro (`P`, `renderPomo`).
  - Money: `renderMoney()` uses `hoursBy()` and each label's `rate`. The income goal is optional (`S.settings.goalOn`).
  - Import: `readShot()` sends a screenshot to Claude via the `sample` capability and gets JSON back. `parseText()` is the paste fallback. Outside Claude (signed in on the website), `readWeb()` posts the shrunk JPEG to `api/read-shot.js` with the Supabase access token; the function checks the token with Supabase, builds the prompt itself (so it can't be used as a general Claude proxy), and calls `claude-opus-5-5` with JSON-schema output and server-side refusal fallback; if that call errors it retries once without beta features, and every Claude error is logged with `console.error` (Vercel runtime logs, kept 1 hour on Hobby). Any Claude-side error answers `failed`, so maxi falls back to on-device reading; if that fails too, the paste box opens with a clear message. Only one screenshot reads at a time (`shotBusy`, `pickShot()`; the Choose button is disabled meanwhile, and dropping several reads the first and says to add the rest one by one). `showReview()` lets the user confirm before adding. `parseICS`, `prepICS` and `runICS` import Canvas `.ics`, with one label per course by default (`courseLabel`, `shortCourse`). Canvas feed links (`getFeed`, `quietSync`) are fetched through `api/canvas.js`, a Vercel serverless function (POST the feed URL as the body; it only accepts `https://<host>/feeds/calendars/<id>.ics` and only returns VCALENDAR text, so it isn't an open proxy). Outside the Vercel site, `getFeed` calls `https://maxi-calendar.vercel.app/api/canvas`. `quietSync` re-checks the feed hourly while maxi is open.
  - Accounts (on Vercel, or anywhere outside Claude): `cloudBoot()` loads supabase-js from jsDelivr and shows the `#auth` sign-in screen (sign in, create account, forgot password, choose new password). Email and password, PKCE flow. `sbDb(uid)` wraps the `planner_docs` table in the same `collection().doc().get()/set()` shape as Claude's `db`, so `save`, `saveInk` and `loadInk` work unchanged. `startCloud(user)` wipes local data if a different person used the device before (`maxi.owner` key), then `syncDown()`. Sign out clears local data and reloads. The publishable key in the file is meant to be public; row-level security keeps every person to their own rows.
  - Home page (`#home`, website only): a scrolling tour shown before sign-in to new visitors (Planner, Study, Money, Import, then "Make it yours" showing the 12 themes). `cloudBoot()` shows it unless `hadSession()` finds a saved Supabase session, `maxi.owner`, or an auth link in the URL. Buttons with `data-auth` open sign-in or sign-up (`leaveHome`), `data-to` scrolls to a section, `/home` (rewrite in `vercel.json`) always shows the tour even when signed in (`HOME_URL`, `homeHold`; signed-in visitors get "Open my planner"), and "See how maxi works" (`#aHome`) on the sign-in card goes back. The mock-ups are plain HTML/CSS (`.mock`), not screenshots. The hero's `.hdev` cards explain iPad & laptop (full planner) versus iPhone (pocket version); the "You're on this one" badge and the phone tip switch with the same media query as `phq`.
  - `pullCloud()` runs `syncDown()` when maxi comes back to the front and every 30 seconds, skipping while a modal, input or Pencil stroke is active. `syncDown()` only pushes when the local copy is newer. Sync failures show in Settings via `syncFail()`.
  - Privacy & terms (Dec 8 2026): Settings row "Privacy & terms" (`#prefPriv`) opens the `#privacy` view (`#v-privacy`, `.legal`; on iPhone the back arrow returns to Settings). The same text is the standalone page `privacy.html`, served at `/privacy` and `/terms` (rewrites in `vercel.json`) for the App Store and linked from the sign-in card and the end of the home page. The text sits between `<!-- legal:start -->` and `<!-- legal:end -->` in both files: **change both together**, and update the "Last updated" date. Contact is the Send feedback form. The owner wants the money wording to say "right now / this version" (no ads, nothing sold), because they may add revenue later.
  - Delete account (Dec 8 2026, website only, signed in): `#delAcct` in the Account row opens `#delScrim` (type "delete" to enable the button). It calls Supabase RPC `delete_my_account()` (security definer, granted to `authenticated` only), which deletes the caller's `planner_docs`, `shot_uses`, `feedback` and `auth.users` row (FKs also cascade), then maxi signs out locally, clears local keys and goes to `/`. Apple requires this for apps with sign-up.
  - Send feedback (Dec 8 2026, website only, signed in): `#fbRow` in Settings and `#pFb` in More (both hidden until `startCloud()`, so never shown inside Claude) open `#fbScrim` (type: problem/question/comment, message, "include my email and device" checkbox). It posts to `api/feedback.js` with the Supabase token. The function takes the email from the sign-in (never from the page), saves through Supabase `send_feedback()` (security definer; limits 5 an hour and 20 a day per person; table `public.feedback`, RLS on, no direct grants), then emails the owner through Resend's API from `hello@mail.maxicalendar.com` with Reply-To set to the sender. It needs `RESEND_API_KEY` and `FEEDBACK_TO` (the owner's address, kept out of this public repo) in Vercel; without them feedback is still saved, just not emailed. `APP_V` is the app version shown in Settings > About and sent with feedback: bump it (date format) when you publish. `API` is '' on the Vercel site and maxicalendar.com (same-origin calls), else `https://www.maxicalendar.com`.
  - The `authenticated` role needs table grants (`select, insert, update, delete`) on `planner_docs`; this Supabase project doesn't grant them by default, and without them every save silently fails.
  - `fresh` is true while the planner is unsaved sample data, so a cloud copy always beats it.
  - Phone layout: `phq` (`max-width:599px`, or `max-height:499px` and `max-width:999px`, so iPhones in both orientations but never iPads) sets `PH` and `body.phone`. All phone CSS is under `.phone` at the end of `<style>`. `renderPlanner()` hands off to `pDay` (week strip, Now/Next card, schedule with free gaps, due soon, to-do), `pWeek` (agenda by day) and `pMonth` (dot grid plus the chosen day's list). `renderPhone()` runs at the end of `render()` and sets the header (`#ptop`: back, title, timer chip `#pPomo`, Today pill, Snap button) and the tabs (`#tabs`). Extra hashes: `#timer` (Study tab showing only the Pomodoro, `tmr`) and `#more` (`#v-more`; on iPad these fall back to Study and Settings). The + sheet is `#addScrim`. Swiping left or right on the page moves a day, week or month. Modals become bottom sheets. The home-screen icon is a base64 PNG `apple-touch-icon`. On the website (never in Claude or once installed), on phones and iPads, an Add to Home Screen card (`#a2hs`, moved to the top of More on phones and of Settings on iPad) gives step-by-step Safari instructions; iOS has no way to open that menu from a page (`navigator.share` never offers Add to Home Screen), so the only button is Chrome's install prompt (`bip`). There is and a red dot on the More tab (`#moreDot`) until More is opened once (`maxi.a2hsDot`; the card's × sets `maxi.a2hsHide`).
  - Launch screen (`#splash`): the icon, then "maxi" slides out, over everything until `splashDone()` runs (Claude boot, home page shown, or the first Supabase auth event), with at least 1.4s so the animation finishes and a 5s safety. This hides the brief sign-in flash for signed-in people.
  - Themes (Dec 8 2026): 12 skins (Cobalt default, Night, Sage, Blush, Lilac, Clay, Peach, Sorbet, Latte, Ocean, Sunset, Cherry; ♥ cute set Blush/Lilac/Peach/Sorbet/Latte/Cherry) stored in `S.settings.skin` and applied as `data-skin` on `<html>` by `applyTheme()` (a tiny `<head>` script applies it from localStorage before first paint, so the launch animation already matches). Each `[data-skin=x]` CSS block sets the color variables with `light-dark()`. `--side`/`--sideL`/`--sideD` is the sidebar and splash field (may be a gradient, so it can't go in `light-dark()`); `--cover` stays a solid strong color for buttons with white text; `--onc` is text on the sidebar; `--onacc` is text on the accent; `--acctext` is the accent as a text color (h3 when the accent is too light); `--tabon` is the active tab color; `--logo`/`--brandi` color the logo. Settings' `#skinGrid` swatches carry `data-skin` themselves to preview each theme; `SKINS` lists them. The home page's Make it yours mock uses the same swatches. The palettes came from the preview canvas https://claude.ai/artifact/PqsQFLcB4xzi4ewqTpt2bS.
  - Settings layout and fonts (Dec 8 2026): `#v-prefs` holds `.pgrid` with two cards: regular settings on the left, and `#persCard` "Personalize" (Theme, Appearance, Fonts) on the right, stacking below on narrow screens. Fonts are stored in `S.settings.fonts` `{hand,date,text}` (missing = original). `FONTS` lists each font ([name, CSS stack, Google Fonts spec, heavy weight, heading scale, date scale, kind]); `FSLOT` says which fonts each slot offers; `applyFonts()` (called from `applyTheme()`) sets CSS variables `--fH/--hW/--hS` (Caveat headings like Due soon, To-do), `--fD/--dW/--dS` (date numbers, day names, the phone title) and `--fT` (everything else) and loads only the chosen fonts from Google Fonts; `renderFonts()` draws the chips (and loads all fonts for the previews). New CSS that uses Figtree 800 for dates or Caveat for headings should use these variables. The logo and splash stay Figtree.
  - Boot: `window.claude.use('sample' | 'db' | 'user')`. When signed in, state syncs to `db` at `data/users/<userId>/state` (`{v: JSON}`), with ink in `ink_<key>`. The newest `saved` wins.

## Data model (`S`)

```
{ v:1, sample?:true, saved:<ms>,
  labels:[{id,name,color,rate,track}],
  events:[{id,title,label,start,end,loc?,notes?,due?,repeat?:{until},src?:'shot'|'canvas',uid?,goal?}],
  days:{'YYYY-MM-DD':{todo:[{t,d}]}},
  goals:[{id,title,due,hours,ev?,label?,time}], dismissed:[…], hidden:[labelId],
  settings:{goal,goalOn,tax,target,block,from,to,pcal,weekStart,dayFrom,dayTo,theme,skin,icsPer,canvasUrl,canvasSynced},
  pomo:{log:[]} }
```

The localStorage keys are `rounds.v1` (state), `rounds.ink` (handwriting), `rounds.inkT` (when each handwriting page last changed), `rounds.inkDirty` (pages not yet uploaded), `maxi.slim` (sidebar) and `maxi.owner` (which account the local copy belongs to).

In Supabase, `planner_docs` has one row per user and key: `state` holds the JSON of `S`, and `ink_d_YYYY-MM-DD` or `ink_w_YYYY-MM-DD` holds handwriting as `{t:<ms changed>, s:[strokes]}` (older rows are a bare strokes array). The newest `t` wins, so erasing syncs too; pages that failed to upload are retried on every sync (`flushInk`). Day pages and week pages are separate handwriting. The app's working name used to be "rounds", so **don't rename these keys**, or existing data will be lost. When you add a field, default it when loading (for example `S.goals=S.goals||[]`) so older saved data keeps working.

## Design rules

- Cobalt `#2443c9` sidebar ("planner cover"), white paper, ink `#1b1d29`, coral `#ff5a3c` for actions and today. Study is purple `#7c4dff`. Labels bring their own colors.
- Figtree for the interface. **Figtree 800 for date numbers and day names** (the owner disliked the handwriting font there). Caveat stays for the handwritten headings on the right page ("Due soon", "To-do", "Notes"), which the owner wants to keep. To-do items use Figtree (owner asked, easier to read in long lists).
- The logo is an "m" in cobalt and an "i" in coral, shaped like an upside-down exclamation mark.
- Weeks start on **Sunday** by default (there's a setting for Monday).
- Long dates look like "Monday | Dec. 7th", and today looks like "Today | Dec. 6th".
- Touch targets are at least 40px, and inputs use a 16px font so iPad doesn't zoom in.

## Owner's preferences

- Explain changes in plain, non-technical language, like you would to a new user, and say what they'll see.
- When the owner says "just keep it in mind" or "don't code yet", write the idea in `ROADMAP.md` and don't build it.
- Test at iPad sizes in both orientations before publishing. Portrait with a slimmed sidebar broke once.
- Don't show study suggestions for things that don't need studying, like "Video Projects". The owner chooses what to study, and maxi finds the time.
- Never commit the owner's real Canvas feed URL or any other personal data. This repo is public.

## Known limits

- Canvas feed links only work through `api/canvas.js` on Vercel (Canvas blocks web pages with CORS). Inside the Claude artifact the call may be blocked, so the `.ics` file stays as the fallback.
- Apple Pencil double-tap or squeeze to switch to the eraser isn't possible on the web. It's planned for the native app.
- Supabase's built-in email sender only delivers to the project's own team members, a few emails an hour. Before others sign up, add custom SMTP (Supabase > Authentication > Emails) or turn off "Confirm email".
- Claude screenshot reads are limited to 5 per person per rolling 7 days, enforced in `api/read-shot.js` through Supabase functions `shots_left()` (checked before calling Claude) and `use_shot()` (claimed only after Claude returns a readable answer, so failed reads don't count) over table `public.shot_uses` (RLS on, no policies, no direct grants). Past the limit the site answers `limit` and maxi falls back to on-device reading with a message saying when the next read frees up.
- Claude screenshot reading on the website needs `ANTHROPIC_API_KEY` in the Vercel project's environment variables (Production). The owner chose the free route for now: without a key (or when not signed in, or Claude fails), maxi reads the screenshot on the device with Tesseract.js (`ocrText`, loaded from jsDelivr) and `ocrShifts()` turns the text into shifts. OCR can't apply the "your name" filter, and the raw text lands in the paste box for fixing.
