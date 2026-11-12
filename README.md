# giveluv

Syncs adopters from [Shelterluv](https://www.shelterluv.com) into
[Givebutter](https://givebutter.com) contacts.

- Dedupes on email against every existing Givebutter contact, including each
  contact's additional addresses.
- Creates recent adopters subscribed and tagged `giveluv-active`.
- Creates older adopters unsubscribed and tagged `giveluv-inactive`, so they
  exist in Givebutter but stay out of appeals.
- Adds each new contact's phone number and postal address as separate
  follow-up updates, so a value Givebutter rejects never costs the contact.
- Can write a CSV of everything it would do, for review before a real run.
- Skips any address on a hand-edited exclusion list.
- Never edits or removes a contact it didn't create.

## Install

Requires Ruby 3.2 or newer.

```sh
bundle install
bundle exec rake install   # builds the gem and installs the giveluv command
```

## Set up

```sh
giveluv init
```

This creates two files and prints where they are:

| File | Default location | Purpose |
| --- | --- | --- |
| `config.yml` | `~/.config/giveluv/` | API keys and settings |
| `exclusions.txt` | `~/.config/giveluv/` | Addresses to ignore |

The database lives at `~/.local/state/giveluv/giveluv.db`. All three locations
follow `XDG_CONFIG_HOME` and `XDG_STATE_HOME` when those are set.

### API keys

Put the keys in `config.yml`, or set `SHELTERLUV_API_KEY` and
`GIVEBUTTER_API_KEY` in the environment. An environment variable wins over the
file. `giveluv init` creates the file readable only by you, and giveluv warns
if it finds it readable by others.

### Settings

```yaml
shelterluv_api_key:
givebutter_api_key:
active_months: 24            # the default for --months
active_tag: giveluv-active
inactive_tag: giveluv-inactive
country: US                  # sent with addresses; Shelterluv stores none
```

### Exclusions

One address per line in `exclusions.txt`. Anything after a `#` is a comment.

```
pat@example.com     # asked not to be contacted, 2026-03
```

An excluded address is ignored completely: giveluv won't create it and won't
touch a contact that already exists in Givebutter.

## Use

```sh
giveluv full --dry-run             # summarize what a full sync would do
giveluv full --report review.csv   # the same, plus a CSV listing every adopter
giveluv full                       # sync every adopter
giveluv incremental                # sync adopters since the previous sync
giveluv status                     # last sync, totals, file locations
```

| Option | Commands | Effect |
| --- | --- | --- |
| `--months N` | both | Adopters who last adopted more than N months ago are created inactive. |
| `--force` | `full` | Activates contacts giveluv created as inactive that now fall inside the window. |
| `--dry-run`, `-n` | both | Summarizes what would happen. Changes nothing in Givebutter or the database. |
| `--report FILE` | both | Like `--dry-run`, and also writes a CSV to FILE with one row per adopter. |
| `--verbose` | both | Logs each adopter to stderr. |

The command exits non-zero if any adopter failed, so cron can alert on it.
A rejected phone number or address is a warning, not a failure.

### Reviewing before a real run

```sh
giveluv full --report ~/Desktop/giveluv-review.csv
```

The CSV opens in Excel, Numbers or Google Sheets. Each row is one Shelterluv
adopter, in the order Shelterluv returned them:

| Column | Contents |
| --- | --- |
| Action | `Create, subscribed`, `Create, unsubscribed`, `Re-subscribe`, or `Skip` |
| Reason | Why, in a sentence: "Adopted in the last 24 months", "Already in Givebutter", ... |
| First name, Last name, Email | As Shelterluv has them. An unusable email is shown as typed. |
| Phone | The normalized number, written as `(530) 555-0100`. An unusable one is shown as typed and marked `(not usable)`. |
| Street, Unit, City, State, ZIP | The address that would be added to a created contact |
| Shelterluv ID | The person's internal ID |
| Givebutter ID | The contact the email matched, when there is one |

Phone and address are only ever added to contacts giveluv creates, so on a
`Skip` row they are there to identify the person, not as a pending change.
Values beginning with `=`, `+`, `-` or `@` get a leading apostrophe so a
spreadsheet can't run them as formulas. Numbers outside North America, which
start with `+`, show that apostrophe.

`--report` combines with `--months` and `--force`, so the reviewer sees exactly
what that real command would do.

### Widening the window later

```sh
giveluv full --months 36 --force
```

`--force` re-subscribes a contact and swaps its tag only when all of these hold:

- the adopter is inside the new window;
- giveluv's own database says it created that contact as inactive;
- the contact still carries the inactive tag in Givebutter.

Removing the tag by hand in Givebutter is therefore enough to keep `--force`
away from a contact. The window never works in reverse: a contact created
active stays active as its adoption ages.

## What each adopter becomes

Every adopter read from Shelterluv ends up in exactly one row of the summary:

| Summary row | Meaning |
| --- | --- |
| Created active | New contact, subscribed, tagged active |
| Created inactive | New contact, unsubscribed, tagged inactive |
| Activated | Existing inactive contact switched to active by `--force` |
| Already in Givebutter | Email matched an existing contact; left alone |
| Excluded | Email is on the exclusion list |
| No usable email | Blank or malformed address in Shelterluv |
| Duplicate email | Same address as an earlier adopter in this run |
| Failed | Givebutter rejected the contact; see the warning for why |

Below those rows the summary counts phone numbers added, rejected by
Givebutter, and unusable, and addresses added and rejected.

### How a contact is created

1. The contact is created with the adopter's name and email, plus an external
   ID of `shelterluv-<Internal-ID>`.
2. If Shelterluv has a usable phone number, it is added in a second request,
   with text messages switched off.
3. If Shelterluv has a complete address (street, city, state and ZIP), it is
   added in a third request. An inactive contact is also unsubscribed from
   mail; `--force` turns mail back on along with email.

If Givebutter rejects step 2 or 3, giveluv logs a warning, counts it, and
moves on. The contact stays, and a later sync won't retry the detail, because
by then the contact already exists. Fix those by hand in Givebutter.

### Phone numbers

Numbers are normalized before they are sent, so `(530) 555-0100`,
`530.555.0100` and `1-530-555-0100` all go to Givebutter as `+15305550100`.

- A number without a country code is taken to be North American, and must
  have a valid area code and exchange.
- Other countries are accepted only when written with a leading `+`.
- Extensions (`x12`, `ext. 12`) are dropped.
- Anything else is "unusable" and never sent: a number with no area code,
  two numbers in one field, or text. The summary counts these, and
  `--report` shows them as typed so they can be corrected in Shelterluv.

## Things to know

- **Check the first real run in Givebutter.** Three behaviours come from
  Givebutter's API reference but aren't spelled out there, and the test suite
  can only stub them:
  - `email_subscription: false` on create leaves the contact unsubscribed;
  - `email_opt_in: true` on update re-subscribes it (used by `--force`);
  - a create request never merges into an existing contact;
  - the `phones`, `addresses`, `sms_opt_in` and `address_subscription` fields
    on update behave as their names suggest.

  Run `giveluv full --dry-run`, then a real sync, and look at one active and
  one inactive contact in Givebutter before scheduling it.
- **Texting is always off.** Adopters gave a phone number for the adoption,
  and consent rules for text messages are stricter than for email. Turn it on
  per contact in Givebutter once someone opts in.
- **Corrected emails are invisible to `incremental`.** Shelterluv filters
  adopters by adoption date, not by when the record changed. Run `giveluv full`
  now and then to pick up corrections.
- **`--force` can re-subscribe someone who unsubscribed themselves** if their
  contact was created inactive, later subscribed some other way, then
  unsubscribed, and still carries the inactive tag. Givebutter's API doesn't
  expose enough to tell that apart.
- **Returned adoptions aren't filtered out.**
- **Archived Givebutter contacts** may not appear in the contact list, in
  which case giveluv can't dedupe against them.
- **The database is the record of what giveluv created.** Without it,
  `incremental` asks for a full sync first and `--force` activates nothing.
  A full sync is always safe to re-run.
- A sync that is cut short (network failure, rejected API key) records nothing,
  so the next run starts from the same place. Contacts already created are
  found by email and skipped.

## Develop

```sh
bundle exec rake          # tests and RuboCop
bundle exec rake test
```

The tests stub both APIs with WebMock and use an in-memory or temporary SQLite
database. Nothing touches the network.

## License

MIT. See [LICENSE](LICENSE).
