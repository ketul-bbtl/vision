# Brainbean Lens

An iPhone app for Meta glasses, which also works with the iPhone's own camera. The wearer looks at a barcode or an invoice number, and the app
looks it up in the ERP, shows the details and speaks the answer.

**Today it uses made-up sample data** (`SampleERP.swift`). It does not call the Laravel ERP yet. Claude can be
tried with your own key, see [Claude](#claude).

## Run it

The Xcode project, target and bundle ID keep the first name, Vision (`in.brainbean.vision`), so installed copies
update in place. People only see `CFBundleDisplayName` in `Config/Info.plist`.

1. Open `Vision.xcodeproj` in Xcode and pick an iPhone simulator.
2. Run, then choose **Play the sample video**. It plays through Meta's simulated glasses and is only in
   builds run from Xcode.

**Use phone camera** is in every build, release included. It needs a real iPhone, because the simulator has
no camera, and an Xcode signed in to the Apple team set under *Signing & Capabilities*.

## Outside code

One package: Meta's official SDK, [meta-wearables-dat-ios](https://github.com/meta/meta-wearables-dat-ios),
pinned to exactly **1.0.1**. Everything else is Apple's own frameworks.

Do not raise the version on an Intel Mac. 1.1.0 and later do not compile with Xcode 26.2; Meta asks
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
| Look it up | `ERP/ERPModels.swift` (`ERPService`) |
| Choose the words to speak | `Speech/SpokenAnswer.swift` |
| Tie it together | `App/AppModel.swift` |

## The control bar

The camera screen (`UI/LiveView.swift`) has one bar: say again, camera, the live code, microphone, cancel.
Recent scans and the voice switch are behind the three dots at the top right.

- **Camera** stops and starts the stream on the glasses. The connection stays open.
- **Live code** (`UI/LiveCode.swift`) is drawn from `AppModel.activity`: a turning ring while looking, a
  barcode when a code is in view, a beam during the lookup, and the voice while an answer is spoken.
  Tapping it stops the voice or says the answer again.
- **Microphone** stays on until it is tapped again, so one question can follow another. The choice is
  remembered for the next connection.
- **Cancel** closes the result first, then ends the session.

The result can be pulled down to its title and back up, or tapped on its handle or title. While it is down, new scans
change the title and leave it down. `LiveView.pulling(in:)` decides whether a drag moves the sheet or scrolls its rows.

## How a question flows

| Step | File |
|---|---|
| Set up the phone's audio for the glasses | `Speech/AudioRoute.swift` |
| Turn speech into a question | `Speech/Listener.swift` |
| Answer from the record on screen | `Speech/Question.swift` |
| Anything else goes to the server | `ERPService.ask` in `ERP/ERPModels.swift` |

Price, stock, rack, supplier, totals and due dates are answered on the phone at once. `ERPService.ask` returns
nothing yet, so without a Claude key other questions get "I need Claude for that."

- The microphone rests while the app speaks, so it never hears itself.
- Opening the glasses' microphone stops their camera for a moment. Meta asks for the microphone to be ready
  before the video starts.
- Sound from the glasses is call quality while their microphone is on. Bluetooth cannot do both.
- Speech is recognised on the iPhone where it can be, otherwise by Apple's servers.

The simulator always uses Apple's servers, because its own recogniser hears the same two words in everything.
To play recorded questions there (add `-invoice` to ask about the sample invoice):

    xcrun simctl launch booted in.brainbean.vision -sample-video -ask /full/path/question.wav

## Claude

The phone can ask Claude directly, in every build. Choose **Add a Claude key** on the start screen or behind the three
dots, and paste a key from platform.claude.com. The key is kept in that iPhone's Keychain.

- Only questions the phone cannot answer are sent, with the record on screen and one camera picture.
- Questions about what is in view ("What is this?", "What is on my table?") always go to Claude, even with a
  product on screen. `Question.isAboutTheView` decides. It can be any object, not only goods in the ERP.
- `Claude/ClaudeDirect.swift` holds the instructions, the model (`claude-opus-5-5`) and the request. If a safety
  check declines a question, the API may retry it on another Claude model (`fallbacks`).
- Never write a key into the code. It could be taken out of a shared app and used.
- For staff, let Laravel ask Claude behind `ERPService.ask`. Then the key stays on the server and nobody needs their own.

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
- `PrivacyInfo.xcprivacy` covers this app only. Meta's framework has no privacy file of its own, so Apple may
  send a notice about it.

## Sample video

`Vision/Resources/SampleFeed.mp4` is drawn by `Tools/MakeSampleFeed.swift`. The command is at the top of that file.
