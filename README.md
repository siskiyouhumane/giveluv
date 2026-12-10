# giveluv

Syncs people from [Shelterluv](https://www.shelterluv.com) into
[Givebutter](https://givebutter.com) contacts, records the donations made
in Shelterluv as gifts on those contacts, and loads donors from
[Mightycause](https://www.mightycause.com) donation exports the same way.

> Built and maintained by the [Siskiyou Humane Society](https://siskiyouhumane.org),
> a nonprofit animal shelter in Siskiyou County, California. If this gem is useful
> to you, please consider [making a donation](https://siskiyouhumane.org/support/donate)
> to help the animals in our care.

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
- Records the donations in Shelterluv's Donations Taken report as
  transactions on the donors' contacts, each once however often the report
  is run, as part of a sync or on its own. Refunds and voids are paired
  with the donations they cancel. See
  [Recording Shelterluv donations](#recording-shelterluv-donations).
- Imports the donors in a Mightycause donations CSV, deduped by email the
  same way and tagged as asked, and records each gift as a transaction on
  the donor's contact, once. Where the file's phone number or address
  differs from the contact's, a conflict report is written for a person to
  go through, and `giveluv apply` makes the changes they keep. See
  [Importing Mightycause donors](#importing-mightycause-donors).

## Install

Requires Ruby 3.2 or newer.

```sh
gem install giveluv
```

This installs the `giveluv` command.

giveluv talks to the two services through the
[givebutter](https://rubygems.org/gems/givebutter) and
[shelterluv](https://rubygems.org/gems/shelterluv) gems, general-purpose
Ruby clients for each API that are published on their own and usable
without giveluv. giveluv keeps only what is particular to the sync:
matching, the rules for what to send, and the report files.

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
campaign:                    # Givebutter campaign code that gifts are recorded under
shelterluv_campaign:         # campaign for Shelterluv donations, when they have their own
ignore_funds: []             # Shelterluv funds whose donations are not recorded as gifts
ignore_donors: []            # Shelterluv Person IDs whose donations are not recorded
ignore_transactions: []      # Shelterluv Transaction IDs of donations that are not recorded
covered_fees_alone: false    # whether a covered card fee with no donation alongside is a gift
notes: true                  # leave a note on each contact changed, saying what and when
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
giveluv full --donations donations-taken.xlsx
                                   # sync everyone, then record the donations in a Shelterluv report
giveluv donations donations-taken.xlsx --report review.csv
                                   # what recording a Shelterluv donations report alone would do
giveluv donations donations-taken.xlsx
                                   # record them
giveluv status                     # last sync and file locations
giveluv review review.csv --shelterluv people.xlsx --givebutter contacts.csv companies.csv
                                   # the report, from exported files instead of the APIs
giveluv mightycause Donations.csv --tag GT2026 --report review.csv
                                   # what loading a Mightycause export would do
giveluv mightycause Donations.csv --tag GT2026
                                   # load the donors and their gifts, and write Donations-conflicts.csv
giveluv apply Donations-conflicts.csv
                                   # after reviewing it: put the phones and addresses it keeps on the contacts
```

| Option | Commands | Effect |
| --- | --- | --- |
| `--shelterluv FILE...` | `full` | Reads people from Shelterluv custom reports instead of the Shelterluv API. Givebutter is still read and written through its API. |
| `--donations FILE...` | `full`, `incremental` | After the people, records the donations in these Shelterluv Donations Taken reports as gifts. `giveluv donations FILE...` does only that. |
| `--tag TAG` | `mightycause` | Tags every donor in the file with TAG. Repeat it for more than one tag. |
| `--no-contributions` | `mightycause` | Loads the donors without recording their gifts. |
| `--campaign CODE` | `full`, `incremental`, `donations`, `mightycause` | The Givebutter campaign the gifts are recorded under. Defaults to `campaign` in `config.yml`, or for Shelterluv donations to `shelterluv_campaign` when that is set; one of them is required when there are gifts. |
| `--conflicts FILE` | `full`, `incremental`, `donations`, `mightycause`, `apply` | Writes the phone numbers and addresses that differ from the matched contact's to FILE. `mightycause` writes one anyway, next to its input; `apply` writes the rows it didn't apply. |
| `--dry-run`, `-n` | `full`, `incremental`, `donations`, `mightycause`, `apply` | Summarizes what would happen. Changes nothing in Givebutter or the database. |
| `--report FILE` | `full`, `incremental`, `donations`, `mightycause` | Like `--dry-run`, and also writes a CSV to FILE with one row per person. |
| `--import FILE` | all | Like `--dry-run`, and also writes the contacts the sync would create to FILE for Givebutter's contact importer. The report then lists only the people left out. |
| `--emails-only` | all | Leaves phone numbers and addresses out of the `--import` file. |
| `--verbose` | all | Logs each person, and each API request, to stderr. |

The command exits non-zero if any person failed, so cron can alert on it.
A rejected phone number, address or tag is a warning, not a failure.

### Previewing without API keys

```sh
giveluv review review.csv --shelterluv people.xlsx --givebutter contacts.csv companies.csv
```

`review` is `full --report` fed from exported files instead of the APIs, for
when the keys aren't to hand. It changes nothing, in Givebutter or locally.

- `--shelterluv` takes one or more Shelterluv custom reports (`.xlsx` or
  `.csv`) with **Person ID** and **Primary Email** columns and either a
  **Name** column or **First Name** and **Last Name**. **Street Address 1**,
  **Street Address 2**, **City**, **State**, **Zip**, **Primary Phone**,
  **Secondary Email**, **Attributes** (comma- or semicolon-separated),
  **Dangerous Flag** (yes/no) and **Date Created** are used when present. A
  single **Name** column is split on its last word. Shelterluv exports at
  most five years per report, so pass every report needed to cover everyone;
  a person in more than one is taken from the first.
- `--givebutter` takes Givebutter's contact exports, with **Givebutter
  Contact ID**, **Primary Email**, **Additional Emails**, **Tags** and
  **Engage Email Subscribed** columns and either **First Name** and **Last
  Name** or **Company Name**. Givebutter exports people and companies as
  separate CSV files; pass both so company contacts are deduped against too.

Every file is checked for its columns before anything is read. Reports can
be built with any columns, so a file missing one is refused with a message
naming what is missing and listing every column the export should include,
required and optional, to build it again:

```
people.xlsx is missing the Primary Email column.
A Shelterluv people report must include these columns: Person ID, Primary Email, and either Name, or both First Name and Last Name.
These columns are read when present: Street Address 1, Street Address 2, City, State, Zip, Primary Phone, Secondary Email, Attributes, Dangerous Flag, Date Created.
Export the file again with the missing columns included.
```

The same check applies to Mightycause exports and to conflict reports fed
to `giveluv apply`.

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

### Recording Shelterluv donations

```sh
giveluv donations ~/Downloads/donations-taken.xlsx --report ~/Desktop/review.csv
giveluv donations ~/Downloads/donations-taken.xlsx
giveluv full --shelterluv people.xlsx --donations ~/Downloads/donations-taken.xlsx
```

Shelterluv's API has no donations: its ten endpoints cover animals,
events, vaccines, people and partners. So donations are read from
Shelterluv's **Donations Taken** report, exported to Excel.
A report covers five years at most; pass several to reach further back. A
transaction in more than one is read once.

`giveluv donations FILE...` records the report's donations and nothing
else. `--donations FILE...` on `full` or `incremental` does the same after
the people are synced, in the one run, so the donors' contacts are complete
before their gifts land on them. Because every transaction is recorded only
once, the simplest routine is to export the whole range each time and run
it again: what is already in Givebutter is left alone, and only the new
donations are added.

The report needs **Transaction ID**, **Transaction Date**, **Item Name**,
**Donation Amount**, **Person ID**, **Person First Name** and **Person Last
Name**. **Fund / GL Code**, **Payment Type**, **Donation Memo**, **Person
Primary Email**, the **Person Cell / Home / Work Phone** columns and the
**Person Street Address 1 / 2, City, State, Zip** columns are used when
present. Those are the report's own columns; nothing needs adding.

#### What becomes a gift

The report has a row per item, and the rows sharing a Transaction ID are
one gift:

| In the report | In Givebutter |
| --- | --- |
| A `Donation` row | A gift of that amount |
| A `Donation` and a `Covered Fee Donation` under one Transaction ID | One gift, of the donation. The fee is not part of it; the note says what the donor covered |
| A `Covered Fee Donation` alone (a customer covering the card fee on an adoption) | Nothing, unless `covered_fees_alone: true`, when it is a gift of the fee |
| A `Refunded:` row | Cancels the donation it refunds, which is then not recorded |
| A `Voided:` row | Cancels the donation in its own transaction |

A covered fee is left out of the gift for two reasons. Givebutter leaves
it out of its own: a $15 gift whose donor covered a $0.76 fee is a $15
gift there. And Shelterluv works the fee out on the whole card payment, so
a $50 donation added to an adoption carries the fee on the adoption fee as
well. A covered fee with no donation beside it is the same thing with
nothing given at all: most of the people behind those rows never made a
donation.

Each gift carries the transaction's date, at midnight US Pacific time since
the report gives no time of day; its payment type as one of Givebutter's
methods (anything with "Credit", "Debit" or "Card" is `card`, a check is
`check`, cash `cash`, anything else `other`); and an internal note such as:

```
Shelterluv #SISK-T-5121: Monthly Donors; the donor also covered a card fee of $1.03; Shelterpay Monthly Giving Program
Shelterluv #SISK-T-4408: General Donation; In memory of Moxie; check 3141
```

That is the fund (the campaign's own funds in Givebutter are not used: the
report has names, not fund codes), the fee covered on top, the memo, and a
check's number. The
Transaction ID also goes on the transaction as its external id, labelled
"Shelterluv", and that is how a later run knows the gift is there: a
Shelterluv transaction and a Mightycause donation with the same number are
still two gifts.

The gifts go under the campaign named by `--campaign`, or else
`shelterluv_campaign:` in `config.yml`, or else `campaign:`; the summary
names the one used. Giving Shelterluv's donations a campaign of their own
keeps years of history out of the totals on a public donation page.
**That campaign need not be published**: Givebutter accepts a transaction
through the API for an unpublished campaign, which has no public page at
all. A campaign made through the API starts out published, though unlisted;
an update with `published: false` unpublishes it.

A gift is recognised only by that mark. **A donation someone has also
entered in Givebutter by hand is not recognised, and would be recorded a
second time**; look for those before the first run, and list their
Transaction IDs under `ignore_transactions`.

#### Refunds

A refund in the report is a later transaction of its own, with nothing to
say which donation it undoes. giveluv pairs each refunded row with the same
donor's row for the same item and amount: the latest one made before the
refund. A monthly donor's gifts are all alike, so the one taken to be
refunded is the most recent, which leaves their total right either way.

- A donation refunded or voided is counted as refunded and not recorded,
  whether or not the fee covered with it was refunded too. A transaction
  of several donations with one of them refunded is recorded for what was
  kept, and the note says how much was refunded.
- A donation recorded by an earlier run and refunded since **can't be taken
  back through the API**. It is counted under "Gifts refunded after being
  recorded" and named in a warning, to be removed in the dashboard.
- A refund that matches no donation in the report, as when the report
  starts after the donation was made, is named in a warning. If that
  donation is in Givebutter, remove it there. Listing the refund's
  Transaction ID under `ignore_transactions` ends the warning.

#### The donors

A donor is matched as a sync matches a person, by email against every
contact, and one Givebutter doesn't know is created with their phone number
(cell, else home, else work) and address. The report has no attributes, so
a donor created here has no tags until a sync of the people adds them.

Many donors, the ones who write checks above all, have no email in
Shelterluv, and a few have one that can't be used. They are handled as
[donors without an email](#donors-without-an-email) are: matched by name to
a contact that shares their phone number or address, or that has no email
either, and otherwise created without one. Shelterluv's placeholder people
(a cash box, an "Anonymous Donor") are loaded the same way, as contacts of
that name holding those gifts, unless they are listed under
`ignore_donors`.

A donor's rows come together, oldest first, so the review report reads a
donor at a time, and the donor gets one note for the run ("Recorded 14 gifts
totalling $364.42, made from 2025-10-01 to 2026-11-01") rather than one a
gift.

#### Leaving donations out

Every donation in the report is recorded unless `config.yml` says
otherwise:

```yaml
ignore_funds: ["Grant (Development)", "MOU"]   # by the report's Fund / GL Code
ignore_donors: ["SISK-P-1"]                    # by Person ID: a test record
ignore_transactions: ["SISK-T-1234"]           # by Transaction ID: a check also entered in Givebutter by hand
covered_fees_alone: true                       # record a covered fee with no donation alongside
```

Whatever is left out is counted in the summary with its total: the
donations a setting ignores, the covered fees with no donation alongside,
and the fees covered on top of a donation. The gifts recorded and those
lines together come to the report's own total. A setting can be loosened
later and the report run again: what was left out is then recorded.

### Importing Mightycause donors

```sh
giveluv mightycause ~/Downloads/Donations_2026-12-02.csv --tag GT2026 --report ~/Desktop/review.csv
giveluv mightycause ~/Downloads/Donations_2026-12-02.csv --tag GT2026
```

`mightycause` reads the donations CSV that Mightycause's dashboard exports
and loads the donors into Givebutter exactly as a sync loads Shelterluv
people: deduped by email against every contact, new donors created
subscribed with their phone number and address, matched contacts given only
what they lack. Whatever Givebutter already holds is kept. The review report
has the same columns as a sync's, with **Mightycause ID** (the donation's
tracking number) in place of the Shelterluv ID. Run it with `--report`
first and read the CSV before running it for real.

Every donor in the file gets the `--tag` tags, new or matched. Pass the file
before the options, and repeat `--tag` for more than one tag.

Each row of the file is one gift. A donor who gave twice is loaded from
their first row and the second is reported as a duplicate. Anonymous gifts
have "Anonymous" for a name and email; they are reported as anonymous and
never loaded. Rows that aren't people (a donation jar, a prize) are loaded
like anyone else when they carry a name, so delete them from the file
first, or put their email, when they have one, on the exclusion list.

### Donors without an email

A check entered by hand usually comes with a name and perhaps an address,
seldom an email, and now and then a donor's email is mistyped past use.
Such a donor is loaded all the same, so the gift has a contact to go on:
every gift is recorded. With no email to dedupe on, giveluv matches them by name
to a contact that also has their phone number or their address, or else to
a contact that has no email of its own (as one made from an earlier such
row has) and no phone number or address that contradicts the row's. A
contact that has an email is never claimed by name alone: a gift recorded
on the wrong namesake can't be taken back through the API, while a
duplicate contact can be merged in the dashboard. When nothing matches, a
contact is created with the name, tags, phone number and address, and no
email; it isn't subscribed to anything, having nothing to subscribe. When
the source had an email that couldn't be used, the note on the new contact
quotes it, so someone can put it right in Givebutter.

The report's **Matched on** column says what a match rested on (`Name and
phone`, `Name and address`, or `Name; the contact has no email`), and a
contact created this way has the reason `Not in Givebutter yet; new contact
without an email`. Run with `--report` first and look at those rows. A
Shelterluv person without a usable email who has made no donation is still
skipped: they carry no gift, and there would be nothing to reach them by.

The file needs **Tracking #**, **Donor First Name**, **Donor Last Name** and
**Email** columns. **Address**, **City**, **State**, **Zip** and the
**Primary Phone Number** column (Mightycause suffixes it with a form field
id) are used when present. The country is the configured one, not the file's.

An import is recorded in the database as a run of mode `import`, but it
doesn't move the watermark `giveluv incremental` starts from, since it read
nothing from Shelterluv.

### Recording the gifts

Every row of the file is a gift, and `mightycause` records each one as a
transaction on the donor's Givebutter contact, the one just created or the
one the email matched, so the donor's giving history in Givebutter includes
it. Givebutter files every transaction under a campaign, so one must be
named: `--campaign CODE`, or `campaign:` in `config.yml` for every future
import. Campaign codes are shown under Campaigns in the Givebutter
dashboard (a "collect" campaign such as a general Donations page suits
gifts that came in elsewhere). The transaction carries the gift's **Amount** (what the donor gave,
before Mightycause's fee), its **Date** and **Time (Pacific)** converted to
UTC, its **Payment Method** as one of Givebutter's (credit card is `card`,
bank account `ach`, check, cash; anything else `other`), and an internal
note such as:

```
Mightycause #24617235: North State Giving Tuesday 2026; General Fund; In memory of Zazu
```

The tracking number also goes on the transaction as its external id,
labelled "Mightycause", and that is how giveluv knows a gift is already in
Givebutter: before recording a donor's gift it reads that contact's
transactions, and a gift whose number it finds, in the external id or (for
gifts recorded by earlier versions) in the note, is left alone. So running
the same export twice, or next month's export that overlaps this one, adds
nothing twice. The review report shows each gift's amount and date and what
would happen to it, and the summary counts gifts recorded, already there,
not recorded for want of a contact (anonymous donors and rows without an
email), refunded, and rejected by Givebutter. A rejected gift is a warning;
the next run tries it again. `--no-contributions` loads the donors only.

Designations ("General Fund", "Spay & Neuter Clinic Support") go into the
note, not into Givebutter's funds, since the file has no fund codes. Dates
are taken as US Pacific time, which is how Mightycause stamps them.

**Check the first real import's gifts in Givebutter.** Givebutter's API
documents the transaction fields without describing them, so look at one
recorded gift: its amount, date, payment method and note, and whether the
contact's giving total includes it. A recorded gift can't be changed or
removed afterwards through the API: Givebutter lets the API update only
transactions entered as offline payments in the dashboard, and the ones
giveluv records don't count as those, so a mistaken gift must be fixed in
the dashboard.

### Settling conflicts

A donor has often just typed a phone number or address that differs from
the one on their Givebutter contact. Neither run touches it; instead
`mightycause` writes a **conflict report**, `Donations-conflicts.csv` next
to the input (or wherever `--conflicts FILE` says), on a dry run as much as
a real one. A sync writes one too when given `--conflicts`. The same place
or number spelled differently ("Mount Shasta" and "Mt. Shasta", "Street" and
"St", "Highway 97" and "US-97", "(530) 555-0100" and "530-555-0100") is no
conflict.

An address that is *nearly* one the contact has is listed, but flagged in
the **Note** column as nearly the same, so the row can be deleted at a
glance: a town or street mistyped by a letter or two ("McArthur" and
"McArthhur"), a house number off by one digit, a street type, unit or ZIP
present on one side and missing on the other. These are almost always one
address typed twice; keep the row only when the new one is a correction.
The review report says "Nearly the same" in its Address change column, and
the summary counts them apart from true differences.

One row per contact:

| Column | Contents |
| --- | --- |
| Givebutter ID, Givebutter name | The contact. A name unlike the donor's means a shared email: look twice. |
| Email, First name, Last name | The donor, as the file has them |
| New phone | The file's number, when it differs; blank when it agrees |
| Givebutter phone | The number or numbers the contact holds now |
| New street, New unit, New city, New state, New ZIP | The file's address, when it differs |
| Givebutter address | The address or addresses the contact holds now |
| Source ID | The donation's tracking number |
| Note | Flags a nearly-duplicate address; `apply` writes here why a row wasn't applied |

Go through the file in a spreadsheet. Delete the rows that shouldn't change.
Blank **New phone** or **New street** to keep one detail and change the
other. Correct a value if the donor mistyped it. Then:

```sh
giveluv apply ~/Downloads/Donations_2026-12-02-conflicts.csv --dry-run
giveluv apply ~/Downloads/Donations_2026-12-02-conflicts.csv
```

For each row, `apply` reads the contact from Givebutter and checks that its
phone numbers (for a new phone) or addresses (for a new address) still read
as the report's Givebutter columns say. If so, the new phone or address is
added to the contact as its primary one, and the old ones are kept: nothing
is ever removed from Givebutter. A row is held back,
untouched, when the contact has changed since the report, when the new
phone can't be read or the new address has no city, state or ZIP, when the
contact is a company or has gone, or when Givebutter rejects the change.
The held rows are written, with the contact's current details and a Note
saying why, to `...-remaining.csv` next to the input (or `--conflicts
FILE`). Look through that file and run `giveluv apply` on it; a detail that
was applied is blanked in it so only what is left gets done.

`apply` exits non-zero only when Givebutter rejected a change. With
`--dry-run` every check is made and nothing is changed or written.

Givebutter's API lists a contact's addresses without ids, so its
`remove_address_ids` can't name them and the old address can't be removed;
it stays on the contact, no longer primary. That is why near-duplicates are
flagged in the report: an address applied over a near-duplicate leaves two
spellings of one place on the contact.

### Reviewing before a real run

```sh
giveluv full --report ~/Desktop/giveluv-review.csv
```

The CSV opens in Excel, Numbers or Google Sheets. Each row is one Shelterluv
person, in the order Shelterluv returned them (most recently added first):

| Column | Contents |
| --- | --- |
| Action | `Create`, `Update`, `Skip` or `Failed` |
| Reason | Why, in a sentence: "Not in Givebutter yet; new contact, subscribed", "Already in Givebutter; changed as marked", ... |
| First name, Last name, Email, Secondary email | As Shelterluv has them, except that a name typed in capitals throughout is written in title case. An unusable email is shown as typed. |
| Phone | The normalized number, written as `(530) 555-0100`. An unusable one is shown as typed and marked `(not usable)`. |
| Street, Unit, City, State, ZIP | The address Shelterluv has |
| Attributes | The person's Shelterluv attributes |
| Tags to add | The attributes the contact doesn't already carry as tags |
| Emails to add | On a `Create` row, the person's secondary email, when no contact has it |
| Phone change, Address change | `Add`, `Givebutter has it already`, `Differs; see the conflict report`, `Not usable`, `Not added to a company`, or blank when the source has none |
| Amount, Gift date, Gift | On a row that carries a gift, the gift and what happens to it: `Record`, `Already in Givebutter`, `Not recorded: no contact`, `Refunded; not recorded`, `Refunded since it was recorded; remove it in Givebutter`, `Givebutter rejected it` |
| Shelterluv ID | The person's internal ID; on a donation's row, its Transaction ID (**Mightycause ID**, the donation's tracking number, on a Mightycause import) |
| Givebutter ID, Givebutter name | The contact the email matched, when there is one. A different name here means the email is shared, or the contact is a company. |
| Givebutter phone, Givebutter address | What the matched contact holds now, so a difference can be judged |
| Matched on | `Primary email` or `Secondary email`: which of the person's emails found the contact; for a donor without an email, `Name and phone`, `Name and address` or `Name; the contact has no email`. Secondary and name matches deserve a second look. |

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
| No usable email | A blank or malformed email address, on someone who brings no gift to record. A donor is loaded by name instead, unless their only gift was refunded |
| Anonymous donor | A gift given anonymously; nothing to load |
| Duplicate email | Same address as an earlier person in this run |
| Repeat donor | A donation from someone already counted in this run, among the people or on an earlier row; nothing more is done to their contact, and the gift is recorded on it |
| No name | Neither a first nor a last name in Shelterluv; Givebutter requires one |
| Failed | Givebutter rejected the contact; see the warning for why |

Below those rows the summary counts contacts tagged, secondary emails set,
phone numbers and addresses added, already there, differing (the conflict
report), rejected by Givebutter, and unusable, across created and updated
contacts alike.

### How a contact is created

1. The contact is created subscribed, with the person's name, primary email
   and secondary email, tagged with the person's attributes. A secondary email that another contact, or an earlier person
   in the run, already has is left off, so Givebutter can't merge the two.
   A donor without an email is created with the name and tags alone, and
   isn't subscribed, having nothing to subscribe.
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

- **Texting is always off for new contacts.** People gave a phone number for
  the adoption, and consent rules for text messages are stricter than for
  email. Turn it on per contact in Givebutter once someone opts in. An
  existing contact's text-message setting is never touched.
- **Everyone new is subscribed.** Every person created from Shelterluv is
  subscribed to email, whether they adopted, fostered, volunteered or
  surrendered an animal. (A donor loaded without an email has nothing to
  subscribe.) Unsubscribing in Givebutter sticks: giveluv never touches an
  existing contact's subscriptions.
- **Givebutter wins.** A contact with a phone number or address keeps it;
  the source's is not added alongside, even when it differs. Only
  `giveluv apply`, fed a conflict report a person has gone through, changes
  anything, and only a phone number or address.
- **Phone numbers and addresses are only ever added.** No command removes
  either from a contact. `apply` adds the reviewed number or address as the
  primary and leaves the old ones on the contact.
- **Every change leaves a note.** A contact giveluv creates or changes gets
  a note in its Givebutter timeline (Activity, in the dashboard) saying
  what was done and when, and which Shelterluv record or Mightycause
  tracking number it came from; `giveluv apply` notes what it applied. A
  donor whose gifts follow one another in a run gets one note for them
  all. A contact giveluv looked at and left alone gets nothing. A note Givebutter
  refuses is a warning. `notes: false` in `config.yml` switches them off.
- **Shelterluv donations come from a report, not the API.** Shelterluv has
  no donations endpoint, so no sync can pick them up unattended: export the
  Donations Taken report and pass it with `--donations`, or to `giveluv
  donations`.
- **`incremental` looks people up by email.** Rather than list every
  contact in the account, it asks Givebutter for the few people's emails,
  fifty at a time (given `--donations`, it lists every contact after all,
  since a donor without an email can only be matched by name). Givebutter matches a contact's additional emails too,
  but not a company's point of contact, so a person whose only match is a
  company they speak for is created as a new contact by `incremental`
  where `full` would have tagged the company.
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
git clone https://github.com/siskiyouhumane/giveluv
cd giveluv
bundle install
bundle exec rake          # tests and RuboCop
bundle exec rake test
```

The tests stub both APIs with WebMock and use an in-memory or temporary SQLite
database. Nothing touches the network.

The API clients are the [givebutter](https://github.com/siskiyouhumane/givebutter)
and [shelterluv](https://github.com/siskiyouhumane/shelterluv) gems, each
with its own repository and test suite. To work on one of them together with
giveluv, point the `Gemfile` at a local checkout for the while with Bundler's
`path:` option, and leave that change out of your commits.

How the pieces divide:

| Where | What |
| --- | --- |
| `givebutter` gem | Every Givebutter endpoint, pagination, retries, typed records, errors |
| `shelterluv` gem | Every Shelterluv feed, pagination, retries, typed records, scope errors |
| `Giveluv::GivebutterAPI` | The slice of Givebutter the sync uses and giveluv's rules for what it sends: a phone number is only added, a name rides along, texting off for new contacts |
| `Giveluv::ShelterluvAPI` | People and adopters from Shelterluv as `Giveluv::Person` records |
| `Giveluv::Person`, `Contact` | The normalized views of a person and a contact the sync compares |
| `Giveluv::ShelterluvExport`, `GivebutterExport`, `MightycauseExport` | The same people and contacts read from exported files, each checked for its columns by `Giveluv::Columns` |
| `Giveluv::ShelterluvDonationsExport` | The transactions in Shelterluv's Donations Taken reports as donors carrying gifts, with refunds paired to the donations they cancel |
| `Giveluv::Gift`, `Gifts` | A gift and the mark on a Givebutter transaction (the source and the source's id) that keeps it from being recorded twice |

## License

MIT. See [LICENSE](LICENSE).
