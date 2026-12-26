# Peanuts Native 0.2.3 Linux port

The generic Linux ARM64 host and packer are pinned to upstream v0.2.3-1
(cd676cc6d68df43675f784ad2942ad8f6ce42a57).
The image ships the 198 release-listed profiles from this exact source.
The large shader tables are fetched with upstream's Git blob hash verification
(or reused from an older locally cached source only when the exact blob matches).
No mutable external .pnk kits are accepted: the signed feed/import functionality
is not ported to this standalone host yet. A new kit requires a separately
verified port. Built-in profiles do not depend on external kits.

A pack built by an earlier source is not reused. Its path is preserved;
the current source pin, ROM metadata, actual shader input stamp and chain
determine current cache identity. The prior package and save data are untouched.

For isolated device validation, prepare a distinct /storage/peanuts-native-test-NAME
directory with bin/nxhost_peanuts, share/ (including the installed source marker,
prepare tools, profiles, fonts), config/keys/prod.keys if needed, and data/.
Launch using ROCKNIX_PEANUTS_TEST_ROOT set to that exact directory.
This mode does not reuse the current game's writable paths or old pack. No
device testing and no external kit importing were performed in this build.
