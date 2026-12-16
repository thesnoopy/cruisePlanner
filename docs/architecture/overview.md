# Architecture overview

## Evidence and scope

This describes the implementation inspected statically during the repository audit and Phase 1 documentation work. Source inspection is not proof of successful compilation, test execution, or device behavior. The application version, SDK constraint, and dependencies are authoritative in [pubspec.yaml](../../pubspec.yaml); no second application version is maintained here.

[AGENTS.md](../../AGENTS.md) defines mandatory agent rules. The sections below distinguish existing implementation, architectural invariants, known deviations, unverified risks, and recommendations. See the [technical backlog](../technical-backlog.md) for tracked follow-up work; none is authorized by this document.

[Target Architecture 2.0](target-architecture.md) records approved future behavior. The [implementation plan](implementation-plan.md#phase-tracking) tracks P00–P18. The source map below describes the current application until the corresponding changes have been implemented and validated.

## Existing implementation: entry and navigation

[lib/main.dart](../../lib/main.dart): `main()` initializes bindings and `ShareIntakeService`, then starts `CruiseApp`. Its `MaterialApp` uses Material 3, light/dark system themes, localization delegates, device-locale selection, and `HomeScreen`.

Navigation uses `Navigator` with `MaterialPageRoute`, without a centralized routing table. Domain screens primarily receive IDs. `SyncProgressScreen` receives the active store; URL capture receives a `UrlDocumentTarget` containing an owner type and ID.

| Source under `lib/screens/` | Current role and flow |
| --- | --- |
| `home_screen.dart` / `HomeScreen` | Lists/creates cruises; opens `CruiseHubScreen` by ID, WebDAV settings, pending-share review, and manual sync progress. Observes app resume and triggers app-open sync. |
| `cruise_hub_screen.dart` / `CruiseHubScreen` | Loads a cruise by ID; opens details, route, excursions, and travel. |
| `details/cruise_details_screen.dart`, `details/cruise_edit_screen.dart` | Summary, cruise documents, and editing of title, ship, period, cabin, and deck data. |
| `route/route_list_screen.dart`, `route/route_edit_screen.dart` | Port/sea-day selection, creation, and editing. Port visits include arrival, departure, all-aboard time, location, notes, and documents. |
| `route/port_call_detail_screen.dart`, `route/sea_day_detail_screen.dart` | Separate detail screens; both lead to the route editor and expose documents. Existing sea days do not go directly from list to editor. |
| `excursions/excursion_list_screen.dart`, `excursions/excursion_detail_screen.dart`, `excursions/excursion_edit_screen.dart` | Create/list/edit excursions, location selection, stop checklist, documents, price and payment plans. Modes include full payment, deposit with dated remainder, and on-site payment. |
| `travel/travel_list_screen.dart`, `travel/travel_detail_screen.dart`, `travel/travel_edit_screen.dart` | Typed travel records and documents; hotel addresses can open map-app selection. |
| `share/pending_share_review_screen.dart`, `share/pending_share_assignment_screen.dart` | Review batches and assign supported files/URLs to existing owners. |
| `documents/url_snapshot_capture_screen.dart` | Native WebView interaction, PDF capture, and URL-document actions. |
| `settings/webdav_settings_screen.dart` | Securely stored base URL, username, password, and remote cruise JSON path. |
| `sync/sync_progress_screen.dart` | Manual sync progress and result presentation. |

List screens include chronological status styling and selection of a current/upcoming scroll target. `lib/models/temporal_list_item.dart` owns temporal rules; `lib/widgets/temporal_list_item_style.dart` owns presentation.

## Existing implementation: domain relationships

[Cruise](../../lib/models/cruise.dart) is the aggregate root: `Ship`, `Period`, `excursions`, `travel`, `route`, `locations`, `documentIds`, and sync timestamps.

| Model source | Relationship |
| --- | --- |
| [cruise_location.dart](../../lib/models/cruise_location.dart) | `CruiseLocation` has an ID, name, `port`/`stopPoint` type, and update/delete timestamps. Locations belong to one cruise, not a global catalog. |
| [route/port_call_item.dart](../../lib/models/route/port_call_item.dart) | `PortCallItem` is a dated visit with a required `locationId`; repeated visits can refer to the same location. |
| [route/sea_day_item.dart](../../lib/models/route/sea_day_item.dart) | `SeaDayItem` holds date, notes, timestamps, and document IDs. |
| [excursion.dart](../../lib/models/excursion.dart) | `Excursion` references an optional `locationId`, plus stops, payment plan, price/currency, and documents. Legacy unnamed drafts can retain a null reference. |
| [travel/base_travel.dart](../../lib/models/travel/base_travel.dart) | `TravelItem` supports flight, train, transfer, rental car, hotel, cruise check-in, and cruise check-out. Concrete models and `factory.dart` handle subtype fields and serialization. |
| [excursions/excursion_payment_plan.dart](../../lib/models/excursions/excursion_payment_plan.dart) | `ExcursionPaymentPlan` contains payment parts, triggers, paid/open amounts, and payment mode; related types live beside it. |
| [documents/document_record.dart](../../lib/models/documents/document_record.dart) | `DocumentRecord` is independent of owners; normalized owner-side `documentIds` form many-to-many links. |

Cruise, excursion, route, travel, and location records use `updatedAtUtc`/`deletedAtUtc`. Document records instead use `updatedAt` and a `deleted` flag. Do not equate these lifecycle representations.

### Nullable field edits

[P03.3](implementation-plan.md#nullable-field-validation) added [`FieldChange<T extends Object>`](../../lib/models/field_change.dart) to 34 fields across Cruise, Ship, Excursion, both route types and all seven travel subtypes. Editors use optional `copyWith` arguments such as `decknameChange`. Omission or `unchanged` retains the latest value, `set` accepts a non-null value including zero, and `clear` removes the value. Legacy arguments retain their null semantics. Supplying a non-null legacy value alongside an explicit `set` or `clear` for the same field raises `ArgumentError`. Location and sync timestamp sentinels, JSON shapes and equality are unchanged by P03.3.

The [cruise editor](../../lib/screens/details/cruise_edit_screen.dart#L88) uses the full active record to retain hidden children. The [travel editor](../../lib/screens/travel/travel_edit_screen.dart#L164) omits undisplayed fields such as `HotelItem.company`. The [excursion editor](../../lib/screens/excursions/excursion_edit_screen.dart#L429) preserves untouched plans and checks rebuilt plans through [`Excursion.checkedPaymentPlan`](../../lib/models/excursion.dart#L55). Clearing a price currently requires no plan, no plan edits and an empty resulting currency. See the [approved payment rules](target-architecture.md#excursion-payment-editing) for the remaining work.

## Existing implementation: state and ownership

[CruiseStore](../../lib/store/cruise_store.dart) extends `ChangeNotifier`, loads/persists the cruise aggregate, maintains an ID index, exposes visible/active records, updates nested entities, and coordinates sync. `upsertCruise`, `upsertExcursion`, `upsertTravelItem`, and `upsertRouteItem` are domain mutation entry points.

There is no single global `CruiseStore`. Home owns one unless a caller injects it; the caller owns an injected store. Hub/details load through temporary stores and retain model snapshots. Other screens and document services also construct stores. Each instance has its own in-memory state, listeners, and timer. Reloads on existing navigation paths refresh snapshots; one instance's notification does not update every other instance.

`CruiseStore._performAppSync()` reloads persisted data around the service call and reconciles intervening changes before publishing terminal progress. `AppSyncService` shares an in-flight sync across callers. These mechanisms do not form a transaction across every store or make every open screen reactive. See [persistence and sync](persistence-and-sync.md).

`ShareIntakeService` is a separate singleton `ChangeNotifier`. `DocumentStore` is a local metadata service, not a shared observable cruise store. Settings use `WebDavSettingsStore` and secure storage.

## Source map and shared components

| Path | Responsibility |
| --- | --- |
| `lib/store/`, `lib/sync/` | State, JSON persistence, migration, transport, merge, app sync/progress. |
| `lib/models/` | Aggregates, typed entities, document/share data, temporal and payment extensions. |
| `lib/services/documents/`, `lib/services/share/` | Document IO/lifecycle and native intake/assignment orchestration. |
| `lib/settings/` | WebDAV settings and secure storage. |
| `lib/screens/`, `lib/widgets/` | Screens, owner-specific document sections, `CruiseLocationSelector`, confirmation dialogs, map picker, temporal styling. |
| `lib/utils/` | Localized date/number/money formatting, parsing, and older helpers. |
| `lib/l10n/` | German/English ARBs and generated localization classes. |
| `lib/data/` | Existing `CruiseRepository`; no callers found in the inspected source. Do not assume it is the active persistence layer. |
| `android/`, `ios/` | Mobile integration; see [native share and snapshots](native-share-and-snapshots.md). |
| `web/`, `linux/`, `macos/`, `windows/` | Additional platform shells; presence does not establish feature parity or build support. |
| `test/`, `codemagic.yaml`, `demo/` | Tests, build definitions, and screenshot fixtures; see [validation](validation.md). |

## Existing implementation: localization

The ARBs [app_de.arb](../../lib/l10n/app_de.arb) and [app_en.arb](../../lib/l10n/app_en.arb) are the source of truth. `AppLocalizations` delegates support German/English. Generated classes are checked in under `lib/l10n/`; `pubspec.yaml` enables generation. [lib/l10n.yaml](../../lib/l10n.yaml) specifies the German template, but no root `l10n.yaml` exists. Automatic discovery of that configuration has not been validated by executing the generator.

Generator execution is an external human maintainer responsibility, never a coding-agent command. No generated files were changed during Phase 1. The explicit maintainer command is in [validation](validation.md).

## Mandatory architectural invariants

Keep business logic out of widgets, resolve entities through stores using IDs, encapsulate IO in services, and keep models coherent. Preserve legacy load and reconciliation safeguards until their authorized replacements are validated. Reuse shared services and the document pipeline; keep serialization and equality compatible. New Flutter strings must use `AppLocalizations` and all relevant ARBs. [AGENTS.md](../../AGENTS.md) remains authoritative for operational restrictions.

### Approved transition

P06 targeted commands and P10 editor integration will reuse `FieldChange` and enforce the approved payment rules. P09 moves ownership to one application composition root and injects both stores and one coordinator into production consumers. P10 couples local activation with validated publication, draft protection and removal of obsolete reloads. See [composition and editing](implementation-plan.md#composition-and-editing) and [activation boundaries](implementation-plan.md#activation-and-retirement). No parallel writer is permitted. Preserve production import, attachment and share flows. The experimental `feature/document-assistant` branch has no compatibility or release role.

## Known deviations

`ExcursionEditScreen._buildPaymentPlan` constructs payment rules and computes remainders in a screen. `showMapAppPicker` performs geocoding/platform operations in a widget helper. `ExcursionPaymentStatusExtension` depends on `BuildContext`/localization from the model directory. Some settings/map text and the application title are hardcoded. The settings footer still says sync will be added later.

Static ARB comparison found 217 German and 218 English text keys; `cruisePlanner` exists only in English. Older `lib/models/route_item.dart`, `lib/models/travel_old.dart`, and parallel `parseLocalizedNumber` helpers remain. No imports of the old model files, `number_localized.dart`, `route_utils.dart`, or `l10n_ext.dart` were found in the inspected application sources. This is a source-search result, not authorization to remove them.

## Unverified risks and future recommendations

Cross-instance stale state and concurrent persistence effects require controlled investigation (TB-005). [P03.2](implementation-plan.md#tb-007-validation) restored `deckname` equality. P03.3 covers selected editor save paths. Full concurrent-write protection and remaining editor integration coverage are pending. Use focused regressions before authorized corrections. The approved target grants no independent authority for a refactor or legacy cleanup.
