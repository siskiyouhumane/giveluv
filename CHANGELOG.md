# Changelog

## Unreleased

- `giveluv donations FILE...` records the donations in Shelterluv's
  Donations Taken report as gifts on the donors' contacts, and
  `--donations FILE...` on `full` and `incremental` does the same after the
  people are synced. Shelterluv's API has no donations, so the report is
  the only way to read them. A transaction is one gift, of the donation:
  a card fee the donor covered on top is noted on the gift but is no part
  of it, as it is none of Givebutter's own. A refund or void cancels the
  donation it matches; a gift is recorded once, by its Shelterluv
  transaction ID, however often the report is run.
  - `shelterluv_campaign` in the config file names a campaign of their own
    for them; the summary says which campaign the gifts went under.
  - A covered fee with no donation alongside, as a customer covering the
    card fee on an adoption leaves, is left out unless
    `covered_fees_alone: true`. `ignore_funds`, `ignore_donors` and
    `ignore_transactions` in the config file leave donations out.
    Everything left out is counted.
  - A donation refunded after an earlier run recorded it, and a refund
    matching no donation in the report, are warned about: neither can be
    put right through Givebutter's API.
- A donor whose email can't be used is loaded by name, as one with no email
  is, so that every gift is recorded; the note on a contact created that
  way quotes the email.
- A gift is now known by its source as well as its id, so a Shelterluv
  transaction and a Mightycause donation sharing a number are two gifts.
- A donor whose gifts follow one another in a run gets one note for them
  all instead of one a gift.
- The summary counts a donor's further gifts as "Repeat donor", apart from
  "Duplicate email".
- `--campaign` is accepted by `full` and `incremental` as well.

## 0.1.0

- First release. `giveluv full` and `incremental` sync Shelterluv people
  into Givebutter contacts, from the API or from Shelterluv custom reports;
  `review` previews a sync from exported files alone; `mightycause` loads
  the donors in a Mightycause export and records their gifts once; `apply`
  puts the phone numbers and addresses from a reviewed conflict report on
    their contacts. Every change leaves a note on the contact.
  - A donor with a name but no email, as a check entered by hand usually is,
    is loaded so the gift can be recorded: matched by name to a contact that
    shares their phone number or address, or that has no email either, and
    otherwise created without one. Anonymous gifts are reported as such.
- The Givebutter and Shelterluv API clients live in the
  [givebutter](https://github.com/siskiyouhumane/givebutter) and
  [shelterluv](https://github.com/siskiyouhumane/shelterluv) gems.
