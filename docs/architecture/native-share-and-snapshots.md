# Native share intake and PDF snapshots

## Evidence boundary

This is a static description of Flutter, Kotlin, Swift, manifests, and Xcode configuration. Device behavior, extension signing, crash recovery, capture fidelity, and cleanup have not been verified by execution. Follow [AGENTS.md](../../AGENTS.md); findings are tracked in the [technical backlog](../technical-backlog.md).

## Existing implementation: shared Flutter contract

[ShareIntakeNativeBridge](../../lib/services/share/share_intake_native_bridge.dart) uses method channel `de.mailsmart.cruiseplanner/share_intake` (`getInitialSharedItems`) and event channel `de.mailsmart.cruiseplanner/share_intake/events`.

[ShareIntakeService](../../lib/services/share/share_intake_service.dart) is a singleton `ChangeNotifier`. It loads `share_intake_queue_v1`, subscribes to native events on Android/iOS, creates batches with IDs/source/timestamps, and persists pending items. Non-mobile targets do not initialize native intake. [share_intake_payload.dart](../../lib/models/share/share_intake_payload.dart) normalizes files, URLs, and text, including URL extraction from shared text.

[PendingShareAssignmentService](../../lib/services/share/pending_share_assignment_service.dart) lists targets grouped by cruise for all five owners: cruise, excursion, travel item, port call, and sea day. File assignment uses existing document section services. URL assignment supports a link-only document or the snapshot flow, and completion removes matching URL items from the batch. Plain text without a usable URL is reviewable but not assigned through these document flows.

`PendingShareReviewScreen` and `PendingShareAssignmentScreen` handle interaction in Flutter. Native transport buffers are separate handoff mechanisms; they are not an alternative Flutter review/assignment business queue.

## Existing implementation: Android

[MainActivity.kt](../../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/MainActivity.kt) implements the share method/event handlers. It handles initial intents and `onNewIntent`, normalizes `ACTION_SEND`/`ACTION_SEND_MULTIPLE`, handles stream/clip-data URIs and text, and copies content URIs to `cacheDir/share_intake` as needed. Pending initial items are held until delivered to Flutter; consumed intent data is cleared.

[AndroidManifest.xml](../../android/app/src/main/AndroidManifest.xml) configures the activity as `singleTask`, declares share filters for text/images/other files, and includes Internet permission. Native intake has no Flutter plugin dependency dedicated to receiving shares.

## Existing implementation: iOS

[ShareViewController.swift](../../ios/Share%20Extension/ShareViewController.swift) is a native UIKit extension using item providers. It copies incoming files/images to shared storage and appends persisted batches under `ShareQueueKey` in App Group `UserDefaults`.

The inspected [Xcode project](../../ios/Runner.xcodeproj/project.pbxproj) sets `CUSTOM_GROUP_ID` to `group.de.mailsmart.cruiseplanner.share` for Runner and Share Extension. Their Info.plist/entitlements consume that configuration. Runner and the extension use deployment target 13.0; [Podfile](../../ios/Podfile) also specifies iOS 13.0. Provisioning capabilities/profile validity are external and unverified.

[AppDelegate.swift](../../ios/Runner/AppDelegate.swift) reads shared batches on launch, on becoming active, and through the existing `ShareMedia-...` URL scheme. It also reads older `ShareKey`/`ShareTypeKey` representations. `readQueuedSharedBatches()` removes the native queued payload during reading, before a Flutter-side durable acknowledgment is visible in the protocol.

Despite its name, `ShareViewController.persistAndRedirect()` currently queues data, displays a result asking the user to open Cruise Planner, and completes the extension request. Do not document that method as an unconditional automatic launch of the main app.

## Existing implementation: URL capture

[UrlSnapshotWebViewController](../../lib/services/documents/url_snapshot_webview_controller.dart) exposes `loadUrl`, `reload`, and `capturePdf` through per-view method/event channels. `UrlSnapshotViewState` tracks page/loading/title/error/capture state. The [UrlSnapshotWebView widget](../../lib/widgets/documents/url_snapshot_webview.dart) embeds native Android/iOS platform views; other platforms are marked unsupported by the controller.

| Native source | Implementation |
| --- | --- |
| [UrlSnapshotWebViewFactory.kt](../../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/UrlSnapshotWebViewFactory.kt) | Android WebView capture, viewport bitmaps, overlap detection/cropping, overlay handling, and `PdfDocument` output. |
| [URLSnapshotWebViewFactory.swift](../../ios/Runner/URLSnapshotWebViewFactory.swift) | WKWebView capture of visible segments, overlap/luminance analysis, overlay handling, and PDF page composition. |

Both implementations expose `capturePdf` and contain `captureVisibleSegmentsAsPdf` with a 100-page safety limit. Capture operates on the loaded interactive page state, potentially after user login. The result is a PDF assembled from captured page segments; it is not a guarantee of complete dynamic-page content or a semantic/text-preserving PDF export.

The Flutter capture screen delegates import/linking to `UrlDocumentService`, preserving the existing document pipeline. Temporary PDF cleanup occurs in `saveSnapshot()`; that does not prove cleanup of every platform cache or every cancellation/failure path.

## Mandatory architectural invariants

Keep share intake native, thin, and normalized behind the shared Flutter bridge. Do not add a competing receiving plugin or duplicate pending-review/assignment/import logic. Keep the iOS extension lightweight and separate from Runner, using App Groups/shared resources. The main app owns review and assignment. Preserve Android intent encapsulation, iOS handoff, signing/build setup, and the existing import pipeline. Platform capture belongs in dedicated platform code, not domain widgets.

## Known deviations

The extension displays hardcoded English status text and a `debugLabel` containing internal queue/App Group information (`configureUI`, `updateStatus`, `persistAndRedirect`). Android `writeDebugBitmapIfNeeded()` writes selected captured pages as PNGs in the cache without a visible debug-build guard at its call/helper. Both capture implementations contain extensive diagnostics. These are recorded as TB-008, not removed here.

The snapshot factories contain substantial image-processing logic. The thin-bridge rule describes the desired intake responsibility boundary; it must not be used to pretend that existing platform PDF processing is trivial or authorize an unrelated rewrite.

## Unverified risks and future recommendations

TB-006 tracks the possible iOS handoff gap between native queue consumption and Flutter persistence. TB-015 tracks lifetime/cleanup of native share staging and snapshot files. Native capture correctness and lifecycle transitions lack device regression evidence (TB-012). Future validation should cover cold/warm launch, multiple shares, termination between handoff steps, missing temporary files, cancellation, long/dynamic pages, and login-dependent pages using synthetic data. No production content or backup was accessed for Phase 1.
