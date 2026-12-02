# giveluv

Syncs people from [Shelterluv](https://www.shelterluv.com) into
[Givebutter](https://givebutter.com) contacts.

- Reads every person in Shelterluv: adopters, fosters, volunteers, donors,
  anyone with a record.
- Dedupes on email against every existing Givebutter contact, including each
  contact's additional addresses and a company's point of contact, using the
  person's primary and secondary Shelterluv emails.
- Creates new people subscribed, with both emails, tagged with their
  Shelterluv attributes and Dangerous flag.
- Fills the blanks on a matched contact: the tags it lacks, a phone number if
  it has none, an address if it has none. Whatever Givebutter already holds
  is taken as correct and left alone, and subscriptions are never touched, so
  someone who unsubscribes stays unsubscribed.
- Sends the phone number and the address in their own requests, so a value
  Givebutter rejects costs only that detail, never the contact.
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

The Shelterluv key must have the **People** scope. Shelterluv's API keys are
scoped per endpoint (animals, people, events, vaccines); a key without the
people scope gets an empty `403` from the people feed while the animal feed
works. Check the key under Configuration, Integrations, API Keys in
Shelterluv.

### Settings

```yaml
shelterluv_api_key:
givebutter_api_key:
ignore_attributes: []        # Shelterluv attributes that should not become tags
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
giveluv full --report review.csv   # the same, plus a CSV listing every person
giveluv full                       # sync everyone
giveluv full --shelterluv a.xlsx b.xlsx
                                   # the same, reading people from Shelterluv reports instead of its API
giveluv incremental                # sync people added or adopting since the previous sync
giveluv status                     # last sync and file locations
giveluv review review.csv --shelterluv people.xlsx --givebutter contacts.csv companies.csv
                                   # the report, from exported files instead of the APIs
```

| Option | Commands | Effect |
| --- | --- | --- |
| `--shelterluv FILE...` | `full` | Reads people from Shelterluv custom reports instead of the Shelterluv API. Givebutter is still read and written through its API. |
| `--dry-run`, `-n` | `full`, `incremental` | Summarizes what would happen. Changes nothing in Givebutter or the database. |
| `--report FILE` | `full`, `incremental` | Like `--dry-run`, and also writes a CSV to FILE with one row per person. |
| `--import FILE` | all | Like `--dry-run`, and also writes the contacts the sync would create to FILE for Givebutter's contact importer. The report then lists only the people left out. |
| `--emails-only` | all | Leaves phone numbers and addresses out of the `--import` file. |
| `--verbose` | all | Logs each person to stderr. |

The command exits non-zero if any person failed, so cron can alert on it.
A rejected phone number, address or tag is a warning, not a failure.

### Previewing without API keys

```sh
giveluv review review.csv --shelterluv people.xlsx --givebutter contacts.csv companies.csv
```

`review` is `full --report` fed from exported files instead of the APIs, for
when the keys aren't to hand. It changes nothing, in Givebutter or locally.

- `--shelterluv` takes one or more Shelterluv custom reports (`.xlsx` or
  `.csv`) with **Person ID**, **Name** and **Primary Email** columns.
  **Street Address 1**, **Street Address 2**, **City**, **State**, **Zip**,
  **Primary Phone**, **Secondary Email**, **Attributes** (comma- or
  semicolon-separated) and **Dangerous Flag** (yes/no) are used when
  present. A single **Name** column is split on its last word; **First Name**
  and **Last Name** columns are used instead when the report has them.
  Shelterluv exports at most five years per report, so pass every report
  needed to cover everyone; a person in more than one is taken from the
  first.
- `--givebutter` takes Givebutter's contact exports. Givebutter exports people
  and companies as separate CSV files; pass both so company contacts are
  deduped against too.

Build the report to include everyone you want considered. The Givebutter
exports aren't read for phone numbers or addresses, so the review lists every
Shelterluv phone and address as one to add; the API run knows better.

The exclusion list applies as usual. Leave off the CSV path to see only the
summary.

### Handing Givebutter a file to import

```sh
giveluv review skipped.csv --import new-contacts.csv --shelterluv people.xlsx --givebutter contacts.csv companies.csv
```

`--import FILE` writes the contacts the sync would create as a CSV in the
format of Givebutter's contact importer (Contacts, then Import, in the
Givebutter dashboard). The report, `skipped.csv` here, then lists only the
people left out of the import file and why, so the two files together cover
everyone. Rows can be deleted from the import file before uploading.

The columns are named and ordered as in the template Givebutter offers under
Contacts, Import, Download Import Template. Each row carries the name, email,
E.164 phone number, the full address with the configured country code, the
tags, and the yes/no subscription columns: email `yes`, mail `yes` when there
is an address, and phone always `no`. An address is written only when Shelterluv has all of street,
city, state and ZIP, because the importer drops a partial one.

Givebutter matches an imported row to an existing contact by first and last
name plus a matching email or phone, and flags a matching email under a
different name as a possible duplicate. The import file never contains an
email already in the exports, so expect few of either.

`--import` is also accepted by `full` and `incremental`, where it implies
`--dry-run`.

Add `--emails-only` to leave phone numbers and addresses out of the import
file. Each row then has just the name, email, email subscription status and
tags, so contacts can be loaded now and a later sync, with API access, can
fill in the rest.

### Reviewing before a real run

```sh
giveluv full --report ~/Desktop/giveluv-review.csv
```

The CSV opens in Excel, Numbers or Google Sheets. Each row is one Shelterluv
person, in the order Shelterluv returned them (most recently added first):

| Column | Contents |
| --- | --- |
| Action | `Create`, `Update`, `Skip` or `Failed` |
| Reason | Why, in a sentence: "Not in Givebutter yet; new contact, subscribed", "Already in Givebutter with nothing to add", ... |
| First name, Last name, Email, Secondary email | As Shelterluv has them, except that a name typed in capitals throughout is written in title case. An unusable email is shown as typed. |
| Phone | The normalized number, written as `(530) 555-0100`. An unusable one is shown as typed and marked `(not usable)`. |
| Street, Unit, City, State, ZIP | The address Shelterluv has |
| Attributes | The person's Shelterluv attributes |
| Tags to add | The attributes the contact doesn't already carry as tags |
| Emails to add | On a `Create` row, the person's secondary email, when no contact has it |
| Phone change, Address change | `Add`, `Givebutter has one already`, `Not usable`, `Not added to a company`, or blank when Shelterluv has none |
| Shelterluv ID | The person's internal ID |
| Givebutter ID, Givebutter name | The contact the email matched, when there is one. A different name here means the email is shared, or the contact is a company. |
| Matched on | `Primary email` or `Secondary email`: which of the person's emails found the contact. Secondary matches deserve a second look. |

On a `Skip` row the change columns are blank: the phone and address are there
to identify the person, not as a pending change. Values beginning with `=`,
`+`, `-` or `@` get a leading apostrophe so a spreadsheet can't run them as
formulas. Numbers outside North America, which start with `+`, show that
apostrophe.

## What each person becomes

Every person read from Shelterluv ends up in exactly one row of the summary:

| Summary row | Meaning |
| --- | --- |
| Created | New contact, subscribed, tagged with the person's attributes |
| Updated | An email matched a contact; tags were added, or a missing phone number or address filled in |
| Already complete | Email matched a contact that already had everything; nothing was sent |
| Excluded | Email is on the exclusion list |
| No usable email | Blank or malformed address in Shelterluv |
| Duplicate email | Same address as an earlier person in this run |
| No name | Neither a first nor a last name in Shelterluv; Givebutter requires one |
| Failed | Givebutter rejected the contact; see the warning for why |

Below those rows the summary counts contacts tagged, secondary emails set,
phone numbers and addresses added, already there, rejected by Givebutter, and
unusable, across created and updated contacts alike.

### How a contact is created

1. The contact is created subscribed, with the person's name, primary email
   and secondary email, tagged with the person's attributes. A secondary email that another contact, or an earlier person
   in the run, already has is left off, so Givebutter can't merge the two.
   Givebutter dedupes new contacts against phone
   numbers as well as emails, so the phone is deliberately left out of this
   request: two people who share a phone must not be merged into one.
2. If Shelterluv has a usable phone number, it is set in a second request,
   with text messages switched off.
3. If Shelterluv has an address with a street and at least one of city, state
   and ZIP, it is set in a third request.

If Givebutter rejects step 2 or 3, giveluv logs a warning, counts it, and
moves on. The contact stays, and the next run tries the detail again.

### How a matched contact is updated

A person whose primary or secondary email matches a contact, under any of
the contact's addresses, has only that contact's blanks filled. Whatever
Givebutter already holds is taken as correct, however it differs from
Shelterluv:

- The person's attributes as tags, minus any the contact already carries
  (ignoring case), through Givebutter's additive tag endpoint.
- The phone number, only if the contact has no phone number at all. The
  contact's text-message setting is left alone.
- The address, only if the contact has no address at all.
- The contact's emails are never changed; the secondary email is used for
  matching only.

Each goes in its own request, under the contact's own name, never the
person's: a shared family email must not rename the donor who owns it.
Givebutter insists on a last name with every update, and some contacts hold
their whole name in the first-name field with the last name blank; such a
contact is sent its first name split on its last word ("Jack & Patricia
Graham" goes as Jack & Patricia / Graham), or, for a one-word name, the
person's last name. When neither gives a last name, the phone and address are
skipped with a warning. A company matched through its point of contact's
email gets the tags only. Nothing about the contact's subscriptions is sent.

### Names

Shelterluv's front desk types many names in capitals. A first or last name
with no lowercase letter at all is written in title case before it goes to
Givebutter ("CASEY CADDELL" becomes "Casey Caddell"; "O'BRIEN-SMITH" becomes
"O'Brien-Smith"). A name with any lowercase letter is left exactly as typed,
so "McDonald" and "de la Cruz" survive. The report shows the name as it
would be sent.

### Shelterluv attributes

Every attribute on a person in Shelterluv becomes a tag on the Givebutter
contact, spelled as Shelterluv spells it and cut to Givebutter's 64-character
limit. Shelterluv's separate Dangerous flag on a person becomes a `Dangerous`
tag the same way. List any that shouldn't cross over under
`ignore_attributes` in `config.yml`; matching ignores case.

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
  - `email_subscription: true` on create subscribes the contact;
  - `sms_opt_in` on update switches text messages off and nothing else.

  Run `giveluv full --report`, then a real sync, and look at one created
  contact and one contact that was given a missing phone number or address
  before scheduling it.
- **Texting is always off for new contacts.** People gave a phone number for
  the adoption, and consent rules for text messages are stricter than for
  email. Turn it on per contact in Givebutter once someone opts in. An
  existing contact's text-message setting is never touched.
- **Everyone new is subscribed.** Every person created from Shelterluv is
  subscribed to email, whether they adopted, fostered, volunteered or
  surrendered an animal. Unsubscribing in Givebutter sticks: giveluv never
  touches an existing contact's subscriptions.
- **Givebutter wins.** A contact with a phone number or address keeps it;
  Shelterluv's is not added alongside, even when it differs. Correct the
  contact in Givebutter if Shelterluv is right. Nothing is ever removed.
- **Corrections are invisible to `incremental`.** Shelterluv's feed filters
  people by when they were added, or adopted, not by when the record changed.
  Run `giveluv full` now and then to pick up corrections.
- **Returned adoptions aren't filtered out.**
- **Archived Givebutter contacts** may not appear in the contact list, in
  which case giveluv can't dedupe against them.
- **The database only remembers when syncs ran.** Without it, `incremental`
  asks for a full sync first. A full sync is always safe to re-run.
- A sync that is cut short (network failure, rejected API key) records nothing,
  so the next run starts from the same place. Contacts already created are
  found by email and simply completed.

## Develop

```sh
bundle exec rake          # tests and RuboCop
bundle exec rake test
```

The tests stub both APIs with WebMock and use an in-memory or temporary SQLite
database. Nothing touches the network.

## License

MIT. See [LICENSE](LICENSE).
