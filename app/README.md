# Maxi for iPhone and iPad

The App Store version of Maxi. It's the same `index.html` as maxicalendar.com, bundled inside a native app shell made with [Capacitor](https://capacitorjs.com) 9, plus a few things a website can't do:

- **Opens with no internet.** The page, Supabase's library and the screenshot reader are inside the app, and your planner is kept on the device, so it opens offline and syncs when you're back online.
- **Notifications.** Before events (default 15 min), at 8 AM on the day something is due, when the focus timer ends, and a weekly Sunday (or Monday) Reset, all scheduled on the device by iOS (`@capacitor/local-notifications`). Maxi asks once on each device; Settings > Notifications changes them. Tapping one opens that day, the timer or the week.
- **Focus timer on the Lock Screen** and in the Dynamic Island (a Live Activity), in the same look as the widgets.
- **Home Screen and Lock Screen widgets:** Today in Maxi, Next 7 days, and for the Lock Screen also to-dos left and a countdown to your next exam. Tapping one opens that day (`maxi://day/YYYY-MM-DD`).
- **Share sheet** for share pictures (Save Image, Messages, Instagram…), and a light tap of haptic feedback when you check off a to-do.

Nothing in the app changes how the website behaves: every native piece checks `NATIVE` first.

## How it fits together

| Where | What |
|---|---|
| `app/build-www.js` | Copies `index.html`, `privacy.html`, `vendor/` and the icons into `app/www/` (not committed). |
| `app/capacitor.config.json` | App id `com.maxicalendar.app`, name Maxi, plugin settings. |
| `app/ios/App/App/` | The iOS app: `MaxiBridge.swift` (registers the `MaxiWidget` plugin the page uses to hand the widget its data), `Info.plist` (permissions text, `maxi://` links, no special encryption), `App.entitlements` (app group `group.com.maxicalendar.app`), `PrivacyInfo.xcprivacy`, icon and launch screen. |
| `app/ios/App/MaxiWidget/` | The widget (SwiftUI/WidgetKit). It reads the JSON the page saves (`widSync()` in `index.html`). |
| `.github/workflows/ios.yml` | Builds the app on a Mac in the cloud (GitHub Actions). |

In `index.html`, the native-only code is the block that starts `iPhone/iPad app only (NATIVE)`, just before `const C=window.claude`.

## Building without a Mac

GitHub Actions has free Mac computers for public repositories.

- **Every push** that changes the page or the app runs "Check the app builds": it builds for the iOS Simulator with signing off. No Apple account needed. A green check means the app compiles.
- **Sending to TestFlight** is a button: GitHub > Actions > iOS app > Run workflow > tick "Send to TestFlight". It needs the Apple Developer Program and the four secrets below.

## When you pay for the Apple Developer Program ($99/year)

Everything above works without it. You need it for these steps, in this order:

1. **Enroll** at developer.apple.com/programs (as an individual is quickest; an organization needs a D-U-N-S number). Approval can take a day or two.
2. **Register the app ids** (developer.apple.com > Certificates, IDs & Profiles > Identifiers): `com.maxicalendar.app` and `com.maxicalendar.app.widget`, both with the **App Groups** capability, and the app group `group.com.maxicalendar.app`. (Xcode's cloud signing can also make these itself the first time; doing it by hand avoids surprises.)
3. **Create the app** in App Store Connect (Apps > + > New App): name Maxi, bundle id `com.maxicalendar.app`, primary language English.
4. **Make an API key** in App Store Connect > Users and Access > Integrations > App Store Connect API, role **Admin** (needed for cloud signing). Download the `.p8` file once.
5. **Add four secrets** in GitHub > Settings > Secrets and variables > Actions: `APPLE_TEAM_ID` (Membership page), `ASC_KEY_ID`, `ASC_ISSUER_ID` (both on the API key page) and `ASC_KEY_P8` (open the .p8 file in a text editor and paste all of it).
6. **Run the workflow** with "Send to TestFlight" ticked. About 15 minutes later the build shows in App Store Connect > TestFlight; install the TestFlight app on your iPhone/iPad to try it.
7. **Submit for review** from App Store Connect: screenshots (iPhone 6.9" and iPad 13"), description, privacy policy URL `https://www.maxicalendar.com/privacy`, support URL, the App Privacy questions (see below) and a **demo account** for the reviewer (an email and password with some planner data in it).

### App Privacy answers (App Store Connect)

Full answers are in the "Maxi App Store listing" doc (Dec 23 2026). Linked to the person, no tracking: email, name, photos (profile picture), customer support (feedback), other user content (planner, Circles), other financial info (pay rates, bills), user ID; for analytics: device ID, product interaction, other diagnostic data (usage counts carry a scrambled account code when signed in, so they count as linked). These match `PrivacyInfo.xcprivacy` and the privacy policy.

## Apple rules this already covers

- **Not "just a website" (guideline 4.2):** offline launch, reminders, widgets, the native share sheet and haptics.
- **Account deletion (5.1.1(v)):** Settings > Account > Delete account works inside the app.
- **Sign in with Apple (4.8):** only required when an app offers another sign-in service such as Google. The Apple and Google buttons are hidden inside the app for now (they'd need the app's own return link). If Google sign-in is ever turned on in the app, Sign in with Apple must be too, and deleting an account must then also revoke the person's Apple token (Apple's `/auth/revoke`), which needs a server step in `delete_my_account`.
- **Privacy manifest:** `PrivacyInfo.xcprivacy` for the app and the widget.
- **Encryption question:** `ITSAppUsesNonExemptEncryption` is false (only standard HTTPS), so no export paperwork.

## Later ideas

- Push notifications from Circles (a friend shared something) need an APNs key from the developer account and a server sender.
- Opening `maxicalendar.com/?join=…` invite links straight in the app needs Universal Links (an `apple-app-site-association` file on the site plus the Associated Domains capability).
- Sign in with Apple inside the app (native sheet) once the Supabase Apple provider is set up.
