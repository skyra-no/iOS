# Guide: Skyra surveys in an app without the SDK (DIY)

How to show Skyra surveys in an app when you don't use this package.

> [!WARNING]
> **Talk to us first**
> The decision service follows Skyra's decision contract and is stable. The
> store format in part 2 is the widget's own and can still change. Contact
> [support@skyra.no](mailto:support@skyra.no) before you ship a DIY integration.

This page describes how your app talks to Skyra. How you build the rest of the app is
up to you. The survey is set up in the dashboard the same way as for the package, see
[what you need](Installation.md#what-you-need).

## 1. The decision service

Send this request each time the screen or one of the traits changes.

**Example:** a visitor on the checkout screen who has already finished the survey
`acme/feedback`.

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

`url` is always `null`. That's how Skyra knows the request comes from an app, so it only
returns surveys set to run in the app. `skyraState` is what the app remembers about the
visitor, from part 2.

| Field | Required | What to send |
| --- | --- | --- |
| `version` | Yes | `1` |
| `org` | Yes | Your organisation's slug, such as `acme` |
| `type` | Yes | `"inline"` |
| `url` | Yes | `null`, written out |
| `device` | Yes | `"mobile"` or `"tablet"` |
| `timeZone` | Yes | The device's time zone, such as `Europe/Oslo`, at most 64 characters. Send `"UTC"` if you don't have one |
| `language` | No | The language you'd like surveys in, such as `nb` or `en-GB`. Leave it out if you don't set one |
| `locale` | No | The device's language with a hyphen, such as `nb-NO`. Leave it out if you don't have one |
| `traits` | Yes | All traits for this moment, including unchanged ones, with `"channel": "app"` added last |
| `skyraState` | Yes | The visitor's store from part 2, without `progress` |

Traits are at most 50, `channel` included. Names use letters, digits, `_` and `-` and
start with a letter or digit, up to 100 characters. Values are text, up to 256
characters.

The `User-Agent` must name your app, its version and the operating system, such as
`AcmeApp/4.2 (iOS 18.1)`.

A few rules for sending it:

- **Give up after 1.5 seconds, and don't try again.** A slow answer would hold up the
  screen.
- **Ask once per screen or trait change.**
- **Don't cache the answer.** It's only right for that visitor at that moment.
- **Keep the body under 64 KB.** Skyra refuses larger requests. Long trait values are the
  usual cause.
- **No cookies, and don't follow redirects.** Skyra doesn't use cookies, and the request
  should only ever go to `ingest.skyra.no`.

### The answer

Skyra answers with the surveys the visitor may see, in order.

**Example:**

```json
{
  "version": 1,
  "popup": null,
  "inline": [{ "slug": "acme/checkout", "language": "nb" }],
  "rulesVersion": 1795695091445789
}
```

Read only `version` and `inline`. Each survey in `inline` has a `slug` (`organisation/survey`)
and the `language` to show it in. Ignore every other field, including ones that aren't in
this example: Skyra can add more.

If the list is empty, show nothing. If there are several, show the first. Don't filter or
reorder the list. Skyra has already applied the audience rules, the share of visitors and
the retake and retrigger times.

Show nothing at all if the answer has a status other than 200, a `version` other than `1`,
or a survey that doesn't belong to your organisation or lacks a slug or language. A 404
means Skyra doesn't know the organisation.

## 2. The store

Skyra keeps nothing about the visitor between requests. The app keeps the visitor's
state, one per organisation, and sends it with every request. Store it however you like,
as long as it survives the app being closed.

**Example:** the visitor from part 1, now halfway through `acme/checkout`.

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

### The visitor ID

`visitorId` is a [ULID](https://github.com/ulid/spec) in capital letters. Create it the
first time the app needs it, before the first request, and keep it for as long as the app
is installed. A new ID means a new visitor: finished surveys come back at once.

### Each survey

| Field | What it holds |
| --- | --- |
| `state` | Where the visitor stands: `Capture`, `Completed` or `Rejected` |
| `lastSync` | When that happened, in Unix milliseconds |
| `sessionId` | The survey session, a ULID. Optional |
| `progress` | Where the visitor is in a survey they're answering, so they can continue there. Only kept while the state is `Capture` |

The widget writes these through Skyra Store, below:

| State | When the widget writes it |
| --- | --- |
| `Capture` | As soon as the survey has loaded, before the first answer. It stays `Capture` while the visitor answers, and if they leave and come back |
| `Completed` | After the last answer. If the survey ends with a thank-you card, as soon as the card shows |
| `Rejected` | When the visitor closes the survey with × before finishing |

Older data can also hold `Selected`. Accept it as a valid state.

### How long to keep it

Keep each survey's state for at least as long as its longest retake or retrigger time,
up to 12 months. The package keeps it for 400 days.

### Hand the store to the widget (Skyra Store)

The page gives the widget a `store` in `SKYRA_CONFIG` to read from and write to, and
passes everything it writes on to the app. This script goes on the page, before the widget's script (see part
3):

```html
<script>
  (() => {
    // The visitor's store, in the widget's format (see below)
    const saved = { state: { _id: "01JDQ8Z5T6W7X8Y9ZABCDEFGHJ" }, progress: {} }
    const send = () => { /* pass `saved` on to your app */ }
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

Use the same traits as in the request. With `channel` set to `app`, the widget shows app
surveys only.

Leave `state.clear()` empty, as above, so the visitor's history survives if a script on
the page clears the widget's storage.

### The widget's format

The widget reads and writes the store in its own format. For the store above:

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

The visitor ID goes in `state._id`. Each survey goes under its slug in `state`, and its
progress under its slug in `progress`. The progress holds more than shown here: read only
`lastSync` and `_owner.sessionId`, and keep the rest as it is.

Always include both `state` and `progress`, also for a new visitor
(`{ "state": { "_id": "…" }, "progress": {} }`). Without `progress` the widget fails.

### Take back what the widget writes

The widget writes after every step, and `send` passes the whole store to the app each time,
sometimes twice in a row with the same content. Ignore messages from frames embedded in
the page. For each message:

1. Take `state._id` as the visitor ID. If it isn't a valid ULID, ignore the message.
2. Every other key in `state` is a survey, except `_l`, which holds a language the visitor
   picked. The package doesn't keep `_l`.
3. A survey that has `progress` is being answered. Save it as `Capture` with that
   progress, timed by the progress's own `lastSync` (or the survey's, if it has none),
   with the session from `_owner.sessionId` (or the survey's). Skip this if the survey
   is already `Completed` or `Rejected` at the same time or later.
4. Combine the result with your copy (below) and save it.

### Combine the widget's copy with yours

If you keep your own copy of the state as well as the widget's, combine them so that
nothing is lost, and so that the same message twice changes nothing:

- **Visitor ID:** keep the earliest one.
- **Each survey:** the entry with the later `lastSync` wins. On equal times, the state
  further along wins: `Selected`, then `Capture`, `Rejected`, `Completed`.

## 3. Rendering

Show the survey in a web view, on a page with a `<skyra-survey>` element for the slug
Skyra returned, the Skyra Store script from part 2, and the widget's script:

```html
<!doctype html>
<html lang="nb">
  <head>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      html, body { margin: 0; background: transparent; }
      #skyra {
        display: flow-root;
        padding: 12px 16px;
        --skyra-app-chrome-position: static;
      }
      skyra-survey { display: block; }
    </style>
    <script>/* the Skyra Store script from part 2 */</script>
    <script src="https://survey.skyra.no/skyra-survey.js"></script>
  </head>
  <body>
    <div id="skyra"><skyra-survey slug="acme/checkout"></skyra-survey></div>
  </body>
</html>
```

- Set `<html lang>` to the survey's `language` from the answer.
- `--skyra-app-chrome-position: static` gives the close button (×) its own row above
  the heading.
- Load the page with an `https` base URL. The host doesn't have to exist; nothing is
  loaded from it.
- Build the page each time you show a survey, so it holds the store as it is right then.

### Close the web view

Your app closes the web view:

- **On `Rejected`, close it at once.** The visitor pressed ×, and the survey stays away
  until its **Retrigger after** time has passed.
- **On `Completed`, close it after about 3 seconds.** A survey that ends with a thank-you
  card is `Completed` as soon as the card shows, and the card needs time to be read. The
  card has no ×, and its button changes nothing.

If the app removes the web view while the survey is still `Capture`, nothing is written.
The survey comes back next time, at the question where the visitor left off.

## Common mistakes

These fail silently: surveys show too often or come back too early.

| Problem | Cause | Solution |
| --- | --- | --- |
| Finished surveys come back at once | The visitor ID was lost or replaced | Create it once and keep it |
| Retake and retrigger times never apply | Times saved in seconds | Use milliseconds |
| Surveys show at the wrong times | The app filters or reorders the list | Show the list as it comes |
| Audience rules don't match | Only changed traits are sent | Send all traits every time |
| A finished survey comes back | The widget's copy overwrote the app's | Combine the two copies |
| Surveys come back too early on one device | That device's clock is behind | Nothing the app can do. It's rare and only affects that device |

## Need help?

> [!WARNING]
> Contact us at [support@skyra.no](mailto:support@skyra.no)
