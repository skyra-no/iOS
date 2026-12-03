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

> **Status.** The decision request follows Skyra's versioned decision contract and is
> stable. The store's format inside the web view (section 3) follows the widget's own
> format and is not yet a published contract. Talk to Skyra before you ship a DIY
> integration, so a widget change doesn't break it.

The dashboard setup and the features to switch on are the same as in
[what you need](Installation.md#what-you-need).

## 1. The decision request

```http
POST https://ingest.skyra.no/v1/decide
Content-Type: application/json
Cache-Control: no-store
User-Agent: AcmeApp/4.2 (iOS 18.1)
```

```json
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

| Field | Required | Value |
| --- | --- | --- |
| `version` | Yes | `1`. |
| `org` | Yes | Your organisation's slug, such as `acme`. |
| `type` | Yes | `"inline"`. |
| `url` | Yes | `null`, sent explicitly. A missing URL is how Skyra knows the request comes from an app. |
| `device` | Yes | `"mobile"` or `"tablet"`. |
| `timeZone` | Yes | An IANA name such as `Europe/Oslo`, at most 64 characters. Send `"UTC"` if you have no valid name. |
| `language` | No | The language your app shows, such as `nb` or `en-GB`. Leave the key out rather than send `null`. |
| `locale` | No | The device's preferred language as a tag with a hyphen, such as `nb-NO`, not `nb_NO`. Leave it out if you don't have one. |
| `traits` | Yes | All traits for this moment, not only the changes. Always include `"channel": "app"`. |
| `skyraState` | Yes | The whole store from section 2, without `progress`. |

Traits:

- at most 50 traits, `channel` included;
- names of letters, digits, `_` and `-`, starting with a letter or digit, at most 100
  characters;
- values are strings of at most 256 characters;
- set `channel` to `"app"` last, so nothing else can overwrite it.

The User-Agent must describe your app, for example `AcmeApp/4.2 (iOS 18.1)`. The
package sends `Skyra-iOS/<version> (<app>/<version>; <OS> <version>)`.

Limits:

- keep the body under 64 KB;
- give up after 1.5 seconds and don't retry;
- don't follow redirects, cache the answer or send cookies;
- ask when the screen or a trait changes, never in a loop.

### The answer

```json
{
  "version": 1,
  "popup": null,
  "inline": [{ "slug": "acme/feedback", "language": "nb" }],
  "rulesVersion": 1795695091445789
}
```

- Any status other than 200 is an error. 404 means Skyra doesn't know the organisation.
- `version` must be `1`, and `inline` must be a list.
- Each entry has a `slug` (`organisation/survey`, starting with your organisation) and
  the `language` to show it in.
- Read only `inline`, and ignore every other field. The answer can hold fields that
  aren't in this example, and new ones can be added.
- Show the list as it is, in its order. An empty list means nothing to show.
- The package treats one malformed entry as a malformed answer and shows nothing.

## 2. The store

One store per organisation, on the device:

```json
{
  "visitorId": "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ",
  "surveys": {
    "acme/feedback": {
      "state": "Capture",
      "lastSync": 1795000000000,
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

In the decision request, `skyraState` is the store with `progress` removed.

## 3. The web view bridge

Load the survey page from the [integration guide](Installation.md#4-show-the-survey-in-a-web-view)
with an `https` base URL, and replace `widgetConfig()` with your own script, run before
the widget's script:

```html
<script>
  (() => {
    // The store as the widget reads it (see below). Always both keys:
    // { "state": { "_id": "<visitorId>", … }, "progress": {} } for a new visitor.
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

- `traits` must be the same traits you sent in the decision request, `channel` included.
  With `channel: "app"`, the widget asks for app surveys and never starts a website popup.
- Build the page each time you show a survey, so `saved` holds the current store.
- `saved` must always have both `state` and `progress`. For a new visitor, `progress`
  is `{}`. Without it, `progress.read` throws inside the widget.
- Create the visitor ID before you build the page, the first time you need it: before
  the first decision request, and keep it (section 2).
- `send` posts the whole object back to the app, on every change.
- The widget sends after each step, sometimes twice in a row with the same content.
  Merging the same message twice must leave the store unchanged; the merge rules below
  do.
- Accept messages from your own page only, not from frames embedded in it.
- `state.clear()` stays a no-op, as in the package. The widget calls it only when a
  page script removes the whole state through the widget's storage API, never during a
  survey, and the store should keep the visitor ID and history.

The widget reads and writes the store in its own shape:

```json
{
  "state": {
    "_id": "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ",
    "acme/feedback": { "state": "Capture", "lastSync": 1795000000000, "sessionId": "01JDQ9A1…" }
  },
  "progress": {
    "acme/feedback": { "lastSync": 1795000000000, "_owner": { "sessionId": "01JDQ9A1…" } }
  }
}
```

The widget's progress object holds more than this. `lastSync` and `_owner.sessionId` are
the only fields you read; store and hand back the rest unchanged.

To turn your store into this, put `visitorId` in `state._id`, each survey's `state`,
`lastSync` and `sessionId` under its slug in `state`, and its progress under its slug in
`progress`.

To read back what the widget sent:

1. Take `state._id` as the visitor ID. Ignore the message if it isn't a valid ULID.
2. Every other key in `state` is a survey entry, except `_l`. `_l` is the language the
   visitor picked in the survey. The package drops it and never hands it back, so the
   next show uses the language from the decision. Do the same.
3. A survey with an entry in `progress` is being answered: store it as `Capture` with
   that progress. Its time is the progress's own `lastSync`, or the entry's time if it
   has none. Its session is `progress._owner.sessionId`, or the entry's. Skip this step
   when the entry already says `Completed` or `Rejected` at the same time or later.
4. Merge the result into your store (below) and save it.

The widget doesn't close the web view itself. Close it when a survey turns `Completed` or
`Rejected`:

- Every question has a close button (×). Pressing it writes `Rejected`, and the survey stays
  away until its **Retrigger after** time has passed.
- A thank-you card at the end has no ×. After the last answer the card shows and nothing
  new is written yet, so keep the web view open. The card's own button writes `Completed`.
- If your app removes the web view while the survey is still `Capture`, nothing is
  written. The survey comes back on the next request, at the question where the visitor
  left off.

### Merging two copies

Use the same rules everywhere you combine two copies of the store:

- **Visitor ID:** keep the one created first. Comparing the two IDs as upper-case text
  compares their times. Refuse an incoming ID that claims to be created more than 5
  minutes after the device's clock.
- **Each survey:** the entry with the later `lastSync` wins. On equal times, the state
  further along wins: `Selected` < `Capture` < `Rejected` < `Completed`. On the same
  state and time, keep whichever side has a `sessionId`, and take the incoming progress.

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
