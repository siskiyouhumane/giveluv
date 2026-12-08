# Changelog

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
