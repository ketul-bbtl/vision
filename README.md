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

**This iPhone** is in every build, release included. Its camera needs a real iPhone, because the simulator has
no camera, and an Xcode signed in to the Apple team set under *Signing & Capabilities*.

## Outside code

Three packages. Everything else is Apple's own frameworks.

- Meta's official SDK, [meta-wearables-dat-ios](https://github.com/meta/meta-wearables-dat-ios), pinned to exactly **1.0.1**.
- Google's official [MediaPipe](https://github.com/google-ai-edge/mediapipe) **1.2.3**, for the natural voice.
  `Packages/MediaPipeVoice` takes only the three files the voice needs from Google's server, with Google's checksums.
- LiveKit's official kit, [client-sdk-swift](https://github.com/livekit/client-sdk-swift), pinned to exactly **2.21.0**. It needs
  Xcode 26.0 or later.

Do not raise Meta's or Google's version on an Intel Mac. MediaPipe 1.3.0 and later are built with Swift 6.4, which Xcode 26.2 cannot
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

## The conversation screen

The orb is the home screen (`UI/LiveView.swift`), and what is said stands under it. The bar has four buttons: camera, type a
code, microphone and close. Voice and account are at the top left, recent scans at the top right.

- **Camera** opens out of the orb, which moves down into the bar. Switched off, the picture closes into the orb and the result
  stays. The phone starts without its camera and with the microphone on, until someone chooses otherwise. The glasses start with
  their camera on, because the wearer has no hand free, and the connection stays open while it is off.
- **The orb** is drawn from `AppModel.activity`. Tapping it stops the voice or an open question, turns the microphone on, or says
  the answer again.
- **Microphone** stays on until it is tapped again, so one question can follow another. The choice is
  remembered for the next connection.
- **Close** stops an open question first, then closes the result, then the phone's camera, then ends the session.

A result is a short card (`UI/ResultCard.swift`). Tapping it opens everything the ERP has.

| The orb | File |
|---|---|
| How it moves from one mood to another, tested in `OrbTests` | `UI/OrbMotion.swift` |
| How it is drawn | `UI/Orb.swift` |

While the ERP or Claude is asked, the orb comes apart into a turning ring of dots. It swells with each spoken word and with the
wearer's voice, turns yellow over a code, red when the ERP has no answer, and grey while nobody can ask anything. With Reduce Motion
it stands still and only changes colour and shape. The shaders are compiled when the app runs, so Xcode's separate Metal toolchain is
not needed to build it. A mistake in them only shows then: debug builds stop with the reason, and release builds show a plain ball.

The app icon is the same orb, standing still. `Tools/MakeAppIcon.swift` draws it with the shaders in `UI/Orb.swift`, so run it again
after changing them. The command is at the top of that file.

## How a question flows

This is how the phone does it by itself. With LiveKit it is different, see **Live voice**.

| Step | File |
|---|---|
| Set up the phone's audio for the glasses | `Speech/AudioRoute.swift` |
| Take the app's own voice out of the microphone, play it, and start again when iOS stops the sound | `Speech/TalkAudio.swift` |
| Notice a voice over the app's own, before there are any words | `Speech/VoiceGate.swift` |
| Turn sound into words | `Speech/Recogniser.swift` |
| Turn words into a question | `Speech/Listener.swift` |
| Leave out what is only an echo of the app | `Speech/Echo.swift` |
| Correct slips such as "house the stock" for "how's the stock" | `Speech/HeardText.swift` |
| Tell an interruption from "okay", and a pause from the end | `Speech/TurnTaking.swift` |
| Decide whether to be quiet, go on or answer | `Speech/Conversation.swift` |
| Answer from the record on screen | `Speech/Question.swift` |
| Anything else goes to Tessera and Claude | `TesseraChat` in `Tessera/TesseraERP.swift` |

Price, stock, rack, supplier, totals and due dates are answered on the phone at once. With Claude on, that is only done
when every word fits such a question (`Question.isAboutMore`), so "tell me about the president of India" goes to Claude.

- The microphone stays open while the app speaks or waits for an answer. A voice makes the app quiet within about a quarter
  of a second. Then the words decide: a question is answered, and "stop" ends the answer without asking Claude. After "okay",
  or two seconds without any words, the app goes on where it stopped.
- `VoiceGate` learns how loud the app's own voice is in the microphone, and how loud the wearer is. Apple's sound check
  (`SoundAnalysis`) tells a voice from a machine. It runs all the time the microphone is on, which costs some battery. People
  talking nearby can stop the app once. After that it knows how loud they are.
- While the app is quiet or waits for an answer, words only count when the sound check heard a voice and the recogniser is
  fairly sure of them (`isSaidByAPerson` in `Listener.swift`). To find better limits, filter the iPhone's log in Console on
  the category `listen`, with debug messages on: it says what was left out and why, but never the words.
- This needs Apple's voice processing, which only works well when the voice is played through the microphone's own engine.
  Where an iPhone or a headset refuses it and the sound is not at the ear, the microphone rests while the app speaks. The
  app then says "Speak when the app is quiet" when the microphone is turned on.
- A question ends after 0.7 seconds without voice or new words. After "tell me about the" it is 2.5 seconds. If the wearer
  goes on within ten seconds and has not heard any of the answer yet, both parts become one question: up to four words, or
  more if they go on with the question or correct it. Once some of it was heard, only words that go on with the question do
  that, such as "in Mumbai" or "only cash".
- While an answer is on its way, other talk that asks and wants nothing (`TurnTaking.isOnlyTalk`) is left out, and the
  question keeps its answer. A new question or a request such as "open the invoice" takes its place.
- The times are close to the defaults of [LiveKit](https://docs.livekit.io/reference/agents/turn-handling-options/) and
  [Pipecat](https://docs.pipecat.ai/api-reference/server/utilities/turn-management/user-turn-strategies). Both need a voice
  server of their own, so none of their code is used.
- Once a second the app checks that the microphone still gives sound. iOS can stop it without telling.
- Opening the glasses' microphone stops their camera for a moment. Meta asks for the microphone to be ready
  before the video starts.
- Sound from the glasses is call quality while their microphone is on. Bluetooth cannot do both.
- From iOS 26 Apple's newer recogniser (`SpeechTranscriber`) is used on iPhones that have it. iOS downloads it once, and the
  older one works until then and whenever the new one fails. The new one cannot be given part names to expect.
- The older one runs on the iPhone where it can, otherwise on Apple's servers.

The simulator always uses Apple's servers, because its own recogniser hears the same two words in everything.
To play recorded questions there (add `-invoice` to ask about the sample invoice):

    xcrun simctl launch booted in.brainbean.vision -sample-video -ask /full/path/question.wav

Put `-ask` last. Add `simctl launch --console-pty` to see what happened when. `-new-recogniser` tries the way through Apple's
newer recogniser, but the words are always nonsense there.

| Before `-ask` | What it does |
|---|---|
| `-interrupt 2` | Each further recording is spoken over the answer to the one before, two seconds after it begins. |
| `-echo -26` | The microphone also hears the app itself, 26 decibels quieter than it is played. |
| `-noise -38` | The room is this loud, in decibels. A quiet room is -65. |

This goes through everything except Apple's echo cancelling, which only a real iPhone has.

## Live voice

Where Tessera says so (`erp.voice`), the microphone can go live to **LiveKit** instead. Tessera's voice service, which runs there,
filters out noise and other voices, understands the words, asks Claude and speaks the answer. The app asks the user once per
sign-in, because their voice leaves the phone, and the choice is under **Voice and account** afterwards.

| What | File |
|---|---|
| The call, and the only file that touches LiveKit | `Speech/LiveVoice.swift` |
| What is on screen during it | `Speech/LiveTalk.swift` |
| When to call, hang up and call again | `App/AppModel.swift`, "Live voice" |

- The phone answers from the record on screen here too: the voice service asks it first (`answerFromTheScreen`). It also gets
  the scanned code and, when they help, pictures.
- The app keeps its own audio set-up (`AudioRoute`), because of the glasses, and LiveKit's is turned off. `TalkAudio`,
  `Listener` and `Speaker` rest during a call.
- When LiveKit or the voice service is not there, the phone listens and speaks by itself, in the same conversation, and a note
  on screen says so. The same happens when the call breaks four times within five minutes.
- After five minutes without a word the voice service says so and hangs up, because a call is paid by the minute. The
  microphone is then off until it is tapped.
- A call lasts about an hour. The app begins the next one while nobody speaks.
- What both sides tell each other is in Tessera's `docs/MOBILE-API.md`, under "Live voice". No key is in the app.

## The voice

Answers are spoken by the iPhone's own voice, or by **Heart**, a natural voice people can download under **Voice and account**.
Heart is a voice of the open Kokoro-82M model (Apache 2.0). It is a computer voice and runs on the iPhone.

| What | File |
|---|---|
| Decide which voice speaks, and play it | `Speech/Speaker.swift` |
| Load Heart, and know when not to use it | `Speech/NaturalVoice.swift` |
| The only file that touches MediaPipe | `Speech/Heart.swift` |
| Write out amounts and units, split long answers | `Speech/SpokenText.swift` |
| Download, check and remove the 295 MB file | `Speech/VoiceDownload.swift`, `Speech/VoiceChoice.swift` |
| The page | `UI/VoiceView.swift` |

Whoever has chosen Heart should hear Heart. The iPhone's voice takes over only when there is no other way, and says only what
has not been said yet:

| When | What happens | Heart is back |
|---|---|---|
| The phone is locked or another app is open | iOS allows no work on the graphics chip, so Heart cannot speak. | With the app |
| Heart is still loading | The answer waits for it, up to 8 seconds. | When it is ready |
| One sentence takes too long | The app waits three times as long as that sentence should take, at least 4 and at most 8 seconds. | With the next answer |
| That happens twice in a row, or Heart fails | It is loaded again after 10 seconds, then 20, 40 and so on, up to 5 minutes. | By itself |
| Three sentences in a row take longer to make than to hear | This iPhone is too slow or too warm at the moment. | After 5 minutes |
| iOS is short of memory, and less than 250 MB are free | The camera and the answers go first. | By itself, once 600 MB are free |
| The app was closed while Heart was loading, twice in a row | That may have been Heart's fault, so it is not loaded any more. | When someone taps it |

The page **Voice and account** says why the iPhone's voice spoke last. Heart makes one piece of an answer at a time. A long sentence is cut
at a comma, and the first piece is as short as this iPhone needs to begin after about a second.

Google's files do not run in the simulator of an Intel Mac. To try the page and the change of voices there, use a stand-in
that hums. Heart itself needs a real iPhone. `-heart-work 0.7` makes the stand-in slow: 0.7 seconds of work for a second of speech.

    xcrun simctl launch booted in.brainbean.vision -sample-video -pretend-heart

## Claude

Tessera asks Claude, with the user's own Claude key. **Turn on Claude** says what is sent, asks for agreement and sends
the key to Tessera, which checks it and keeps it. The key is not kept on the iPhone, and never belongs in the code.

- With Claude on, what people say near the microphone is sent, greetings and talk nearby included. Tessera and Claude decide
  what to reply. The app keeps back words without a voice or that are mostly guessed, talk while an answer is on its way,
  sentences of more than 80 words, and what it can answer from the record.
- It goes with the scanned code. Pictures go only with questions about what is in view, how something looks, or when
  nothing has been scanned (`Question.isAboutTheView`, `isAboutLooks`, `isAsking`).
- "What did I just move?" sends up to eight stills from the last seconds (`Question.isAboutMovement`). They are only kept in
  memory, and only while the camera, the microphone and Claude are on.
- One conversation runs per session. A dropped question is cancelled at Tessera. After a lost connection the same question
  is sent again with the same id, so it is never asked or paid for twice.
- The model and the instructions for Claude are set in Tessera.

## Siri

"Hey Siri, talk to Brainbean Lens" starts a conversation while the iPhone is locked in a pocket. This is a **test version**: it
has not been tried on an iPhone yet.

iOS does not let an app in the background turn the microphone on, or open on a locked iPhone. Answering a call does turn it on. So
Lens rings like a phone call, the wearer answers on the glasses, and the conversation goes on as in the app. No phone number is
involved, and nothing outside the iPhone makes it ring.

| What | File |
|---|---|
| What Siri understands | `Siri/SiriCommands.swift` |
| Ring, answer and hang up, and the only file that touches CallKit | `Siri/PhoneCall.swift` |
| What has to be ready first, and the log of what happened | `Siri/HandsFree.swift` |
| The Live Activity for listening without a call | `Siri/ListeningStatus.swift`, `Shared/`, `VisionStatus/` |
| From the call to the conversation | `App/AppModel.swift`, "Siri" |
| The page to try it, under **Voice and account** | `UI/SiriView.swift` |

- "Start listening with Brainbean Lens" is an experiment. It tries to begin without ringing, and rings when iOS refuses.
- The user has to be signed in, with Claude on and the microphone allowed. Otherwise Siri says what to do first.
- It uses the phone mode without a camera. The sound goes through the glasses when they are connected over Bluetooth.
- Whoever holds the iPhone can answer without unlocking it, and then ask about ERP data.
- During a call iOS turns the sound on and off, not the app (`AudioRoute.beginCall`).
- The target `VisionStatus` has a bundle ID of its own, `in.brainbean.vision.status`. Its version and build have to be the
  same as the app's.

To try it on an iPhone: first **Call me in 5 seconds** on the Siri page, then the same with the iPhone locked, then with Siri, and last
with the iPhone in a pocket. **What happened** on that page says how far it got.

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

- Raise `CURRENT_PROJECT_VERSION` for every upload, in the targets `Vision` and `VisionStatus`. Then *Product, Archive* and *Distribute App* in Xcode.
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
