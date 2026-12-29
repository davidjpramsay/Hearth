# Hearth for iPhone and iPad

The SwiftUI app combines an adult dashboard and optional iPhone Favourites. Install Hearth 2
over Hearth Companion to keep the existing photo connection. Keep the web app on your Home
Screen, especially if it is your owner phone. It has its own sign-in.

## Connect the dashboard

1. In the **connected web app**, go to **More → Phones & screens → Add phone**. Pick your
   own name and tap **Show connection QR**. In an already connected native app, the same
   controls are in **More → Settings → Phones & screens**.
2. Open **Hearth** on the new device. On the same iPhone, switch apps and enter the six
   letters from the web app. Use the private HTTPS address of your home if it is not filled
   in. On a different device, **Scan QR** can fill the invitation instead.
3. Give the app a recognisable name and tap **Request connection**. Return to the original
   app, check that name and approve. Switch back to the native app. Today opens when approved.
   A normal invitation adds a controller. It leaves the existing owner in place.

If no home exists yet, use the installer's private setup QR and enter the household name,
first adult and time zone. Keep owner recovery separate. A replacement QR or recovery card
can disconnect the old owner. Never share a QR, invitation, private address or recovery link.

## What you can do

- Open Today, Calendar, Weather or Chores directly. Use **More → Around home** for routines,
  household reminders, lists, meals, fitness, photos, home controls, games and NBA. The
  household's module switches apply. A linked routine step and its chore share one tick.
- **More → Settings** includes people, phones and screens, modules, Today, connections,
  household editors, system and activity. Search More across both sections. The native app
  can manage existing calendars. Initial and replacement calendar provider sign-ins still use
  your connected browser. The TV and responsive web app remain available.
- Use **More → iPhone Favourites** (**iPad Favourites** on an iPad), or choose it on the welcome screen if
  you only want photo sharing. You can leave photo sharing off and use the whole dashboard.
  No Apple ID or app-specific password is needed for Favourites.

## Share favourites on this device

With an adult connection in this app, tap **Connect photo sharing**, check the home and
confirm. Continue at step 4 below. If you already share photos, check your existing status
instead of reconnecting.

For a photo-only device, follow these steps.

1. Use a private Hearth installation with the Photos module on, the matching web and server
   update (migration 0041), and an HTTPS address your phone trusts.
2. Install the signed **Hearth** app on iOS 17 or later, then tap **iPhone Favourites**. An adult opens
   **More → Manage photos → iPhone Favourites** in the existing Hearth web app.
3. Copy the address from that page into the native app. Tap **Get connection code**. On the
   adult page, enter the six letters, give the phone a name and tap **Approve iPhone**. If
   you use both apps on one iPhone, tap **Copy letters** and paste them there. The letters
   expire after five minutes. Keep them private. Pairing alone sends no pictures.
4. On that iPhone tap **Allow Photos access** and grant Full Access if you want automatic sharing.
   Tap **Start sharing new favourites** only when you're happy for new hearts to appear on the TV.
   Each phone makes its own decision. Earlier favourites stay private.
5. Heart a test image in Apple Photos. Reopen Hearth and check the picture in
   Hearth’s Photos view. For old pictures use **Earlier favourites**, select thumbnails and
   confirm. Use **Check now** whenever you want to catch up.

If you take a heart off, the next successful check hides this phone’s share. Putting the heart
back restores it. A second phone’s share can keep the picture visible. Previous manual uploads and
adult hide or unhide choices in Hearth take precedence. Hidden pictures remain in Manage photos.
The app never modifies Apple Photos. Videos, hidden photos, Live Photo motion, filenames and
location metadata are excluded. A Live Photo can contribute its still picture.

**Pause sharing** keeps the last copies in Hearth. Hearts added while paused need a separate
choice when sharing resumes. To retire a phone, use its connection menu or **Disconnect** on
the adult page. Manage existing pictures separately. If you disconnect a dashboard, any photo sharing
approved through that login needs fresh approval. A photo connection approved in your
web app continues when you sign out of the native dashboard. Limited Photos access pauses sharing.

The app checks on opening and on library changes while active. iOS can also give it processing
time while charging and online. There is no fixed schedule. A private network path to Hearth is
required for transfers. An iCloud-only picture may need to download to the phone first.
See Apple’s [Photos permissions](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app)
and [background scheduling](https://developer.apple.com/documentation/uikit/using-background-tasks-to-update-your-app).

## Build and verify

Open `HearthCompanion.xcodeproj` in Xcode with Swift 6. Select the **HearthCompanion** scheme
and your signing team locally, connect the unlocked iPhone and run. Keep team IDs, profiles
and private addresses out of Git. The bundle ID is `app.hearth.companion`. Installing with the
same signing identity replaces the old test app. The retired Apple Reminders bridge, permission
and credentials stay outside this target. This is a development-signed installation. App Store
and TestFlight distribution are separate decisions.

The app’s appearance preference is local to this installation. The bundled privacy
manifest records the [app-only UserDefaults reason](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons).
Review privacy disclosures separately before any distribution.

The tracked `HearthCompanion/Household/Wire.swift` comes from the existing Zod contract.
After `pnpm build:packages` in `hearth`, run `node Tools/household-models.mjs --check` in this
directory. To adopt an intentional schema change, run it without `--check` and review the diff.
Existing shared types with historical names such as `PasskeySession` are wire shapes only.
There is no passkey prompt.

From `hearth/apps/ios` with an installed iPhone 17 simulator, run

```sh
xcodebuild -project HearthCompanion.xcodeproj -scheme HearthCompanion \
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO -jobs 3 test
xcodebuild -project HearthCompanion.xcodeproj -scheme HearthCompanion -configuration Release \
  -destination 'generic/platform=iOS' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```

The tracked project comes from `project.yml`. Run `xcodegen generate` after changing the project
definition or adding files. The test target loads the cross-language fixture from `packages/shared`.
For isolated Debug UI checks, launch with `--sample-hearth welcome` or `--sample-hearth sharing`.
These use in-memory sample data. Release excludes the samples.

See the [photo contract](../../../docs/hearth-v2/PHOTO_COMPANION_CONTRACT.md) and
[native acceptance checks](../../../docs/hearth-v2/ACCEPTANCE.md#native-hearth-d-142).
