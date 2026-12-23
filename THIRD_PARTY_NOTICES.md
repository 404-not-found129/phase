# Third-party notices

## Protocol knowledge

The FarDriver controller protocol is not documented by its maker. Phase's
protocol package was written from scratch in Dart, using what the following
projects published about frame layout, checksums, memory addresses and field
meanings.

**fardriver-controllers** by Jack Humbert, MIT licence
https://github.com/jackhumbert/fardriver-controllers
Full licence text: `assets/licences/MIT-fardriver-controllers.txt`

**trailtune** by Aaron Storrer (Utah E-Moto Guide), MIT licence
https://github.com/Utah-E-Moto-Guide/trailtune
Full licence text: `assets/licences/MIT-trailtune.txt`

Three test fixtures are copied from trailtune unchanged apart from trimming:
`packages/fardriver/test/fixtures/capture_run5.txt`, `baseline_snapshot.json`
and `baseline.heb`. They are used only in tests and are not shipped in the app.

Other public write-ups and forum posts were read for facts such as command
bytes and file sizes. No code or text was taken from them.

## Fonts

**Barlow** and **Barlow Condensed**, SIL Open Font Licence 1.1
Full licence text: `assets/fonts/OFL-Barlow.txt`

**IBM Plex Mono**, SIL Open Font Licence 1.1
Full licence text: `assets/fonts/OFL-IBMPlexMono.txt`

## Libraries

Flutter and the Dart packages listed in `pubspec.yaml` carry their own
licences. The app shows all of them under Service, Safety and about,
Open-source licences.

## Trademarks

FarDriver and Yozma are names of their respective owners, used here only to
say what the app works with.
