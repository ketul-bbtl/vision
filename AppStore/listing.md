# Brainbean Lens: text for App Store Connect

Copy each block into the field with the same name. Fill in everything in [square brackets] first.

# Part 1. TestFlight (use this now)

### Beta App Description

```
Brainbean Lens reads product barcodes and invoice numbers through Meta glasses or the iPhone camera. It finds the record in your ERP, shows it on screen and says the important part aloud. You can ask a question by voice and hear the answer.

Sign in with your ERP address, user name and password. No login yet? Tap "Try with sample data".
```

### What to Test

```
New in this version: the app now reads your real ERP. Sign in with the same address, user name and password as in your ERP.

Please try:
1. Sign in, tap "This iPhone", then the camera button, and point at a barcode or an invoice number.
2. Check that the stock, price and amounts match your ERP.
3. Label torn? Tap the keyboard button and type the code.
4. Turn on the microphone and ask "How many are in stock?" or "How much do we have to pay?"
5. Turn on Claude when the app offers it, or later under "Voice and account". Read the page and add your Claude key. Then say "Hello, how are you?" and ask "When did we last buy this?" and "What is this?" Turn the microphone off when you are not asking, because Claude can also reply to people talking nearby.
6. Ask something with a long answer, such as "What is today's sales?", and ask a second question while the app is speaking. It should be quiet at once and answer the new question. Say "stop" and it should only be quiet. Say "okay" and it should go on. Does it ever stop when nobody speaks?
7. Say a long question slowly, with a short stop in the middle, such as "Tell me about the ... president of India". Ask "How's today's sales?" Is the text on the screen what you said?
8. On Wi-Fi, tap "Natural voice" on the first screen and download Heart (295 MB). Listen to a few answers. Does it start quickly? Does it say names and amounts correctly? Does the iPhone voice ever speak instead? Then open "Voice" and tell us what it says under Heart, and which iPhone you have.
9. If you have Meta glasses, tap "Connect glasses" and repeat the steps.
10. If the app asks how it should listen, choose "LiveKit, for noisy places". Ask questions in a noisy room, with the iPhone and with the glasses. Does it hear you and leave out others? Does the glasses' camera still work? Speak while it answers, and say "okay". Then wait five minutes without a word: it should say goodbye and turn the microphone off. Compare with "This iPhone only" under "Voice".

If you added a Claude key in an older version, please add it again. The old key has been removed from the iPhone.

"Try with sample data" knows only these codes:
Barcodes 8901234500019 and 8901234500026
Invoice INV-2025-1042

Tell us what was slow, what was read wrongly and what was not clear.
```

### Feedback email

[your support email]

### Review notes (needed only for external testers)

Apple needs a working login. Put the test user name and password in App Store Connect's own sign-in fields,
never in this file. Use a test ERP, not a real one.

```
Sign-in: use the test account given in the sign-in fields above. ERP address: [test ERP address]. The account reads a test ERP with made-up records.

No glasses are needed: tap "This iPhone" after signing in, then the camera button.

To see a record, show these on another screen or on paper, or tap the keyboard button and type the code:
- Barcode [a barcode in the test ERP]
- Invoice [an invoice number in the test ERP, printed as "Invoice No. ..."]

With the microphone on, ask "How much do we have to pay?" while the invoice is open. Simple questions are answered on the phone.

Wider questions are answered by Claude, made by Anthropic, through our server. Before the first one, the "Turn on Claude" page says what is sent and asks for agreement. [Say here if the test account already has a Claude key.]

People can delete their questions, answers and pictures: tap the person button on the first screen, then "Delete my questions". Accounts are made in the ERP, not in this app.

Bluetooth and local network are used only to connect Meta glasses, with Meta's Wearables Device Access Toolkit.
```

# Part 2. App Store page (use this later)

Publish this only after the app has been tried with a real ERP login. The text below says it reads one.

### Name (30 characters)

```
Brainbean Lens
```

### Subtitle (30 characters)

```
Scan stock, hear the answer
```

### Promotional text (170 characters)

```
Look at a product or an invoice and get the record from your ERP. See stock, price and what is due, or ask out loud and keep your hands free.
```

### Description (4,000 characters)

```
Look at a product or an invoice. Brainbean Lens reads the code, finds the record in your ERP and tells you what matters.

It works through Meta glasses, so your hands stay free. No glasses with you? Use the iPhone camera.

PRODUCTS
Point at a barcode to see the stock, price, rack, quantity on order, supplier and last purchase.

INVOICES
Point at an invoice number to see the supplier, the amount to pay, the due date and every item on it.

ASK OUT LOUD
"How many are in stock?" "Which rack is it in?" "How much do we have to pay?" Ask in your own words and hear the answer.

MADE FOR WORK ON YOUR FEET
- Scans on its own. There is no button to press.
- Pull the details down to see the whole camera view, and up to read them again.
- Label torn? Type the code.
- Recent scans stay in a list while the app is open.
- Turn off spoken answers when you need quiet.
- Download a natural English voice (295 MB) that speaks on the iPhone itself.

OPTIONAL: CLAUDE
Turn on Claude to ask wider questions, such as when you last bought a part or what an object in front of you is. You need your own Claude API key, and Anthropic charges for its use. While the microphone is on, what it hears is sent as text. That text, the scanned code and, when they help, pictures from the camera go to our server and from there to Claude, with the ERP records needed for the answer. You are asked first, and you can delete your questions at any time. If your company uses LiveKit for noisy places, you can choose to send the sound of the microphone live to LiveKit and its speech services instead.

WHAT YOU NEED
- An iPhone with iOS 18 or later
- A login for an ERP that is connected to Tessera, our server. [How a customer gets connected]
- Supported Meta glasses, if you want to work without holding the phone

Meta is a trademark of Meta Platforms, Inc. Claude is a trademark of Anthropic, PBC. Brainbean Lens is not made or endorsed by either company.
```

### Keywords (100 bytes)

```
barcode,invoice,inventory,ERP,warehouse,scanner,smart glasses,SKU,voice,purchase,supplier,GST,rack
```

### What's New

```
The first version of Brainbean Lens.
```

### Other fields

| Field | Answer |
|---|---|
| Primary category | Business |
| Secondary category | Productivity |
| Copyright | 2026 Brainbean Technolabs OPC Pvt Ltd |
| Support URL | [a page on your website with a contact email] |
| Privacy Policy URL | [a page with the policy in Part 4] |
| Price | Free [or your choice] |
| Age rating | Answer "None" or "No" for violence, adult content, gambling and similar. If it asks about AI or chatbot features, answer yes, because of the Claude questions. |

### Screenshots

Upload the five files in `AppStore/screenshots`, in number order, under the large iPhone display. They are 1320 × 2868. They show the sample records.

# Part 3. Privacy and export questions

### App Privacy

These answers fit version 0.1.3 with the natural voice. Someone responsible in your company has to approve them.

| Data | Collected | Why |
|---|---|---|
| Contact Info: Email Address | Yes | People may sign in with it, and Tessera keeps it with the user. |
| Identifiers: User ID | Yes | The ERP user name and user number. |
| User Content: Photos or Videos | Yes | Pictures can go with a question to Claude, only after the user has agreed. |
| User Content: Other User Content | Yes | The text of what is said while the microphone and Claude are on, the answers and the scanned code. |
| Diagnostics: Performance Data | Yes | Google's MediaPipe, which runs the natural voice, sends Google figures about its speed. |
| Diagnostics: Other Diagnostic Data | Yes | The same, about its use. |

If people use LiveKit, the sound of the microphone also leaves the phone while it is on. The voice service keeps none of it, and LiveKit says that the speech
services it uses keep none either. Decide with the person who approves these answers whether to declare **User Content: Audio Data** for it.

For the first four: used for **App Functionality**, **linked** to the user, **not** used for tracking.

For the two under Diagnostics: used for **Analytics**, **not linked** to the user, **not** used for tracking. This is what
Google's own privacy file for MediaPipe says.

Tessera also keeps the user's name, which it gets from the ERP and not from this app, and a sign-in log with network
address and device name. Decide with the person who approves these answers whether to declare those too.

### Export compliance

Apple asks about encryption when you upload. The app has no encryption of its own. It uses the standard encryption in iOS for its web connections. Read Apple's question and choose the answer that matches this. The answer is your company's declaration.

# Part 4. Privacy policy (draft)

Have someone responsible in your company read this before you publish it. The facts come from the app and from
Tessera's code, with its normal settings.

```
Privacy policy for Brainbean Lens
Last updated: [date]

Brainbean Lens is made by Brainbean Technolabs OPC Pvt Ltd. It works with Tessera, our server, which connects the app to your ERP.

Sign-in. You sign in with your ERP address, user name and password. Tessera uses the password to check your login with your ERP and does not store it. Tessera stores your name, email, ERP user number, and a log of sign-ins with the network address and device name. The iPhone keeps your sign-in in its Keychain until you sign out or it ends.

Scans. Barcodes and invoice numbers are read on the iPhone. The code is sent to Tessera, which finds the record in your ERP. The list of recent scans on the iPhone is kept only while the app is open.

Camera. Live video is not recorded and is not sent to us. If you have turned on Claude, a picture, or up to eight pictures from the last seconds, can be sent with a question about what you see.

Microphone. When you turn the microphone on, your speech is turned into text to answer your question. This happens on the iPhone where iOS supports it. Otherwise Apple's speech service does it, under Apple's privacy policy. We do not receive or save recordings. If you have turned on Claude, the text of everything heard while the microphone is on is sent to Tessera and Claude, which can include people near you. Turn the microphone off when you are not asking.

LiveKit. This is optional, only offered if your company uses it, and you are asked first. While the microphone is on, its sound goes live to LiveKit and the speech services it uses, which turn it into text and speak the answer. That can include people near you. We do not record it. You can go back to "This iPhone only" under Voice at any time.

Claude. This is optional, and you are asked first. Simple questions are answered on the iPhone. For others, Tessera sends what was said, the ERP records needed for the answer and any pictures to Claude, made by Anthropic. Anthropic handles them under the terms of the account your Claude API key belongs to. Tessera stores the key encrypted. Removing the key in the app turns Claude off.

Natural voice. This is optional. The voice "Heart" is a file that the iPhone downloads from Hugging Face, which sees your network address as any website does. It then speaks on the iPhone, and what it says is not sent anywhere. The software that runs it, Google's MediaPipe, sends Google figures about its speed and use, but not the text.

How long we keep it. Questions, answers and the codes sent with them are stored under your user. Conversations with pictures are deleted 30 days after they were last used. Conversations without pictures are kept until you delete them. [Say here if you set an end date for these.]

Deleting. In the app, open Account and tap "Delete my questions". This deletes your questions, answers and pictures from Tessera. To have your user details deleted, write to us.

Who can see it. [Say who at your company, and at the customer's company, can see questions and sign-in logs.]

We do not sell data, show ads or track you.

Questions: [your support email]
```
