# Hearth Companion for iOS

Share favourite pictures from Apple Photos with your family screens. The Hearth web app
approves each iPhone and manages photos already in Hearth. Its file picker has been retired.

## Set up each iPhone

1. Use a private Hearth installation with the Photos module on, the matching web and server
   update (migration 0041), and an HTTPS address your phone trusts.
2. Install the signed **Hearth Companion** app on iOS 17 or later. An adult opens
   **More → Manage photos → iPhone Favourites** in the existing Hearth web app.
3. Copy the address from that page into Hearth Companion. Tap **Get connection code**. On the
   adult page, enter the six letters, give the phone a name and tap **Approve iPhone**. If
   you use both apps on one iPhone, tap **Copy letters** and paste them there. The letters
   expire after five minutes. Keep them private. Pairing alone sends no pictures.
4. On that iPhone tap **Allow Photos access** and grant Full Access if you want automatic sharing.
   Tap **Start sharing new favourites** only when you're happy for new hearts to appear on the TV.
   Each phone makes its own decision. Earlier favourites stay private.
5. Heart a test image in Apple Photos. Reopen Hearth Companion and check the picture in
   Hearth’s Photos view. For old pictures use **Earlier favourites**, select thumbnails and
   confirm. Use **Check now** whenever you want to catch up.

If you take a heart off, the next successful check hides this phone’s share. Putting the heart
back restores it. A second phone’s share can keep the picture visible. Previous manual uploads and
adult hide or unhide choices in Hearth take precedence. Hidden pictures remain in Manage photos.
The app never modifies Apple Photos. Videos, hidden photos, Live Photo motion, filenames and
location metadata are excluded. A Live Photo can contribute its still picture.

**Pause sharing** keeps the last copies in Hearth. Hearts added while paused need a separate
choice when sharing resumes. To retire a phone, use its connection menu or **Disconnect** on
the adult page. Manage existing pictures separately. If the controller loses adult access,
the iPhone needs fresh approval. Limited Photos access pauses sharing.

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
and credentials stay outside this target. The responsive web app handles adult administration.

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
[acceptance checks](../../../docs/hearth-v2/ACCEPTANCE.md#iphone-favourites-d-140).
