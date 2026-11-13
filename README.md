# giveluv

Syncs adopters from [Shelterluv](https://www.shelterluv.com) into
[Givebutter](https://givebutter.com) contacts.

- Dedupes on email against every existing Givebutter contact, including each
  contact's additional addresses.
- Creates new adopters tagged `giveluv`: subscribed if they adopted recently,
  unsubscribed if not, so older adopters exist in Givebutter but stay out of
  appeals.
- Keeps the phone number and postal address of every `giveluv`-tagged contact
  current from Shelterluv on each run, and never touches its subscriptions
  again, so someone who unsubscribes stays unsubscribed.
- Leaves contacts without the tag alone entirely.
- Can write a CSV of everything it would do, for review before a real run,
  from the APIs or from exported files, and a CSV ready for Givebutter's
  contact importer.
- Skips any address on a hand-edited exclusion list.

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

The database that remembers when each sync ran lives at
`~/.local/state/giveluv/giveluv.db`. All three locations follow
`XDG_CONFIG_HOME` and `XDG_STATE_HOME` when those are set.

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
tag: giveluv                 # marks the contacts giveluv creates and keeps current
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
giveluv status                     # last sync and file locations
giveluv review review.csv --shelterluv adopters.xlsx --givebutter contacts.csv companies.csv
                                   # the report, from exported files instead of the APIs
```

| Option | Commands | Effect |
| --- | --- | --- |
| `--months N` | all | Adopters who last adopted more than N months ago are created unsubscribed. |
| `--dry-run`, `-n` | `full`, `incremental` | Summarizes what would happen. Changes nothing in Givebutter or the database. |
| `--report FILE` | `full`, `incremental` | Like `--dry-run`, and also writes a CSV to FILE with one row per adopter. |
| `--import FILE` | all | Like `--dry-run`, and also writes the contacts the sync would create to FILE for Givebutter's contact importer. The report then lists only the adopters left out. |
| `--emails-only` | all | Leaves phone numbers and addresses out of the `--import` file. |
| `--verbose` | all | Logs each adopter to stderr. |

The command exits non-zero if any adopter failed, so cron can alert on it.
A rejected phone number or address is a warning, not a failure.

### Previewing without API keys

```sh
giveluv review review.csv --shelterluv adopters.xlsx --givebutter contacts.csv companies.csv
```

`review` is `full --report` fed from exported files instead of the APIs, for
when the keys aren't to hand. It changes nothing, in Givebutter or locally.

- `--shelterluv` takes a Shelterluv custom report (`.xlsx` or `.csv`) with
  **Person ID**, **Name**, **Primary Email** and **Date Created** columns.
  **Street Address 1**, **Street Address 2**, **City**, **State**, **Zip** and
  **Primary Phone** are used when present. A single **Name** column is split
  on its last word; **First Name** and **Last Name** columns are used instead
  when the report has them.
- `--givebutter` takes Givebutter's contact exports. Givebutter exports people
  and companies as separate CSV files; pass both so company contacts are
  deduped against too.

Shelterluv doesn't export an adoption date, so **Date Created**, the date the
person was added, decides who falls inside the `--months` window. Build the
report to include everyone you want considered: a report covering two years
makes everyone recent.

`--months` and the exclusion list apply as usual. Leave off the CSV path to
see only the summary.

### Handing Givebutter a file to import

```sh
giveluv review skipped.csv --import new-contacts.csv --shelterluv adopters.xlsx --givebutter contacts.csv companies.csv
```

`--import FILE` writes the contacts the sync would create as a CSV in the
format of Givebutter's contact importer (Contacts, then Import, in the
Givebutter dashboard). The report, `skipped.csv` here, then lists only the
adopters left out of the import file and why, so the two files together cover
everyone. Rows can be deleted from the import file before uploading.

The columns are named and ordered as in the template Givebutter offers under
Contacts, Import, Download Import Template. Each row carries the name, email,
E.164 phone number, the full address with the configured country code, the
`giveluv` tag, and the yes/no subscription columns: email `yes` for recent
adopters and `no` for older ones, mail likewise when there is an address, and
phone always `no`. An address is written only when Shelterluv has all of
street, city, state and ZIP, because the importer drops a partial one.

Givebutter matches an imported row to an existing contact by first and last
name plus a matching email or phone, and flags a matching email under a
different name as a possible duplicate. The import file never contains an
email already in the exports, so expect few of either.

`--import` is also accepted by `full` and `incremental`, where it implies
`--dry-run`.

Add `--emails-only` to leave phone numbers and addresses out of the import
file. Each row then has just the name, email, email subscription status and
tag, so contacts can be loaded now and a later sync, with API access, can fill
in the rest. The tag stays because it is how giveluv recognises the contacts as
its own.

### Reviewing before a real run

```sh
giveluv full --report ~/Desktop/giveluv-review.csv
```

The CSV opens in Excel, Numbers or Google Sheets. Each row is one Shelterluv
adopter, in the order Shelterluv returned them:

| Column | Contents |
| --- | --- |
| Action | `Create, subscribed`, `Create, unsubscribed`, `Update`, or `Skip` |
| Reason | Why, in a sentence: "Adopted in the last 24 months", "Already in Givebutter without the tag; left alone", ... |
| First name, Last name, Email | As Shelterluv has them. An unusable email is shown as typed. |
| Phone | The normalized number, written as `(530) 555-0100`. An unusable one is shown as typed and marked `(not usable)`. |
| Street, Unit, City, State, ZIP | The address that would be set on a created or updated contact |
| Shelterluv ID | The person's internal ID |
| Givebutter ID | The contact the email matched, when there is one |

Phone and address are only ever set on contacts giveluv creates or already
manages, so on a `Skip` row they are there to identify the person, not as a
pending change. Values beginning with `=`, `+`, `-` or `@` get a leading
apostrophe so a spreadsheet can't run them as formulas. Numbers outside North
America, which start with `+`, show that apostrophe.

`--report` combines with `--months`, so the reviewer sees exactly what that
real command would do.

## What each adopter becomes

Every adopter read from Shelterluv ends up in exactly one row of the summary:

| Summary row | Meaning |
| --- | --- |
| Created subscribed | New contact, subscribed, tagged |
| Created unsubscribed | New contact, unsubscribed, tagged |
| Updated (tagged) | Email matched a contact carrying the tag; its phone and address were refreshed |
| Left alone (untagged) | Email matched a contact without the tag; nothing was sent |
| Excluded | Email is on the exclusion list |
| No usable email | Blank or malformed address in Shelterluv |
| Duplicate email | Same address as an earlier adopter in this run |
| Failed | Givebutter rejected the contact; see the warning for why |

Below those rows the summary counts phone numbers set, rejected by Givebutter,
and unusable, and addresses set and rejected, across created and updated
contacts alike.

### How a contact is created

1. The contact is created with the adopter's name and email, tagged, and
   subscribed or not according to the window.
2. If Shelterluv has a usable phone number, it is set in a second request,
   with text messages switched off.
3. If Shelterluv has a complete address (street, city, state and ZIP), it is
   set in a third request. A new unsubscribed contact is also unsubscribed
   from mail.

If Givebutter rejects step 2 or 3, giveluv logs a warning, counts it, and
moves on. The contact stays, and because it carries the tag, the next run
tries the detail again.

### How a tagged contact is kept current

An adopter whose email matches a contact carrying the tag gets steps 2 and 3
only: Shelterluv's current phone number and address are sent, each in its own
request, with the adopter's name. Nothing about the contact's subscriptions is
sent, so a person who unsubscribed stays unsubscribed and the window no longer
matters once a contact exists. Removing the tag by hand in Givebutter is
enough to stop giveluv touching a contact.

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

- **Check the first real run in Givebutter.** Some behaviours come from
  Givebutter's API reference but aren't spelled out there, and the test suite
  can only stub them:
  - `email_subscription: false` on create leaves the contact unsubscribed;
  - a create request never merges into an existing contact;
  - the `phones`, `addresses`, `sms_opt_in` and `address_subscription` fields
    on update behave as their names suggest, and `phones` and `addresses`
    replace rather than append.

  Run `giveluv full --dry-run`, then a real sync, and look at one subscribed
  and one unsubscribed contact in Givebutter before scheduling it.
- **Texting is always off.** Adopters gave a phone number for the adoption,
  and consent rules for text messages are stricter than for email. Turn it on
  per contact in Givebutter once someone opts in.
- **Tagged contacts mirror Shelterluv.** A phone number or address corrected
  by hand in Givebutter is overwritten on the next run if Shelterluv still has
  the old one. Correct it in Shelterluv, or remove the tag.
- **Corrected emails are invisible to `incremental`.** Shelterluv filters
  adopters by adoption date, not by when the record changed. Run `giveluv full`
  now and then to pick up corrections and refresh every tagged contact.
- **Returned adoptions aren't filtered out.**
- **Archived Givebutter contacts** may not appear in the contact list, in
  which case giveluv can't dedupe against them.
- **The database only remembers when syncs ran.** Without it, `incremental`
  asks for a full sync first. A full sync is always safe to re-run.
- A sync that is cut short (network failure, rejected API key) records nothing,
  so the next run starts from the same place. Contacts already created are
  found by email and tag, and simply refreshed.

## Develop

```sh
bundle exec rake          # tests and RuboCop
bundle exec rake test
```

The tests stub both APIs with WebMock and use an in-memory or temporary SQLite
database. Nothing touches the network.

## License

MIT. See [LICENSE](LICENSE).
