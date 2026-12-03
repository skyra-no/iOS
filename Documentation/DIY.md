# Integrate without the SDK (DIY)

Use this page if you show Skyra surveys in an app without this package. It describes
what the package does, so you can build the same thing.

The survey itself still runs in Skyra's widget in a web view, as in the
[integration guide](Installation.md). You build three things around it:

1. **The decision request**: ask Skyra which surveys this visitor may see.
2. **The store**: keep the visitor's ID and survey history on the device.
3. **The web view bridge**: hand the store to the widget and take back what it writes.

Skyra decides everything: audience, share of visitors, retake and retrigger times. Your
app never filters, reorders or holds back a survey itself.

The dashboard setup and what Skyra switches on for you are the same as in
[what you need](Installation.md#what-you-need).

> **Status.** The decision request in section 1 is version 1 of Skyra's decision
> contract and is stable. The store's format inside the web view (section 3) follows
> the widget's own format and is not yet a published contract. Talk to Skyra before you
> ship a DIY integration, so a widget change doesn't break it.

## 1. The decision request

Send this request when the screen or a trait changes. In the example, the visitor is on
the checkout screen and has already completed `acme/feedback`.

```http
POST https://ingest.skyra.no/v1/decide
Content-Type: application/json
Cache-Control: no-store
User-Agent: AcmeApp/4.2 (iOS 18.1)

{
  "version": 1,
  "org": "acme",
  "type": "inline",
  "url": null,
  "device": "mobile",
  "timeZone": "Europe/Oslo",
  "language": "nb",
  "locale": "nb-NO",
  "traits": { "screen": "checkout", "channel": "app" },
  "skyraState": {
    "visitorId": "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ",
    "surveys": {
      "acme/feedback": { "state": "Completed", "lastSync": 1795000000000 }
    }
  }
}
```

### Headers

| Header | Value |
| --- | --- |
| `Content-Type` | `application/json`. |
| `Cache-Control` | `no-store`. |
| `User-Agent` | Required. Your app's name and version and the operating system, such as `AcmeApp/4.2 (iOS 18.1)`. |

### Body

| Field | Required | Value |
| --- | --- | --- |
| `version` | Yes | `1`. |
| `org` | Yes | Your organisation's slug, such as `acme`. |
| `type` | Yes | `"inline"`. |
| `url` | Yes | `null`, sent explicitly. A missing URL is how Skyra knows the request comes from an app. |
| `device` | Yes | `"mobile"` or `"tablet"`. |
| `timeZone` | Yes | An IANA name such as `Europe/Oslo`, at most 64 characters. Send `"UTC"` if you have no valid name. |
| `language` | No | The language you'd like surveys in, such as `nb` or `en-GB`. Leave the key out rather than send `null`. |
| `locale` | No | The device's preferred language as a tag with a hyphen, such as `nb-NO`, not `nb_NO`. Leave it out if you don't have one. |
| `traits` | Yes | All traits for this moment, not only the changes, with `"channel": "app"` set last so nothing overwrites it. At most 50 traits, `channel` included. Names are letters, digits, `_` and `-`, starting with a letter or digit, at most 100 characters. Values are strings of at most 256 characters. |
| `skyraState` | Yes | The whole store from section 2, without `progress`. |

### Sending it

- Keep the body under 64 KB.
- Give up after 1.5 seconds, and don't retry.
- Don't send it in a loop.
- Don't follow redirects, cache the answer or send cookies.

### The answer

Skyra answers with the surveys this visitor may see now. For the request above, where
the visitor already finished `acme/feedback`, it could be another survey:

```json
{
  "version": 1,
  "popup": null,
  "inline": [{ "slug": "acme/checkout", "language": "nb" }],
  "rulesVersion": 1795695091445789
}
```

| Field | Value |
| --- | --- |
| `version` | `1`. |
| `inline` | The surveys to show, in order, possibly empty. Each has a `slug` (`organisation/survey`, starting with your organisation) and the `language` to show it in. |

Read only these two fields and ignore the rest, including `popup` and `rulesVersion`.
The answer can hold fields that aren't in this example, and new ones can be added.

Show the surveys in `inline` as they are, in their order. An empty list means nothing to
show. Treat these as errors and show nothing: a status other than 200 (404 means Skyra
doesn't know the organisation), a `version` other than `1`, or any malformed entry in
`inline`.

## 2. The store

Keep one store per organisation on the device. This is the visitor from section 1, now
halfway through `acme/checkout`:

```json
{
  "visitorId": "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ",
  "surveys": {
    "acme/feedback": { "state": "Completed", "lastSync": 1795000000000 },
    "acme/checkout": {
      "state": "Capture",
      "lastSync": 1795100000000,
      "sessionId": "01JDQ9A1B2C3D4E5F6G7H8J9KM",
      "progress": { }
    }
  }
}
```

**`visitorId`** is a [ULID](https://github.com/ulid/spec) in upper case: 10 characters of
creation time in milliseconds, then 16 random characters. Create it once, the first time
you need it, and keep it for as long as the app is installed. Never create a new one
while the old one exists.

Each survey entry has:

| Field | Value |
| --- | --- |
| `state` | `Capture`, `Completed` or `Rejected`, see the table below. `Selected` is accepted, but the widget never writes it for an app survey. |
| `lastSync` | When that state was reached, in Unix **milliseconds**. |
| `sessionId` | Optional. A ULID, from the widget. |
| `progress` | Optional. The widget's own object for a survey in progress, so the visitor can continue at the same question. Keep it only while `state` is `Capture`. |

The widget writes these entries through the bridge in section 3. Your app doesn't set
states itself.

| State | When the widget writes it |
| --- | --- |
| `Capture` | As soon as the survey has loaded and its session started, before the first answer. It stays `Capture` while the visitor answers, and when they leave and come back. |
| `Completed` | After the last answer. If the survey ends with a thank-you card, when the visitor presses that card's own button. |
| `Rejected` | When the visitor presses the close button (×) on a question before finishing. |

Every time you read or write the store, drop entries that are:

- for another organisation;
- last changed 400 days ago or more;
- dated more than 5 minutes after the device's clock;
- carrying a `sessionId` that isn't a ULID.

Also keep at most 200 entries, the most recent ones. Keep all progress under 1 MB
together, dropping the oldest progress first, and drop progress for one survey that is
over 64 KB.

## 3. The web view bridge

The widget doesn't talk to your app directly. Your page gives it a `store` in
`SKYRA_CONFIG`; the widget reads the visitor's state from it and writes every change
back to it, and your page passes each write on to the app.

### What the widget reads

The widget keeps the store in its own shape. For the store in section 2:

```json
{
  "state": {
    "_id": "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ",
    "acme/feedback": { "state": "Completed", "lastSync": 1795000000000 },
    "acme/checkout": { "state": "Capture", "lastSync": 1795100000000, "sessionId": "01JDQ9A1…" }
  },
  "progress": {
    "acme/checkout": { "lastSync": 1795100000000, "_owner": { "sessionId": "01JDQ9A1…" } }
  }
}
```

- `state._id` is the visitor ID.
- Each survey's `state`, `lastSync` and `sessionId` go under its slug in `state`.
- Each survey's progress goes under its slug in `progress`. The progress object holds
  more than shown here; `lastSync` and `_owner.sessionId` are the only fields you read.
  Store and hand back the rest unchanged.
- Both `state` and `progress` are always there. For a new visitor it's
  `{ "state": { "_id": "<visitorId>" }, "progress": {} }`. Without `progress`,
  `progress.read` throws inside the widget.

### The page

Load the survey page from the [integration guide](Installation.md#4-show-the-survey-in-a-web-view)
with an `https` base URL, and replace `widgetConfig()` with this script, before the
widget's script:

```html
<script>
  (() => {
    // Your store in the widget's shape, as above.
    const saved = { state: { _id: "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ" }, progress: {} }
    const send = () => { /* post `saved` to your app */ }
    window.SKYRA_CONFIG = {
      org: "acme",
      traits: { "screen": "checkout", "channel": "app" },
      store: {
        state: {
          read: () => saved.state,
          write: state => { saved.state = state; send() },
          clear: () => {},
        },
        progress: {
          read: slug => saved.progress[slug] ?? null,
          write: (slug, progress) => { saved.progress[slug] = progress; send() },
          clear: slug => { delete saved.progress[slug]; send() },
        },
      },
    }
  })()
</script>
```

- Build the page each time you show a survey, with the store as it is then. The visitor
  ID must exist before that (section 2).
- `traits` are the same traits you sent in the decision request, `channel` included.
  With `channel: "app"`, the widget asks for app surveys and never starts a website popup.
- `state.clear()` stays a no-op, as in the package. The widget calls it only when a page
  script removes the whole state through the widget's storage API, never during a
  survey, and the store should keep the visitor ID and history.

### Taking back what the widget writes

The widget writes after each step, and `send` posts the whole object to your app each
time, sometimes twice in a row with the same content. Accept messages from your own
page only, not from frames embedded in it. For each message:

1. Take `state._id` as the visitor ID. Ignore the message if it isn't a valid ULID.
2. Every other key in `state` is a survey entry, except `_l`. `_l` is the language the
   visitor picked in the survey. The package drops it and never hands it back, so the
   next show uses the language from the decision. Do the same.
3. A survey with an entry in `progress` is being answered: store it as `Capture` with
   that progress. Its time is the progress's own `lastSync`, or the entry's time if it
   has none. Its session is `progress._owner.sessionId`, or the entry's. Skip this step
   when the entry already says `Completed` or `Rejected` at the same time or later.
4. Merge the result into your store with the rules below, and save it. Merging the same
   message twice leaves the store unchanged.

### Merging two copies

Use the same rules everywhere you combine two copies of the store:

- **Visitor ID:** keep the one created first. Comparing the two IDs as upper-case text
  compares their times. Refuse an incoming ID that claims to be created more than 5
  minutes after the device's clock.
- **Each survey:** the entry with the later `lastSync` wins. On equal times, the state
  further along wins: `Selected` < `Capture` < `Rejected` < `Completed`. On the same
  state and time, keep whichever side has a `sessionId`, and take the incoming progress.

### Closing the web view

The widget doesn't close the web view itself. Close it when a survey turns `Completed`
or `Rejected`:

- Every question has a close button (×). Pressing it writes `Rejected`, and the survey
  stays away until its **Retrigger after** time has passed.
- A thank-you card at the end has no ×. After the last answer the card shows and nothing
  new is written yet, so keep the web view open. The card's own button writes
  `Completed`.
- If your app removes the web view while the survey is still `Capture`, nothing is
  written. The survey comes back on the next request, at the question where the visitor
  left off.

## Mistakes that don't show as errors

These all look like they work, but surveys show too often, or come back too early:

- **Losing or replacing the visitor ID.** The visitor becomes someone new: finished
  surveys come back at once, and the draw for the share of visitors starts over.
- **Times in seconds instead of milliseconds.** Every entry looks decades old and is
  pruned, so retake and retrigger times never apply.
- **Filtering the list in the app.** Skyra has already decided. Showing a different list
  breaks retake, retrigger and the share of visitors.
- **Sending only changed traits.** Send all of them every time.
- **Skipping the merge.** Writing the widget's copy over yours can lose a finished survey
  or the visitor ID.
- **Wrong device clock.** Skyra measures retake and retrigger from `lastSync` with its own
  clock, so a clock that is behind ends them early.
