# Brainbean Lens: text for App Store Connect

Copy each block into the field with the same name. Fill in everything in [square brackets] first.

# Part 1. TestFlight (use this now)

### Beta App Description

```
Brainbean Lens reads product barcodes and invoice numbers through Meta glasses or the iPhone camera. It shows the record on screen and says the important part aloud. You can ask a question by voice and hear the answer.

This is an early test version. The products and invoices in it are sample data, not live ERP records.
```

### What to Test

```
New in this version: pull the details down to see the full camera view. Pull them up, or tap the title, to open them again.

Please try:
1. Tap "Use phone camera" and point at a barcode or an invoice number.
2. Pull the details down, scan something else, then open them again.
3. Turn on the microphone and ask "How many are in stock?" or "How much do we have to pay?"
4. If you have Meta glasses, tap "Connect glasses" and repeat the steps.

Only these sample codes have a record:
Barcodes 8901234500019 and 8901234500026
Invoice INV-2025-1042
Any other code should say "Not in the ERP".

Tell us what was slow, what was read wrongly and what was not clear.
```

### Feedback email

[your support email]

### Review notes (needed only for external testers)

```
No sign-in is needed. No glasses are needed: tap "Use phone camera" on the first screen.

The app has sample records. To see one, show these on another screen or on paper:
- EAN-13 barcode 8901234500019 (a product)
- EAN-13 barcode 8901234500026 (a product with low stock)
- The printed text "Invoice No. INV-2025-1042" (an invoice)

With the microphone on, ask "How much do we have to pay?" while the invoice is open. Simple questions are answered on the phone.

"Add a Claude key" is optional. It lets a tester use their own Claude API key for wider questions. The screen says what is sent to Claude before a key is added.

Bluetooth and local network are used only to connect Meta glasses, with Meta's Wearables Device Access Toolkit.
```

# Part 2. App Store page (use this later)

Publish this only when the app reads your real ERP. The text below says it does.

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
- Recent scans stay in a list while the app is open.
- Turn off spoken answers when you need quiet.

OPTIONAL: CLAUDE
Add your own Claude API key to ask wider questions, such as what an object in front of you is. Anthropic charges for use of the key. Your question, the record on screen and one picture from the camera are sent to Claude when you ask. Without a key, nothing is sent to Claude.

WHAT YOU NEED
- An iPhone with iOS 18 or later
- [how a customer gets access, for example: an account on your company's ERP]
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

These answers fit the app as it is today. Check them again when the ERP is connected.

| Question | Answer |
|---|---|
| Do you collect data? | Yes |
| Photos or Videos | Yes. One camera picture goes to Claude with a question, only if a key was added. |
| Other User Content | Yes. The question and the record on screen go to Claude, only if a key was added. |
| Used for | App Functionality |
| Linked to the user? | No |
| Used for tracking? | No |

### Export compliance

Apple asks about encryption when you upload. The app has no encryption of its own. It uses the standard encryption in iOS for its web connections. Read Apple's question and choose the answer that matches this. The answer is your company's declaration.

# Part 4. Privacy policy (draft)

Have someone responsible in your company read this before you publish it.

```
Privacy policy for Brainbean Lens
Last updated: [date]

Brainbean Lens is made by Brainbean Technolabs OPC Pvt Ltd.

Camera. The app uses your glasses or iPhone camera to read barcodes and invoice numbers. Reading happens on the iPhone. Video is not saved or sent to us.

Microphone. When you turn the microphone on, your speech is turned into text to answer your question. This happens on the iPhone where iOS supports it. Otherwise Apple's speech service does it, under Apple's privacy policy. We do not save recordings.

Claude. This is optional. If you add a Claude API key, the app sends your question, the record on screen and one camera picture to Anthropic when you ask something the app cannot answer itself. Anthropic handles this under the terms of your own account. Without a key, nothing is sent to Anthropic. The key is kept in the iPhone's Keychain.

Scans. The list of recent scans is kept only while the app is open.

ERP. [When the app is connected to the ERP: say what is sent to your server, how long it is kept and who can see it.]

We do not sell data, show ads or track you.

Questions: [your support email]
```
