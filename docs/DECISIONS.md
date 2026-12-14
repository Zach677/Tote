# Tote Architecture and Decisions

Tote is a local-only iOS 26 UIKit app that unifies campus parcel pickup codes, tracking numbers, and locker actions across multiple channels in one place.

## Scope and Non-Goals

- **In scope**: Unified pending-parcel dashboard grouped by pickup point; fast copy and mark-picked actions; clipboard ingestion for family-shared codes and tracking numbers; unified App Intents ingestion for iOS Shortcuts (screenshot text extraction, Share Sheet shortcuts, SMS automations, and clipboard actions); native Yixiaoji locker sync and unlock with Safari H5 fallback; fast launch into Duoduo Station pickup and identity barcode pages; Phase 3 widgets and Control Center launch button.
- **Out of scope**: Cloud backend or third-party paid tracking APIs; reverse-engineering or bypassing private anti-bot signatures (such as Pinduoduo `anti_content`); bundling third-party native app launchers that the user does not install (such as standalone Cainiao or SF Express apps).

## Settled Decisions

### D1. Native UIKit Local-First Architecture
- Built on `Modern.UIKit` (iOS 26, Swift 6, programmatic UIKit, `MainActor` default isolation).
- All parcel parsing, deduplication, station classification, and state transitions live in `Packages/Core` (UI-free, tested with `mise test-core`).
- All parcel data and web sessions remain local on the user's iPhone.

### D2. Duoduo Station (Pinduoduo) Integration
- **Chosen**: Fixed deep link (`pinduoduo://com.xunmeng.pinduoduo/mdkd/package`) for 1-tap access to pending parcels, shelf photos, waybill addition, and the identity barcode tab; combined with unified App Intent ingestion (Phase 2) so screenshots or copied codes from Pinduoduo and Taobao enter Tote without switching apps.
- **Rejected**: Embedded `WKWebView` login to `mobile.yangkeduo.com/mdkd/package`. Real-device verification showed that standalone browser login redirects back to the login screen within 1 second, omits the identity barcode tab, and signs out the native Pinduoduo iOS app.
- **Rejected**: Reverse-engineering private signed Pinduoduo endpoints (`anti_content`). Even with list endpoints, multi-channel stations split inbound records across Pinduoduo and Taobao/Cainiao, and privacy-number or other-SIM deliveries do not appear by phone lookup without submitting the tracking number.

### D3. Yixiaoji Locker Integration
- **Chosen (Native 1B)**: Communicate directly with the undocumented endpoints used by the official `https://ai.iepple.com` H5 portal (`h5_login`, `userinfo`, `search`, `getLocalizationList`, `tackLockOrder`, `checkOrder`) using `URLSession`, storing the user's session token locally in iOS Keychain (`KeychainYixiaojiSessionStore`). No embedded `WKWebView` tab.
- **Fail-Closed Unlock & Sync Constraints**:
  - Never send `tackLockOrder` without an explicit locker target (`cabinetMAC` or `siteID`) or while locker metadata is still loading.
  - Lock sheet dismissal (`isModalInPresentation`) while an unlock request is in flight. During `tackLockOrder`, only definite pre-dispatch errors (offline, DNS, connection refused, TLS) and explicit server rejections/401 fail normally; any other transport error, non-2xx HTTP status (except 401), undecodable or code-less response, cancellation, empty `order_sn`, or failed `checkOrder` fails closed as `.unlockUnconfirmed` so the user checks the door before retrying.
  - Reconcile picked-up state on pending locker parcels confirmed by Yixiaoji (`source == .synced`, including pasted/manual locker parcels matched during a prior sync) only when the remote pending fetch succeeded with `code == 1` and without pagination truncation; never auto-complete unconfirmed pasted or manual parcels.
  - Keep **Open Yixiaoji in Safari** (`https://ai.iepple.com/h5/#/`) as the fallback whenever the undocumented protocol changes, expires, or requires WeChat overdue payment.
- **Rejected**: Embedded `WKWebView` tab. Real-device dogfooding showed the WebView was redundant and opened on the account's previously bound station rather than the parcel's actual cabinet.

### D4. Cainiao, SF Express, JD, and Family-Ordered Parcels
- The user does not install standalone Cainiao or SF Express apps. Do not clutter the primary action bar with `cainiao://` or `sfexpress://` buttons.
- **Phase 1**: Explicit paste via native `UIPasteControl` inside the Quick Add sheet (plus manual entry fallback from both empty and unparsed states) handles family-forwarded pickup codes and tracking numbers immediately without triggering iOS automatic pasteboard permission banners.
- **Phase 2**: A single `AddParcelsFromText` App Intent in the main app target serves as the unified ingestion path for iOS Shortcuts:
  - Screenshot / Share Sheet capture via Shortcuts' built-in **Extract Text from Image** action (covers Taobao app notifications, Pinduoduo pickup screens, and WeChat images without an early Share Extension target or App Group migration).
  - SMS personal automations as an additional trigger feeding the same intent (real-device evidence showed Taobao deliveries to Duoduo Station often notify via Taobao app push rather than SMS, so SMS alone is insufficient).
  - One-tap clipboard ingestion via Action Button or Back Tap.
  - Custom offline Apple Vision OCR (`VisionImageTextRecognizer`) is integrated in-app via `PHPickerViewController` (1–5 images) and `UIPasteControl` (`UTType.image`), decoding bytes strictly in memory via `loadDataRepresentation` + `CGImageSourceCreateThumbnailAtIndex` (`<= 2048px`) without writing images to disk or adding photo-library permissions. Optional JD H5 / SF web sync remains deferred.

### D5. Optional Home Quick Links (Default Off)
- Hardcode `pinduoduo://com.xunmeng.pinduoduo/mdkd/package`, `cainiao://desktop/station_code`, and `sfexpress://` in `AppDependencies` rather than exposing editable URL scheme fields or calling `canOpenURL`.
- Home Quick Links default to empty (`[]`, 0pt height on Pending) and can be toggled individually in **Settings → Home Quick Links** without cluttering the dashboard by default. Tapping a tracking-only row copies the tracking number with a toast without forcing an external app launch. Phase 3 adds an iOS Control Center `ControlWidget` and Lock Screen / Home Screen widgets.

### D6. Privacy and Repository Hygiene
- Never commit real phone numbers, real tracking numbers, real pickup codes, real campus/building names, real screenshots, session cookies, or personal Apple signing team IDs.
- All tests and previews must use synthetic fixtures (for example `12-3-0000`, `YT0000000000000`, `Sample Locker A1`).
- Keep personal signing settings (`DEVELOPMENT_TEAM`) in untracked `Configuration/Developer.xcconfig`.
- Never log full Yixiaoji request URLs because the undocumented H5 search endpoints require `token` in URL query parameters.

### D7. Phase 1 UI Shell, Lifecycle, and Local Persistence
- **Single-Navigation Shell**: `RootViewController` is a `UINavigationController` hosting `DashboardViewController` directly (no bottom tab bar now that Yixiaoji uses native 1B integration).
- **Visual Identity (Wave 1 · Direction A Paper & Ink)**: Monochrome ink `AccentColor` (`#111113` Light / `#F5F5F7` Dark), pure paper surfaces (`#FFFFFF` / `#09090B`), `1px` inset hairlines, optical suffix highlighting on pickup codes (`PickupCodeDisplayFormatter`, 8-digit 4+4 display with raw unspaced copy), and zero colored channel tiles. Only locker >24h overdue amber, door-opened green dot, and destructive red text use chromatic accents.
- **List Grouping & Direction**: Pending view shows (1) optional Home Quick Links strip (default off), (2) named `.station` groups naturally grouped by `stationLabel` (omitting redundant station name inside rows), (3) remaining non-empty `PickupChannel` sections (unnamed `.station`, unified `.locker`, `.jd`, `.sfExpress`, `.other`), (4) `↗ To Send · Returns` for `.outbound` return/drop-off codes, and (5) `Waiting for Pickup Code` for tracking-only parcels. Header counts all pending items (hidden at 0).
- **Parcel Lifecycle & Retention**: Two states (`pending` and `pickedUp`), plus permanent deletion with 3.5s (7.0s VoiceOver) interactive Undo toast above the floating dock (covering completion, restore via `restoreStatus`, and deletion via `restoreDeleted`). Picked-up retention is user-configurable (`7` / `30` / `90` days or `Forever`, default `30` days) with conditional confirmation when shortening prunes existing records.
- **Detail & Unlock Routing**: Single-source `Parcel.detailRoute(isSignedInToYixiaoji:)` routes Yixiaoji smart lockers to `LockerUnlockViewController` (with single button-embedded loading indicator and B1 edit/lookup race guards) and all other coded parcels / return codes to `ParcelDetailSheetViewController`.

### D8. Pre-Launch No Backward Compatibility (with TestFlight `100.0 (1)` Exception)
- Avoid legacy shims before official App Store release, with one targeted exception: `Parcel.init(from:)` uses `decodeIfPresent(ParcelDirection.self, forKey: .direction) ?? .pickup` so existing `parcels.json` records on real-device internal TestFlight `100.0 (1)` decode cleanly without triggering `corruptedData`, while invalid values still fail closed.

## Phased Delivery Plan

Each phase must ship a usable, verified app on its own.

### Phase 1: Core Daily-Driver App
- Single-navigation UIKit app (`RootViewController` -> `DashboardViewController`):
  - **Parcels Dashboard**: Diffable list with Pending / Picked Up segment switch and pull-to-refresh Yixiaoji sync; top Duoduo quick-action row (`pinduoduo://com.xunmeng.pinduoduo/mdkd/package`); non-empty `PickupChannel` sections (`Station`, `Locker`, `JD`, `SF Express`, `Other`) with station/cabinet names in secondary text; dedicated bottom **Waiting for Pickup Code** section for tracking-only parcels (tap copies tracking number and opens Duoduo); large tabular pickup code typography; tap to copy code (or open native Locker Unlock sheet for Locker parcels); swipe to mark picked up / restore / delete; navigation bar `+` opens Quick Add sheet with `UIPasteControl`, live parser preview with 1-tap inline channel switching, tap-to-edit detail form, and manual entry from both initial and unparsed states; navigation bar gear opens Settings sheet to manage Yixiaoji Keychain login/sync and install preset iOS Shortcuts.
  - **Native Yixiaoji Locker (1B)**: Keychain-backed `LiveYixiaojiClient` (`h5_login`, `userinfo`, `search`, `getLocalizationList`, `tackLockOrder`, `checkOrder`), fail-closed `LockerUnlockViewController` sheet, two-way sync reconciliation for non-truncated remote lists, and Safari H5 fallback.
- **`Packages/Core`**: `Parcel` model, `PickupChannel` enum, `ParcelStatus` (`pending` / `pickedUp`), atomic JSON `ParcelStore` with 30-day picked-up auto-pruning and synced-parcel reconciliation, deterministic `PickupParser` (SMS text, family chat text, bare-code format heuristics, carrier waybill detection), deduplication/merge engine, `YixiaojiModels` lossy response decoders, and comprehensive Swift Testing coverage.
- **Verification**: `mise check` passes cleanly (`format-lint`, `validate-xcstrings`, `test-core`, `test-app`).

### Phase 2: Unified Shortcuts Ingestion (Option E)
- `AddParcelsFromTextIntent` (`AppIntents` in main app target) + `AppShortcutsProvider` so iOS Shortcuts covers screenshot OCR (built-in **Extract Text from Image** + Share Sheet), 1-tap current-screen capture, SMS personal automations, and clipboard Action Button / Back Tap via one ingestion path.
- One-tap preset iCloud Shortcut install links in Settings (`Capture Current Screen`, `Import from Screenshot`, `Import from Clipboard`, `Import from SMS`) plus Message automation setup guidance.
- Automatic foreground dashboard refresh when parcels are added outside the foreground UI.
- Custom offline Apple Vision OCR (`VNRecognizeTextRequest`) only if built-in Shortcuts text extraction proves insufficient on real screenshots.

### Phase 3: System Surfaces
- Migrate `ParcelStore` directory URL to an App Group container.
- `WidgetKit` Home Screen and Lock Screen widgets showing remaining parcel count and top pickup codes.
- iOS Control Center `ControlWidget` for 1-tap Duoduo identity barcode launch.

## Open Items and Unverified Assumptions

| Item | Why Deferred | Verification Needed |
| --- | --- | --- |
| Physical locker unlock on `ai.iepple.com` | Must be tested while physically standing at a locker | Verify `tackLockOrder` + `checkOrder` opens the physical door and returns the compartment number |
| `ai.iepple.com` Keychain token lifetime | Needs multi-day real-device observation | Observe how often re-login is required and whether `userinfo` refreshes tokens |
| Shortcuts built-in "Extract Text from Image" accuracy on iOS 26 | Needs real Taobao / Pinduoduo / WeChat screenshots on device | Verify whether built-in OCR cleanly feeds `AddParcelsFromTextIntent` or if custom Vision OCR is needed |
| Deeper PDD URL scheme directly opening the identity barcode tab | Public research only confirmed `mdkd/package` | Update `AppDependencies.duoduoStationURL` if a deeper route is discovered |
