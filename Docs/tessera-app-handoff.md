# Brainbean Lens: switching the app to the Tessera API

For the app's developer. Written December 23, 2026 from two sources that were read, not run: the app's code (version 0.1.3, build 5, from a zip) and the API code on Tessera's `main` branch (commit `e535177`). The zip may be older than the code you have, so check file names and functions against your copy.

**To fill in before you start (Jay):**

| What | Value |
| --- | --- |
| Tessera's base URL | `https://________________/api/v1` |
| Test ERP address, user name, password | Sent privately, never in this file |
| Claude API key for testing | Sent privately, never in this file |
| A barcode and a supplier invoice number that exist in the test ERP | `________________` |

In the examples below, `$BASE` is the base URL, and every value is made up.

## Contents

1. What changes and why
2. The API
3. App changes, in build order
4. Testing
5. Known gaps in Tessera
6. Optional feature ideas
7. Questions for Jay

---

## 1. What changes and why

Today the app looks codes up in made-up sample records and sends questions straight from the phone to Claude, with a Claude key stored on the phone. From now on it talks only to Tessera, the company's server. Tessera signs users in with their ERP account, reads the real ERP, and asks Claude on the user's behalf.

| | Today | With Tessera |
| --- | --- | --- |
| Sign-in | None | ERP address, user name and password |
| Scan result | `SampleERP`, made-up records | `POST /lookups`, live ERP record |
| Question | Phone → Claude, each one on its own | Phone → Tessera → Claude, which can read the ERP and remembers the conversation |
| Claude key | In the phone's Keychain | Each user's own key, sent once to Tessera and kept there encrypted |
| Speech | Apple's, on the phone | **No change.** Tessera takes text and returns text. It takes no audio |
| Pictures | One JPEG with each question to Claude | Up to 4 with a question, through Tessera |
| Video | Not used | Up to 8 still pictures with their times. No video file is uploaded |

Tessera only reads the ERP. Nothing the user says can change stock or invoices.

---

## 2. The API

### 2.1 Basics

- **Full description:** `GET $BASE/openapi.yaml`, OpenAPI 3.1, no sign-in needed. Load it into Postman, Swagger UI or a code generator. Its `servers` entry is a placeholder address, so set your tool's server to `$BASE` yourself.
- **Headers on every call:** `Accept: application/json`. After sign-in, also `Authorization: Bearer <token>`.
- **Bodies:** JSON, except questions with pictures, which are `multipart/form-data`.
- **Ids** of conversations and photos are strings. Treat them as opaque.
- **Unknown fields:** ignore them, so that Tessera can add fields later.

| Call | Purpose |
| --- | --- |
| `POST /auth/login` | Sign in |
| `POST /auth/logout` | Sign out this device |
| `GET /me` | The signed-in user, and what their ERP is set up for |
| `PUT /me/claude-key`, `DELETE /me/claude-key` | Save or remove the user's Claude key |
| `POST /lookups` | Scanned code → ERP record |
| `POST /conversations` | Start a conversation |
| `GET /conversations`, `GET /conversations/{id}` | List them, or read one |
| `DELETE /conversations/{id}` | Delete one, with its pictures |
| `POST /conversations/{id}/messages` | Ask a question |
| `POST /conversations/{id}/cancel` | Stop the answer in progress |
| `GET /conversations/{id}/photos/{photo}` | A picture that was sent with a question |

### 2.2 Sign in and sign out

```http
POST $BASE/auth/login
Content-Type: application/json

{
  "erp_url": "erp.example.com",
  "username": "priya@example.com",
  "password": "<password>",
  "device_name": "iPhone"
}
```

```json
{
  "token": "<token>",
  "token_type": "Bearer",
  "expires_at": "2027-01-22T09:30:00+00:00",
  "user": {
    "id": 12,
    "username": "priya@example.com",
    "name": "Priya",
    "email": "priya@example.com",
    "company_id": "7",
    "has_claude_key": false,
    "claude_key_last4": null,
    "erp": {
      "name": "Example ERP",
      "base_url": "https://erp.example.com",
      "lookups": ["barcode", "invoice"],
      "invoice_number_pattern": "INV-\\d{4}-\\d{3,6}"
    }
  }
}
```

- `erp_url`, `username` and `password` are required, at most 255 characters each. `device_name` is optional, at most 100, and is shown in Tessera's sign-in log.
- Tessera accepts the ERP address without `https://`, with a trailing slash, or with a longer path such as `/login`. Send what the user typed. An address typed with `http://` doesn't match an ERP registered with `https://`.
- `name`, `email`, `company_id` and `expires_at` can be `null`.
- The token lasts 30 days by default. There is no refresh call: when it ends, the user signs in again.

| Status | Meaning | App |
| --- | --- | --- |
| 422 | Address, user name or password is wrong. It never says which | Show `message` |
| 422 with `errors` | A field is missing or too long | Check the fields before sending |
| 403 | The user is blocked in Tessera | Show `message` |
| 429 | More than 5 tries a minute for one user name at one ERP, or 20 a minute from one address | Wait for `Retry-After` seconds |
| 503 | The ERP can't be reached | Show `message`, offer to try again |

`POST $BASE/auth/logout`, with no body, returns `{"message": "Signed out."}` and ends this device's token only.

`GET $BASE/me` returns `{"user": { … }}`, the same `user` as above. Call it when the app starts, so that the ERP's settings and `has_claude_key` are current.

**On any call after sign-in:**

- **401:** the token is missing, expired or revoked. Forget it and show sign-in.
- **403:** the user is blocked or their ERP is turned off. Tessera has already ended the token. Forget it, show `message`, then sign-in.

### 2.3 The user's Claude key

```http
PUT $BASE/me/claude-key

{ "api_key": "<the user's Claude key>" }
```

It returns `{"user": { … }}` with `has_claude_key: true` and `claude_key_last4`. The key itself never comes back.

- The key must have 20 to 400 characters and no spaces. Trim it and check this in the app first, so that a 422 always means that Claude refused it.
- **422:** Claude didn't accept the key. **503:** Claude couldn't be reached to check it, and nothing was saved. **429:** more than 10 tries a minute.
- The check doesn't show whether the Claude account has credit (see 5).
- `DELETE $BASE/me/claude-key` removes it and returns the user.
- Scan lookups work without a Claude key. Questions don't.

### 2.4 Look up a scan

The app reads the code on the phone, as it does now, and sends only its text.

```http
POST $BASE/lookups

{ "type": "barcode", "value": "8901234567894" }
```

```json
{
  "record": {
    "type": "product",
    "id": "512",
    "barcode": "8901234567894",
    "sku": "CE-15",
    "name": "Copper elbow 15 mm",
    "detail": "End feed",
    "stock": "37.5000",
    "unit": "kg",
    "rack": "A-02",
    "on_order": "20",
    "price": "95.00",
    "last_cost": "71.00",
    "last_bought": "2026-12-01",
    "supplier": "Example Metals",
    "currency": "INR"
  },
  "matches": 1
}
```

With `{"type": "invoice", "value": "INV-2026-0042"}`:

```json
{
  "record": {
    "type": "invoice",
    "id": "88",
    "number": "INV-2026-0042",
    "supplier": "Example Metals",
    "issued_on": "2026-12-01",
    "due_on": "2026-12-31",
    "purchase_order": "PO-118",
    "tax": "180.00",
    "total": "1180.00",
    "paid": "500.00",
    "currency": "INR",
    "lines": [
      { "id": "301", "name": "Copper elbow 15 mm", "quantity": "10", "amount": "1000.00" }
    ],
    "more_lines": false
  },
  "matches": 1
}
```

Rules that matter in the app:

- **Any field can be `null`,** apart from `type`, `id`, `lines`, `more_lines` and each line's `id`. Not every ERP keeps every value. Hide a missing value. Never show it as 0.
- **Amounts and quantities are strings.** Parse them as `Decimal` with a fixed POSIX locale, never as `Double` or `Int`. They can have trailing zeros, such as `"37.5000"`, so format them before showing or speaking them.
- **Dates** are `YYYY-MM-DD` with no time zone. Read them as calendar days.
- **Not found** is a 200 with `"record": null, "matches": 0`, not an error.
- **`matches` above 1:** several records share the code and `record` is the newest. Tell the user. The count stops at 20.
- **Lines:** at most 100. `more_lines` says that there are others.
- **`value`:** 1 to 128 characters, always a string, or leading zeros are lost. It is matched whole. Upper and lower case and spaces at the ends don't matter, but separators do: `INV/2026/0042` isn't `INV-2026-0042`.
- **UPC and EAN:** a 12-digit code also finds its 13-digit form with a leading zero, and the other way round.
- **What to offer:** only the types in `user.erp.lookups`. The list can be empty.

| Status | `error` | Meaning | App |
| --- | --- | --- | --- |
| 409 | `lookup_not_set_up` | This ERP isn't set up for that type | Show `message`, call `GET /me` again |
| 422 | none | Wrong type, or the value is empty or too long | Don't send such values |
| 429 | none | More than 120 lookups a minute | Wait for `Retry-After` |
| 503 | `erp_unavailable` | The ERP can't be read | Show `message`, offer to try again |
| 503 | `erp_busy` | Too many people are using the ERP at once | Try once more after a few seconds, then show `message` |

A lookup is safe to repeat. A slow ERP can take 20 seconds or a little more, so use a 30-second timeout.

### 2.5 Start a conversation

```http
POST $BASE/conversations

{ "style": "spoken" }
```

```json
{
  "conversation": {
    "id": "01kd5z8y7m3q4r5s6t7v8w9xab",
    "title": null,
    "style": "spoken",
    "erp": "Example ERP",
    "last_message_at": null,
    "created_at": "2026-12-23T09:30:00+00:00"
  }
}
```

It answers with status 201. `spoken` gives one or two plain sentences written to be heard. `text`, the default, gives longer answers for a screen. The style can't change later. `title` is optional, at most 120 characters, and otherwise comes from the first question.

### 2.6 Ask a question

```http
POST $BASE/conversations/{id}/messages

{
  "content": "When did we last buy this?",
  "scan": { "type": "barcode", "value": "8901234567894" },
  "client_id": "0b9d3c1e-6a53-4d0e-9d6c-2f1f6f0f7a11",
  "stream": true
}
```

| Field | Rule |
| --- | --- |
| `content` | Required, at most 8,000 characters. A typed question and a recognised spoken one are sent the same way |
| `scan` | Optional. The code on screen, so that "this" means something. Same types and 128-character limit as a lookup. Send no record: Tessera reads it from the ERP. A code it can't find doesn't stop the question |
| `client_id` | Optional, at most 64 characters. Always send one: a new UUID for each question (see 2.9) |
| `stream` | `true` by default. `false` gives one JSON answer |

**Streamed answer** (`text/event-stream`). Each event is one `event:` line, one `data:` line holding one JSON object, and an empty line:

```
event: text_delta
data: {"type":"text_delta","text":"Let me look that up."}

event: tool_start
data: {"type":"tool_start","name":"search_records"}

event: tool_end
data: {"type":"tool_end","name":"search_records","rows":1,"failed":false}

event: text_delta
data: {"type":"text_delta","text":"You last bought it on the 1st of December, at 71 rupees each."}

event: done
data: {"type":"done","message_id":42,"text":"You last bought it on the 1st of December, at 71 rupees each."}
```

| Event | What the app does |
| --- | --- |
| `text_delta` | May be shown while waiting. **Never speak it:** it can hold words like "Let me look that up", and a piece can be sent again |
| `tool_start` | Claude is reading the ERP. Show or say that the app is checking |
| `tool_end` | That read finished. `rows` can be `null` |
| `done` | The whole answer. **Speak and show this `text`** |
| `error` | `code` and `message`. The question was not answered (see 2.10) |

A stream that ends without `done` or `error` counts as a lost connection (see 2.9).

**With `"stream": false`:**

```json
{
  "message_id": 42,
  "text": "You last bought it on the 1st of December, at 71 rupees each.",
  "tools_used": [ { "name": "search_records", "rows": 1, "failed": false } ]
}
```

Errors then come as `{"error": "<code>", "message": "…"}`. A refusal comes with **status 200** and `"error": "refused"`, so look for `error` before `text`.

I suggest streaming. It costs little more to build, and it tells the app that work is going on while the user waits.

**Timeout:** answers can take a minute or more, and the connection can be silent for a long time meanwhile. Set the request's timeout to 330 seconds. The app uses 25 now.

### 2.7 Pictures

Send the same question as a form upload:

```http
POST $BASE/conversations/{id}/messages
Content-Type: multipart/form-data; boundary=…

content       What is this, and do we stock it?
photos[]      (file, picture.jpg, image/jpeg)
scan[type]    barcode
scan[value]   8901234567894
client_id     5d2f0a77-1c1e-4b52-8a43-0c7f3f1f9e02
stream        true
```

- **Per question:** up to 4 pictures. JPEG, PNG or WebP, at most 1,536 KB each, and at most 2,000 pixels on each side.
- **Whole request:** under 8 MB on Tessera's sample server settings.
- **Per conversation:** 40 pictures and 10 MB in total. Then a question *with pictures* gets `conversation_full`. Questions without pictures go on working.
- **Follow-ups:** Claude still sees earlier pictures of the conversation, so don't send them again.
- **Kept exactly as sent,** so they must carry no location data.
- **Deleted:** at once when the question is cancelled or fails, or the conversation is deleted. Otherwise the whole conversation goes 30 days after it was last used, by default.
- **Cost:** a 720 × 1280 picture costs the user's Claude account roughly half a US cent.

### 2.8 Short video, as still pictures

Claude takes no video, so the app sends a few stills from the last seconds, with the time of each:

```http
POST $BASE/conversations/{id}/messages
Content-Type: multipart/form-data; boundary=…

content         Which box did I just move?
photos[]        (still-1.jpg)
photos[]        (still-2.jpg)
photos[]        (still-3.jpg)
photo_times[]   0
photo_times[]   1.0
photo_times[]   2.1
client_id       9f3b6d1c-2a44-4c1b-8c51-7e0a1d2b3c4d
stream          true
```

- **Up to 8 stills** when `photo_times[]` is there. Without times the limit is 4.
- **One time for each picture, oldest first,** in seconds, never going down. Use a plain number of 0 or more, such as `1.5`. No exponent.
- **Count from the start of the session, not from 1970.** Tessera refuses times with 10 or more digits before the point, and a Unix time has 10.
- Picture size, storage, deletion, `cancel` and `client_id` work as in 2.7. Five questions with 8 stills fill a conversation.
- There is no sound, and Claude can't see what happened between two stills.

### 2.9 One question at a time: cancel and repeat

A conversation answers one question at a time. A second question sent meanwhile gets 409 `answer_in_progress`. **Closing the connection doesn't stop the answer:** Tessera finishes it and saves it.

**Cancel, when the user drops a question:**

```http
POST $BASE/conversations/{id}/cancel
```

```json
{ "cancelled": true }
```

- Wait for this answer before you send the next question. After it, the conversation is free.
- The cancelled question leaves the conversation, and Claude doesn't see it again. If its stream is still open, it ends with `error`, code `cancelled`. Ignore that.
- `false` means that nothing was being answered. Usually the answer had just finished. It can also mean that the cancel arrived before the question did, and then the next question gets `answer_in_progress`: cancel again, then send it once more.

**Repeat, when the connection was lost:** send the same `content` with the same `client_id` to the same conversation.

| What happened to the first try | What the repeat gets |
| --- | --- |
| It was answered | The same answer at once. Claude isn't asked or paid again. `tools_used` is empty |
| It is still being answered | 409 `answer_in_progress`. Wait 10 seconds, then repeat |
| It failed, or never arrived | A normal new try |
| It was cancelled | A normal new try, so don't repeat a question that the user dropped |

- A `client_id` counts within one conversation. The same id with different words gets 409 `client_id_used`, which is a fault in the app.
- Every repeat counts towards the limit of 10 questions a minute.
- If the server stopped in the middle of an answer, the conversation can stay busy for up to 6 minutes. `cancel` frees it at once.

### 2.10 Errors when asking

`Status` applies to `"stream": false`. In a stream, these arrive as an `error` event with the same code. `answer_in_progress` can come either way.

| Code | Status | Meaning | App |
| --- | --- | --- | --- |
| `no_claude_key` | 409 | No key saved | Open the Claude key screen |
| `key_rejected` | 422 | Claude no longer accepts the key | Open the Claude key screen |
| `conversation_full` | 409 | Too long, or no room for more pictures | Start a new conversation and send the question there once |
| `answer_in_progress` | 409 | Another question is being answered | New question: cancel, then send. Repeat: wait 10 seconds |
| `cancelled` | 409 | It was cancelled or its conversation was deleted | Nothing |
| `client_id_used` | 409 | The id belongs to another question | Fix the app |
| `rate_limited` | 429 | The *user's Claude account* is at its limit. There is no `Retry-After` | Say `message` |
| `refused` | 200 | Claude declined | Say `message` |
| `busy`, `unreachable`, `failed` | 503 | Claude can't answer now | Say `message`. The question can be asked again |

These have a status but no code:

| Status | Meaning | App |
| --- | --- | --- |
| 404 | The conversation doesn't exist any more, or isn't this user's | Start a new one and send the question there once |
| 413 | The upload is too large. The body may be HTML, not JSON | Send fewer or smaller pictures |
| 422 with `errors` | A field or picture breaks a rule | Fix the app. Log the field names, not the values |
| 429 with `Retry-After` | Tessera's own limit | Wait that many seconds |
| 500, 502, 504 | Server fault. The body may be HTML | Use the app's own words |

**Which texts to show:** `message` can be shown or spoken when the body also has `error`, in an `error` event, and on 403, 422 and 503 from sign-in and the Claude key. For 401, 404, 413, 429 without `error`, and 422 from any other call, use the app's own words, because those texts are technical.

A question that ends in an error is taken back: it isn't part of the conversation, and its pictures are deleted.

### 2.11 Read and delete conversations

`GET $BASE/conversations?page=1` returns 20 at a time, newest first:

```json
{
  "data": [ { "id": "01kd5z8y7m3q4r5s6t7v8w9xab", "title": "When did we last buy this?", "style": "spoken", "erp": "Example ERP", "last_message_at": "2026-12-23T09:31:10+00:00", "created_at": "2026-12-23T09:30:00+00:00" } ],
  "meta": { "current_page": 1, "last_page": 1, "total": 1 }
}
```

`GET $BASE/conversations/{id}` returns `conversation` and `messages`, oldest first. Each message has `id`, `role` (`user` or `assistant`), `text`, `scan`, `client_id`, `photos` (`id`, `url`, `width`, `height`), `tools_used` and `created_at`.

- One question can be followed by more than one `assistant` message, such as "Let me look that up." and then the answer. **The last one before the next question is the answer.**
- Pictures need the user's token too. Build their address from `$BASE`, the conversation's id and the photo's `id`, rather than using `url`.
- `DELETE $BASE/conversations/{id}` returns `{"message": "Conversation deleted."}`.

### 2.12 Limits in one place

| What | Limit |
| --- | --- |
| Sign-in | 5 a minute for one user name at one ERP, 20 a minute from one address |
| Questions, repeats included | 10 a minute and 300 a day per user |
| Lookups | 120 a minute per user |
| Saving a Claude key | 10 a minute |
| All calls except sign-in and lookups | 60 a minute per user |

---

## 3. App changes, in build order

Steps 1 to 5 and step 7 make the switch. Step 6, short video, is new to the app and can follow in the next release. Keep `SampleERP` until the end, because the sample video and a demo mode need it.

### What stays as it is

`GlassesConnection.swift`, `PhoneCamera.swift`, `ScanVoter.swift`, `AudioRoute.swift`, `Listener.swift`, `Speaker.swift` and `LiveCode.swift`. Reading codes, hearing the question and speaking the answer all stay on the phone.

### Step 1. Tessera client and sign-in (required)

| File | Now | Change |
| --- | --- | --- |
| New `Tessera/TesseraClient.swift` | – | All calls from section 2. Take the request sender as a closure, as `ClaudeDirect.send` does, so tests need no network |
| New `Tessera/Session.swift` | – | Token and `user`. Keep the token in the Keychain, the way `ClaudeKey.swift` keeps the key |
| New `UI/SignInView.swift` | – | ERP address, user name, password. Remember the address and user name if you like, never the password |
| `UI/RootView.swift` | Shows `ConnectView` or `LiveView` | Shows sign-in first when there is no session |
| `UI/ConnectView.swift` | Start screen | Add who is signed in, at which ERP, and Sign out |
| `App/VisionApp.swift`, `App/AppModel.swift` | `init(erp: any ERPService = SampleERP())` | Pass in the Tessera service |
| `Config/Info.plist` | – | One new key for Tessera's address, filled from a build setting |

- **Keychain access:** use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for the token. `ClaudeKey.swift` uses the "when unlocked" one, and a glasses session can go on while the phone is locked.
- **Address:** `//` starts a comment in an `.xcconfig` file and cuts `https://…` short. Keep only the host name there and add `https://` in code. Allow only `https`.
- **Sign out:** cancel an open question, call `/auth/logout`, then forget the token even if that call fails. Also clear `scans` in `AppModel`, which `cleanUp()` doesn't do. The next user may belong to another company.
- **401 and 403:** handle them in one place in the client, so that every screen ends up at sign-in.
- **Never log** the token, password, Claude key, questions or pictures.

**Done when:** a right login opens the app and survives a restart; a wrong one shows Tessera's message; airplane mode gives a clear message; signing out shows sign-in with an empty recent list.

### Step 2. Real records (required)

| File | Now | Change |
| --- | --- | --- |
| New `Tessera/TesseraERP.swift` | – | `ERPService` on top of `POST /lookups`, in place of `SampleERP` |
| `ERP/ERPModels.swift` | Every field is required, `stock`, `onOrder` and `quantity` are `Int`, no currency | Optional fields, `Decimal` quantities, `currency`, `matches`, `more_lines` |
| `ERP/SampleERP.swift` | Used by default | Only for the sample video and demo mode. Adjust to the new types |
| `Scanning/ScanCode.swift` | `InvoiceNumber` has one fixed pattern and rewrites every match as `INV-…-…` | Use `user.erp.invoice_number_pattern` and send the text as printed |
| `Scanning/ScanEngine.swift` | Always looks for barcodes, QR codes and invoice numbers | Take the allowed types and the pattern when scanning starts |
| `App/AppModel.swift` | `Scan.Outcome.failed` has no reason. `begin(_:)` looks up, `open(_:)` shows the old record | Carry Tessera's message in `.failed`. Look a scan up again when it is reopened |
| `UI/ResultCard.swift`, `UI/RecentView.swift` | Show every field, with `stock < 10` in amber | Leave out rows with no value. Show when `matches` is above 1 |
| `Speech/SpokenAnswer.swift` | Always says stock, rack, price, "rupees" | Say only what is there, in the record's currency |
| `Speech/Question.swift` | Answers from any field at once | See below |

- **Quick answers:** when the field asked about is `null`, return `.unknown`, so that the question goes to Tessera. Never answer with 0 or an empty text.
- **Invoice balance:** `balance` is `total - paid` now. If either is missing, the balance is unknown. Show the total and the due date, and don't say "to pay", "paid" or "overdue".
- **Currency:** say "rupees" only for `INR`. With no currency, show the plain number.
- **Invoice pattern:** compile it with `NSRegularExpression`, ignoring case. Send the whole match. When it is `null` or doesn't compile, don't look for invoice numbers in the video.
- **O and 0, I and 1:** `InvoiceNumber.digits` corrects misread letters today. Keep that help: try the text as read first, and only if nothing matches, try a copy in which such letters next to a digit are swapped. Keep the rule that two reads must agree.
- **Long codes:** a QR code can hold more than 128 characters, such as a web address. Ignore those.
- **Speech hints:** `Question.vocabulary` must skip missing names and codes.

**If an ERP has invoice lookups but no pattern,** typing the number becomes the only way in, so idea 1 in section 6 is then required.

**Done when:** a known barcode and a known invoice show the same figures as the ERP; an unknown code says "Not in the ERP"; a product with a missing price shows no price row and never "0"; `37.5` kg shows and is spoken correctly.

### Step 3. The Claude key moves to Tessera (required)

| File | Now | Change |
| --- | --- | --- |
| `UI/ClaudeKeyView.swift` | Checks the key with Claude and saves it on the phone | Sends it to `PUT /me/claude-key`. Then shows "Claude is on, key ending in …" from `claude_key_last4`. Remove calls `DELETE` |
| `Claude/ClaudeDirect.swift` | Calls `api.anthropic.com` | **Delete** |
| `Claude/ClaudeKey.swift` | Keeps the key in the Keychain, service `in.brainbean.vision.claude` | Keep only a one-time clean-up that removes the old item, then delete it in a later release |
| `App/AppModel.swift` | `hasClaudeKey` reads the Keychain. `setClaudeKey`, `fetchAnswer` use it | `hasClaudeKey` is `user.has_claude_key` |
| `UI/LiveView.swift`, `UI/ConnectView.swift` | "Add a Claude key" | Same place, new screen behind it |

- **Old keys:** Keychain items survive an app update and even deleting the app, so remove the old one in code on the first start of the new version. Ask users to enter the key again. Don't send the old key to Tessera without asking, because the app promised that "The key stays on this iPhone".
- **Text on the screen:** say that the key is sent to the company's Tessera server and kept there encrypted, and what goes to Claude (see step 7).
- **No Claude address may stay in the app.** Search the project for `anthropic`, `x-api-key` and `ClaudeDirect`.

**Done when:** a good key turns Claude on, a bad one shows Tessera's message, the key is on no screen and in no log, the old Keychain item is gone after an update from 0.1.3, and a network capture shows no traffic to Anthropic.

### Step 4. Questions through Tessera (required)

| File | Now | Change |
| --- | --- | --- |
| New `Tessera/TesseraChat.swift` | – | An actor that owns the conversation's id and the one open question: ask, cancel, repeat |
| `ERP/ERPModels.swift` | `ask(question, about: record, picture:) -> String?` | `ask(question, scan: ScanCode?, pictures:, clientID:)`, and `cancel()` |
| `App/AppModel.swift` | `ask(_:)` cancels a Swift task and asks again | Cancel at Tessera too, wait for it, then ask |

**Conversation:** start one `spoken` conversation when the first question of a session needs it, and keep it until the session ends. Today every question stands alone; now "and who supplied it?" works.

**Scan:** keep the app's present rule. Send the code of the result on screen as `scan`. With nothing on screen, send none.

**Which questions go to Tessera:** the same ones that go to Claude today. `AppModel.answer(_:)` and `Question.reply` can stay as they are, apart from missing fields (step 2).

**Every place that drops a question must call `cancel`.** These only cancel the Swift task today:

| Place in `AppModel.swift` | When |
| --- | --- |
| `ask(_:)` | A new question replaces the last one |
| `handle(_: Listener.Event)`, case `.hearing` | The user starts to speak |
| `forgetExchange()` | From `closeResult()`, `open(_:)` and `closeMicrophone()`, which `cleanUp()`, `endSession()` and a lost connection also reach |

- Send `cancel` in its own task. If it runs inside the task that was just cancelled, `URLSession` cancels it too.
- Cancel only when a question is really open, not after its answer has arrived.
- Don't cancel because the network dropped. Repeat instead (2.9).

**The user needs a way out while waiting.** The app doesn't listen while it waits for an answer, and with no result on screen the X button ends the session. That was fine for 25 seconds, not for a minute or more. I suggest that X drops the open question first, then closes the result, then ends the session. Listening for "stop" or "cancel" while waiting is better still for people whose hands are full. If you add that, change the `.hearing` case too: today the first word heard drops the question, so talk nearby would do it.

**Reading the stream in Swift:** use `URLSession.bytes(for:)`. Developers report that its `.lines` leaves out empty lines, so don't wait for one to end an event. You don't need it: each `data:` line is a whole JSON object with its own `type`. A sketch, not compiled:

```swift
let (bytes, response) = try await session.bytes(for: request)   // request.timeoutInterval = 330
guard (response as? HTTPURLResponse)?.statusCode == 200 else { /* read the body, map 2.10 */ }

for try await line in bytes.lines where line.hasPrefix("data:") {
    let event = try decoder.decode(Event.self, from: Data(line.dropFirst(5).utf8))
    switch event.type {
    case "tool_start": await showChecking()
    case "done": return event.text ?? ""
    case "error": throw TesseraProblem(code: event.code, message: event.message)
    default: break   // text_delta, tool_end, and anything new
    }
}
throw TesseraProblem.connectionLost   // repeat with the same client_id
```

**Lost connection:** repeat with the same `client_id` every 10 seconds for about a minute, then say that the answer couldn't be fetched, and call `cancel` when the network is back.

**Done when:** all the checks in section 4.3 pass.

### Step 5. Pictures (required, because the app sends them today)

| File | Now | Change |
| --- | --- | --- |
| `Glasses/VideoOutput.swift` | `picture()` gives the newest frame as JPEG, at most 1,280 pixels, quality 0.7 | Stays. It is within Tessera's limits |
| `App/AppModel.swift` | `ask(_:)` sends a picture with every question that goes to Claude, or the scan's photo when the camera is off | Send it only when it helps, see below |
| `Tessera/TesseraClient.swift` | – | Form upload with `photos[]` |

- **When to send one:** the question is about the view (`Question.isAboutTheView`), nothing is on screen, or it asks about looks, such as "is it damaged" or "read this". Questions like "when did we last buy it" need none. This is a suggested rule, so tune it in tests. If you prefer to send one every time at first, that works too, but each conversation then fills after 40 questions or fewer.
- **Upload:** put the form in `httpBody` and use `bytes(for:)`, so that the answer can still stream.
- **Full conversation:** on `conversation_full`, start a new conversation and send the question there once, with no error to the user.
- **Location data:** open a picture that the app made with `CGImageSourceCopyPropertiesAtIndex` and check that it has no GPS entry, for the glasses and for the phone camera.
- **Camera off:** `VideoOutput.clear()` forgets the last frame, so no old picture is sent. Keep that.

**Done when:** "What is this?" is answered from the picture for something that isn't in the ERP; a plain ERP question uploads no picture; the 41st picture opens a new conversation without the user noticing.

### Step 6. Short video as stills (new, can be the next release)

| File | Now | Change |
| --- | --- | --- |
| `Glasses/VideoOutput.swift` | Keeps only the newest frame | Also keep the last 8 stills, about one a second, each with its time since the session began. `clear()` must empty them |
| `Speech/Question.swift` | `isAboutTheView` | Add a check for questions about movement: "what changed", "what did I just…", "which one moved" |
| `App/AppModel.swift` | One picture | Send the stills with their times for those questions, and one picture otherwise |

- Keep finished JPEGs, not the camera's own buffers. Holding those can stop the video.
- Make them off the main thread, and only while the microphone is on and Claude is on. This saves battery and keeps pictures that nobody will use from piling up.
- Format times with a fixed locale and one or two decimals.

**Done when:** after a box is moved, "Which box did I just move?" gets a sensible answer; nothing is kept once the camera is off; the upload stays well under 8 MB.

### Step 7. Privacy, store texts and clean-up (required before users get it)

**Ask permission before the first question goes out.** Apple's guideline 5.1.2(i) asks apps to disclose clearly when personal data goes to a third party, "including with third-party AI", and to get explicit permission first. Show one screen before the user turns Claude on: the question, the record of the scanned item and any pictures go to the company's Tessera server, and from there to Anthropic's Claude. Removing the key withdraws it.

| File | Says now | Must change because |
| --- | --- | --- |
| `Config/Info.plist`, `NSCameraUsageDescription` | The camera reads barcodes and invoice numbers | Pictures can also be sent with a question |
| `Resources/PrivacyInfo.xcprivacy` | Photos and other content, **not linked** to the user, only with a Claude key | Tessera keeps them under a signed-in user, so they are linked. The user name or email used to sign in is probably collected data too |
| `AppStore/listing.md`, App Privacy | Same answers | Same reason |
| `AppStore/listing.md`, privacy policy draft | "Video is not saved or sent to us", "The key is kept in the iPhone's Keychain", ERP part is blank | Stills and pictures are sent and kept, the key is on Tessera, and the ERP part has to be written |
| `AppStore/listing.md`, description | "Add your own Claude API key", what is sent | Goes through Tessera, sign-in needed |
| `AppStore/listing.md`, beta and review notes | "No sign-in is needed", sample codes | Needs a test account or a demo mode |
| `UI/ClaudeKeyView.swift` | "The key stays on this iPhone" | It doesn't any more |
| `README.md` | Sample data, direct Claude | Describe Tessera |

Facts for the privacy policy, from Tessera's code. A person in the company has to approve the wording and the answers to Apple:

- Tessera doesn't store the ERP password. It stores the Claude key encrypted, the user's name, email and ERP user id, and a sign-in log with network address and device name.
- Questions, answers and scanned codes sent with questions are stored under the user. Text-only conversations have no automatic end date.
- Conversations with pictures are deleted 30 days after they were last used, by default.
- Cancelled questions leave the conversation, but their text stays stored until the conversation is deleted. Their pictures are deleted at once.
- Speech is turned into text on the iPhone where it can be, otherwise by Apple. Tessera gets no recordings.

**Add "Delete my questions"** next to Sign out. Apple's guideline 5.1.1(i) asks the policy to explain how a user can have data deleted, and the app has no way to do it today. Read page 1 of `GET /conversations`, delete each one, and repeat until `total` is 0, staying under 60 calls a minute.

**For Apple's review:** guideline 2.1(a) asks for a working demo account when an app has a login, with the server running. A built-in demo mode in its place needs Apple's prior approval. So plan on a test account on a test ERP, and keep "Try with sample data" as an extra. The app doesn't create accounts, so I don't expect the in-app account deletion rule (5.1.1(v)) to apply, but the company should check that.

**Meta:** the app's README says that publishing apps with Meta's toolkit to the App Store isn't supported yet. Check Meta's current guide before planning a public release. TestFlight is the route in use now.

**Done when:** every text above matches what the app does, the permission screen comes before the first question, and a user can delete their questions.

---

## 4. Testing

### 4.1 Before any app code: is the server ready?

Run these with the test login. They need `curl` and `jq`. Type the values into your own terminal, and don't save them in the project.

```bash
BASE="https://YOUR-TESSERA-HOST/api/v1"
curl -sS "$BASE/openapi.yaml" | head -3

printf 'ERP address: '; read -r ERP
printf 'User name: '; read -r NAME
printf 'Password: '; read -rs PASS; echo
TOKEN=$(jq -n --arg e "$ERP" --arg u "$NAME" --arg p "$PASS" '{erp_url:$e,username:$u,password:$p,device_name:"curl"}' \
  | curl -sS "$BASE/auth/login" -H 'Accept: application/json' -H 'Content-Type: application/json' -d @- | jq -r .token)

curl -sS "$BASE/me" -H 'Accept: application/json' -H "Authorization: Bearer $TOKEN" | jq .user.erp
```

- **Sign-in gives 422** although the login is right: the ERP probably isn't registered in Tessera, or under another address. Ask Jay.
- **`lookups` is `[]`:** this ERP has no lookup map yet, so scans can't work. Ask Jay.
- **`invoice_number_pattern` is `null`:** see the note at the end of step 2.

```bash
curl -sS "$BASE/lookups" -H 'Accept: application/json' -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"type":"barcode","value":"A-REAL-BARCODE"}' | jq

ID=$(curl -sS "$BASE/conversations" -H 'Accept: application/json' -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"style":"spoken"}' | jq -r .conversation.id)

# Needs a Claude key saved for this user. -N shows the events as they come.
curl -N "$BASE/conversations/$ID/messages" -H 'Accept: application/json' -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"content":"What data can you see?"}'
```

If all the events appear together at the very end, something in front of Tessera is holding the stream back. Tell Jay. The app still works, but can't show progress.

### 4.2 Automatic tests in `VisionTests`

- Replace `ClaudeTests.swift` with tests for the Tessera client, with the same stand-in sender. Cover each call, each code in 2.10, HTML in place of JSON, and a stream that stops early.
- Extend `AnswerTests.swift` and `QuestionTests.swift` with missing fields, decimal stock, another currency, and an invoice with no `paid`.
- Change `ScanTests.swift`: the invoice pattern comes from outside, separators stay as printed, `null` finds nothing.
- `SampleERP` keeps the sample video and these tests working without a server.

### 4.3 By hand, on a real iPhone

| Try | Expect |
| --- | --- |
| Scan an item, ask "When did we last buy this?" | A spoken answer that matches the ERP |
| Then ask "And who supplied it?" | It still knows which item |
| Ask something slow, then drop it and ask another | Only the second answer is heard, and no `answer_in_progress` reaches the user |
| Drop a question and ask again within a second, five times | The same |
| Switch on airplane mode in the middle of an answer, then off | One answer, and only one question in the conversation |
| Close the app during an answer and open it again | The next question works |
| Ask 11 questions within a minute | A calm "wait a moment", then it works again |
| Sign in with a user who has no Claude key | Scans and quick answers work, and other questions lead to the key screen |
| Have the user blocked in Tessera | Back to sign-in with Tessera's message |
| Use the glasses with the phone away from company Wi-Fi | Everything works on mobile data. The phone is on the glasses' own Wi-Fi then |

---

## 5. Known gaps in Tessera

Found while checking the code. None of them stops you, and the text above already works around them.

| Gap | What it means for the app |
| --- | --- |
| The API description's `servers` address is a placeholder | Set the base URL in your tools yourself |
| A 413 answer comes from the web server as HTML on the sample settings, though the description says JSON | Don't decode a body before checking the status and content type |
| Tessera's own 429 on questions has no `error` field, though the description says so. The `rate_limited` 429 has no `Retry-After` | Treat both fields as optional |
| The description leaves out 429 on several calls, and 422 on `POST /conversations` | Handle both on every call |
| A Claude account with no credit left gives the general `failed` error, which says to try again | After two `failed` answers in a row, also suggest checking the Claude account's credit |
| `GET /conversations/{id}` can list "Let me look that up." as a message of its own | Take the last `assistant` message before the next question |

If the description and this file differ on a field, the description wins, because it is kept with the code.

---

## 6. Optional feature ideas

Not needed for the switch. They are in the suggested order, and Jay decides which to build.

| # | Idea | Why | Today | Uses |
| --- | --- | --- | --- | --- |
| 1 | Type a code by hand | Torn or dirty labels | The camera is the only way in | `POST /lookups` |
| 2 | Say "Checking" aloud | People on glasses can't see that the question was heard | The wait shows only on the phone | `tool_start`, or a short delay |
| 3 | Keep recent scans | Yesterday's items are still there | Lost when the app closes | Save only the codes, for each user, and look them up again |
| 4 | Past questions and answers | Read a figure again later | Answers leave the screen after about 10 seconds | `GET /conversations` |
| 5 | Let the user choose when a picture is sent | Privacy and Claude cost | A picture goes with every question to Claude | App only |
| 6 | More document types | Purchase orders, delivery notes, rack labels | Products and invoices | Needs work in Tessera first |
| 7 | More languages | Hindi and others | Indian English only | Apple's speech first |

Suggested for the first release: 1, 2 and 3.

---

## 7. Questions for Jay

1. What is Tessera's base URL? Is there a separate one for testing?
2. Which ERP should I test with, and are its lookup map and entity map set up? Without the first, scans don't work. Without the second, Claude can't answer from the ERP.
3. Which barcodes and invoice numbers can I use, and what should they show?
4. Does the test ERP give an invoice number pattern?
5. Which of the ideas in section 6 go into the first release?
6. Should short video be in the first release or the one after?
7. Should the app keep "Try with sample data" for people without a login?
8. Who approves the privacy policy, the answers to Apple and the permission screen's text?
9. Is 30 days right for pictures, and should text-only questions also be deleted after some time?
10. Will this release go out through TestFlight only?
11. Is an Android version planned? The API is the same for it.
