# Cruise Planner

Cruise Planner is a local-first Flutter app for organizing cruises, itineraries, excursions, travel bookings, and documents. Trip information can be kept locally without configuring WebDAV.

The authoritative application version, Dart SDK constraint, and dependency versions are in [pubspec.yaml](pubspec.yaml). The package is named `cruiseplanner`; the workspace may be named `cruise_app`.

## Implemented functionality

- Cruise details: ship, travel period, cabin, deck number, and deck name.
- Itineraries with port calls and sea days; shared cruise-local places connect port visits and excursions through location IDs.
- Excursions with notes, stops/checklists, payment plans, payment status, and documents.
- Typed travel records for flights, trains, transfers, rental cars, hotels, cruise check-in, and cruise check-out; map-app selection for hotel addresses.
- Document import, content-hash deduplication, attachment, detachment, and opening for all five owners: cruises, excursions, travel items, port calls, and sea days.
- Native Android/iOS share intake with persisted pending review and assignment of files and URLs to existing owners. URLs can be saved as link documents or captured as offline PDFs from an interactive in-app WebView. Plain text without a usable URL is not assignable through these document flows.
- Optional WebDAV synchronization of cruise data and documents, manual progress UI, and app-start/resume/debounced automatic triggers.
- Chronological list status/scroll behavior, system light/dark themes, and German/English localization.

These capabilities are evidenced by source inspection. This documentation update does not establish passing tests, builds, or device behavior. Known limitations and integrity investigations are tracked in the [technical backlog](docs/technical-backlog.md), including a separately reported multi-device data-loss issue.

## Languages and platform capabilities

German and English use the device locale through `AppLocalizations`; some hardcoded/native strings and a key mismatch remain documented in the backlog.

Android and iOS contain native share and PDF-capture implementations. iOS includes a separate native Share Extension using an App Group. Web, Linux, macOS, and Windows shells also exist, but their presence does not establish supported builds or mobile feature parity. Native URL snapshots are limited to Android/iOS by the controller.

## Technology stack

Flutter/Material 3 with local `ChangeNotifier` stores and screen state; SharedPreferences for structured local data; secure storage for WebDAV settings; `webdav_client` for synchronization; `path_provider`/`path` and SHA-256 hashing for documents; `file_picker`/`open_filex` for import/opening; `intl` and ARBs for localization. Maps/links use `geocoding`, `map_launcher`, and `url_launcher`; native Kotlin/Swift bridges implement intake and capture. Dependency details remain in [pubspec.yaml](pubspec.yaml).

## Getting started — human maintainers only

Install a Flutter SDK compatible with the project's declared Dart constraint and the toolchain for the intended target. From the project root, a **human maintainer** can resolve dependencies, explicitly generate localization, and run the app:

```sh
flutter pub get
flutter gen-l10n --arb-dir=lib/l10n --template-arb-file=app_de.arb --output-dir=lib/l10n
flutter run
```

These commands may modify generated/dependency files. **Coding agents must never execute Flutter or Dart commands, directly or indirectly.** Reading these instructions does not authorize an agent to run them, trigger CI, install dependencies, or access remote storage. See [AGENTS.md](AGENTS.md).

ARB files are the localization source of truth; generator execution and review of generated changes belong to external human maintainers. See [validation](docs/architecture/validation.md) for test coverage, maintainer checks, and build/signing limitations.

WebDAV is optional and configured in the app. Development validation should use synthetic data in a separately authorized environment. The existing Codemagic release workflows can publish to TestFlight; they are not read-only checks.

## Repository guide

- [Architecture overview](docs/architecture/overview.md): source map, navigation, models, multiple store instances, localization, and deviations.
- [Persistence and synchronization](docs/architecture/persistence-and-sync.md): schema 4 versus `v3` keys, migration, baseline, merge, ETags, backups, and reconciliation.
- [Documents](docs/architecture/documents.md): storage authorities, five owner types, shared import/linking, and lifecycle phases.
- [Native share and snapshots](docs/architecture/native-share-and-snapshots.md): channels, App Group handoff, PDF capture, and temporary files.
- [Validation](docs/architecture/validation.md): tests, fixtures, CI/build inventory, and agent/maintainer boundaries.
- [Technical backlog](docs/technical-backlog.md): prioritized findings with evidence and investigation status.
- [AGENTS.md](AGENTS.md): canonical instructions and Analysis/Implementation/Review operating modes.

Public [support](docs/index.md) and [privacy](docs/privacy.md) pages remain separate. Existing task-result reports and diff artifacts under `docs/` are historical evidence, not the current architecture contract.
