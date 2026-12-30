# Brainbean Lens

An iPhone app for Meta glasses, which also works with the iPhone's own camera. The wearer looks at a barcode or an invoice number, and the app
looks it up in the ERP, shows the details and speaks the answer.

People sign in with their ERP login. Records and answers come from **Tessera**, our Laravel server, at the address in
`TESSERA_HOST` (build settings). The app never talks to the ERP or to Claude itself. What Tessera expects is in
`Docs/tessera-app-handoff.md`. "Try with sample data" on the sign-in screen uses made-up records and no server.

## Run it

The Xcode project, target and bundle ID keep the first name, Vision (`in.brainbean.vision`), so installed copies
update in place. People only see `CFBundleDisplayName` in `Config/Info.plist`.

1. Open `Vision.xcodeproj` in Xcode and pick an iPhone simulator.
2. Run and tap **Try with sample data**, then **Sample video**. It plays through Meta's simulated glasses
   and is only in builds run from Xcode.

To see the signed-in screens without a login, start the app with a make-believe server (`Tessera/PretendTessera.swift`,
left out of release builds). `-signed-in` and `-with-key` are optional:

    xcrun simctl launch booted in.brainbean.vision -pretend-tessera -signed-in -with-key

**Use phone camera** is in every build, release included. It needs a real iPhone, because the simulator has
no camera, and an Xcode signed in to the Apple team set under *Signing & Capabilities*.

## Outside code

Two packages. Everything else is Apple's own frameworks.

- Meta's official SDK, [meta-wearables-dat-ios](https://github.com/meta/meta-wearables-dat-ios), pinned to exactly **1.0.1**.
- Google's official [MediaPipe](https://github.com/google-ai-edge/mediapipe) **1.2.3**, for the natural voice.
  `Packages/MediaPipeVoice` takes only the three files the voice needs from Google's server, with Google's checksums.

Do not raise either version on an Intel Mac. MediaPipe 1.3.0 and later are built with Swift 6.4, which Xcode 26.2 cannot
read. Meta's 1.1.0 and later do not compile with Xcode 26.2; Meta asks
for Xcode 26.4, which needs a newer macOS than the 2018 Intel MacBook Pro can run. Upgrade after
moving to an Apple silicon Mac.

## How a scan flows

| Step | File |
|---|---|
| Connect, start the camera, handle dropouts | `Glasses/GlassesConnection.swift` |
| Use the phone's camera in place of the glasses | `Glasses/PhoneCamera.swift` |
| Draw the video | `Glasses/VideoOutput.swift` |
| Read barcodes and invoice numbers on the phone | `Scanning/ScanEngine.swift` |
| Accept a code only after two votes | `Scanning/ScanVoter.swift` |
| Look it up | `Tessera/TesseraERP.swift`, or `ERP/SampleERP.swift` for sample data |
| Turn Tessera's answer into a record | `Tessera/TesseraRecords.swift` |
| Show and say money and amounts | `ERP/Figures.swift` |
| Choose the words to speak | `Speech/SpokenAnswer.swift` |
| Tie it together | `App/AppModel.swift` |

Any value can be missing in an ERP. A missing value is `nil`: it is left out on screen and never shown or spoken as 0.
Invoice numbers are found with the pattern the ERP gives at sign-in (`InvoicePattern`). Without one they can only be typed.

## Sign-in

| What | File |
|---|---|
| Who is signed in, and what their ERP can look up | `Tessera/Session.swift` |
| Every call to Tessera | `Tessera/TesseraClient.swift` |
| What to tell people when a call fails | `Tessera/TesseraProblem.swift` |
| The sign-in, kept in the Keychain | `Tessera/Vault.swift` |

A sign-in lasts 30 days. When Tessera no longer accepts it, the app goes back to the sign-in screen and says why.

## The control bar

The camera screen (`UI/LiveView.swift`) has one bar: say again, camera, the live code, microphone, cancel.
Recent scans, typing a code, spoken answers, the voice and Claude are behind the three dots at the top right.

- **Camera** stops and starts the stream on the glasses. The connection stays open.
- **Live code** (`UI/LiveCode.swift`) is drawn from `AppModel.activity`: a turning ring while looking, a
  barcode when a code is in view, a beam during the lookup, and the voice while an answer is spoken.
  Tapping it stops the voice or says the answer again.
- **Microphone** stays on until it is tapped again, so one question can follow another. The choice is
  remembered for the next connection.
- **Cancel** stops an open question first, then closes the result, then ends the session.

The result can be pulled down to its title and back up, or tapped on its handle or title. While it is down, new scans
change the title and leave it down. `LiveView.pulling(in:)` decides whether a drag moves the sheet or scrolls its rows.

## How a question flows

| Step | File |
|---|---|
| Set up the phone's audio for the glasses | `Speech/AudioRoute.swift` |
| Turn speech into a question | `Speech/Listener.swift` |
| Answer from the record on screen | `Speech/Question.swift` |
| Anything else goes to Tessera and Claude | `TesseraChat` in `Tessera/TesseraERP.swift` |

Price, stock, rack, supplier, totals and due dates are answered on the phone at once.

- The microphone rests while the app speaks, so it never hears itself.
- Opening the glasses' microphone stops their camera for a moment. Meta asks for the microphone to be ready
  before the video starts.
- Sound from the glasses is call quality while their microphone is on. Bluetooth cannot do both.
- Speech is recognised on the iPhone where it can be, otherwise by Apple's servers.

The simulator always uses Apple's servers, because its own recogniser hears the same two words in everything.
To play recorded questions there (add `-invoice` to ask about the sample invoice):

    xcrun simctl launch booted in.brainbean.vision -sample-video -ask /full/path/question.wav

## The voice

Answers are spoken by the iPhone's own voice, or by **Heart**, a natural voice people can download under **Voice**.
Heart is a voice of the open Kokoro-82M model (Apache 2.0). It is a computer voice and runs on the iPhone.

| What | File |
|---|---|
| Decide which voice speaks, and play it | `Speech/Speaker.swift` |
| Load Heart, and know when not to use it | `Speech/NaturalVoice.swift` |
| The only file that touches MediaPipe | `Speech/Heart.swift` |
| Write out amounts and units, split long answers | `Speech/SpokenText.swift` |
| Download, check and remove the 295 MB file | `Speech/VoiceDownload.swift`, `Speech/VoiceChoice.swift` |
| The page | `UI/VoiceView.swift` |

The iPhone's voice takes over whenever Heart is loading, takes longer than 2.5 seconds, fails, or the phone is locked (iOS
allows no work on the graphics chip then). It says only what has not been said yet. After two long waits in a row, or a
crash while loading, Heart stays off until someone taps it again.

Google's files do not run in the simulator of an Intel Mac. To try the page and the change of voices there, use a stand-in
that hums. Heart itself needs a real iPhone:

    xcrun simctl launch booted in.brainbean.vision -sample-video -pretend-heart

## Claude

Tessera asks Claude, with the user's own Claude key. **Turn on Claude** says what is sent, asks for agreement and sends
the key to Tessera, which checks it and keeps it. The key is not kept on the iPhone, and never belongs in the code.

- The question goes with the scanned code. Pictures go only with questions about what is in view, how something looks,
  or when nothing has been scanned (`Question.isAboutTheView`, `isAboutLooks`).
- "What did I just move?" sends up to eight stills from the last seconds (`Question.isAboutMovement`). They are only kept in
  memory, and only while the camera, the microphone and Claude are on.
- One conversation runs per session. A dropped question is cancelled at Tessera. After a lost connection the same question
  is sent again with the same id, so it is never asked or paid for twice.
- The model and the instructions for Claude are set in Tessera.

## Before using real glasses

The app shows these steps too, under **Check the glasses setup** when a connection fails.

- Get a developer organisation verified with Meta and add your account to its team.
  [Developer Mode needs this](https://wearables.developer.meta.com/docs/develop/verification).
- Turn on Developer Mode in the Meta AI app: Settings, App Info, tap the version number five times.
- Allow the Hotspot Configuration and Access Wi-Fi Information capabilities for your Apple team.
- The iPhone joins the glasses' own Wi-Fi for video, so ERP lookups then use mobile data.
  Check the signal where people will work.

## TestFlight and the App Store

Screenshots and all the text for App Store Connect are in `AppStore/`. To redo the screenshots, replace the plain
captures in `AppStore/captures` and run the command at the top of `Tools/MakeStoreScreenshots.swift`.

- Raise `CURRENT_PROJECT_VERSION` for every upload. Then *Product, Archive* and *Distribute App* in Xcode.
- Release builds leave out `MWDATMockDevice` and the sample video (`EXCLUDED_SOURCE_FILE_NAMES`). The linker flag
  `-weak_framework MWDATMockDevice` lets the app start without that framework, so keep the two together.
- Set `META_APP_ID` and `CLIENT_TOKEN` from the Meta Wearables Developer Center. Until then, people testing with
  glasses need Developer Mode.
- Meta's [iOS guide](https://wearables.developer.meta.com/docs/develop/dat/build-integration-ios) says publishing to
  the App Store is not supported yet. Check it again before a public release.
- `PrivacyInfo.xcprivacy` covers this app only. MediaPipe brings its own. Meta's framework has no privacy file of its own, so Apple may
  send a notice about it.

## Sample video

`Vision/Resources/SampleFeed.mp4` is drawn by `Tools/MakeSampleFeed.swift`. The command is at the top of that file.
