# fanctl macOS UI — spec checklist and evidence

Audit of the shipped UI against `UI_SPEC_FINAL.md` and `MOCKUPS.md`.
Date: 2026-08-03. Toolchain: Swift 6.3.3, macOS 26.0, arm64.

Evidence types: `T` = automated test, `B` = build/command exit code,
`S` = rendered fixture screenshot verified by OCR, `C` = code.

## Presentation

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 1 | Menu-bar item: icon, optional temperature, optional mode glyph | done | `C` MenuBarLabel; `S` 01, 02 |
| 2 | Menu bar hides cached values when not connected | done | `C` MenuBarLabel.labelText guards `case .connected` only |
| 3 | 360pt popover: header, thermal summary, fan rows, profiles, footer | done | `S` 01–07 (rendered at exactly 360pt wide) |
| 4 | Dashboard: overview, fans, control, sensors, daemon diagnostics | done | `S` 20 (OCR reads all five section headings) |
| 5 | Manual controls sheet: fixed RPM and maximum | done | `S` 40–44 |
| 6 | Settings: menu-bar display, refresh interval, unit, appearance | done | `S` 50, 51 |
| 7 | Light and dark mode across every surface | done | `S` light/dark pairs 01/02, 03/04, 13/14, 20/21, 32/33, 40/41, 50/51 |
| 8 | Dashboard usable at its 540x480 minimum | done | `S` 31, 32, 33; OCR shows no text touching a panel edge |
| 9 | Thermal descriptor incl. the 95°C+ presentation label | done | `T` testCriticalFixtureReportsCriticalDescriptor; `S` 07, 24 |

## Connection and freshness states

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 10 | Connecting / loading state | done | `S` 15 (genuine in-flight render) |
| 11 | Connected state | done | `S` 01 |
| 12 | Stale state labels the data age and disables writes | done | `C` staleNotice/staleBanner; `S` 16, 30 (OCR reads "Showing data from") |
| 13 | Disconnected state: cause, socket path, Retry, install help | done | `S` 08, 09, 29 (OCR reads the socket path and Retry) |
| 14 | Disconnected in the dashboard, not only the popover | done | `C` DashboardView.disconnectedBanner; `S` 29 |
| 15 | Poll failures back off 2, 4, 8, 16, then 30s | done | `T` testBackoffScheduleMatchesSpec |
| 16 | Backoff applies even when cached values exist | done | `C` AppModel.pollLoop keys off `connectionError != nil` only |
| 17 | Retry resets the backoff | done | `T` testRetryResetsBackoffCounterSynchronously |

## Error and partial-data states

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 18 | Malformed output: concise message, raw response in a disclosure | done | `S` 13, 14, 25 (OCR reads the message and "Details") |
| 19 | A status failure disables every write | done | `T` testMalformedStatusDisablesWrites |
| 20 | A malformed first response must not show an endless spinner | fixed | `C` MenuBarView.popoverBody; `S` 13, 14 |
| 21 | Sensor read failure keeps fan controls and profiles available | done | `T` testSensorFailureKeepsFanControlsAndProfilesAvailable; `S` 11, 27 |
| 22 | Profiles disabled only on a CONFIRMED lack of sensors | done | `T` testConfirmedNoSensorsDisablesProfilesButNotFanControls; `S` 10, 26 |
| 23 | No controllable fans: writes disabled, explanatory copy | done | `T` testNoFansDisablesEveryWrite; `S` 12, 28 |
| 24 | Non-intersecting fan ranges replace RPM input with an explanation | done | `T` testDisjointFanRangesHaveNoSharedRPM; `S` 43 |
| 25 | Command failure or failed verification: inline error, last confirmed mode preserved, Retry / Return to Automatic | done | `C` MenuBarView.commandErrorNotice, DashboardView.commandErrorView |

## Command correctness and safety

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 26 | Requests are serialized; one in flight at a time | done | `T` testOnlyOneTransportRequestIsEverInFlight |
| 27 | A command supersedes an obsolete poll, which must not overwrite verified state | done | `T` testObsoletePollResultNeverOverwritesVerifiedState |
| 28 | Every command verifies against a fresh status before claiming success | done | `C` AppModel.sendCommand → fetchAll → verifyCommand |
| 29 | Maximum is only claimed as generic manual mode, never as proven max | done | `C` AppModel.verifyCommand `.max` case and its comment |
| 30 | Persistence notice: fanctld keeps a non-automatic mode after quit | done | `C` persistenceNotice; `S` 03, 04, 22 |
| 31 | QA never writes real fans | done | `T` testEveryFixtureStateRejectsEveryWrite (all 13 states x 4 writes) |
| 32 | Fixture mode is opt-in and documented as such | done | `C` pickTransport; README "Fixture mode is opt-in" |

## Accessibility and input

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 33 | VoiceOver labels on the menu-bar item, notices, and controls | done | `C` accessibilityLabel / accessibilityElement in MenuBarView, DashboardView |
| 34 | Keyboard shortcuts, shown in the footer | done | `C` FooterButton glyphs ⌘D / ⌘, / ⌘Q; ⌘R refresh in the toolbar |
| 35 | Reduce Motion: no spinning indicators | done | `C` PendingIndicator, motionSafeAnimation |
| 36 | Increase Contrast: secondary text promoted to primary | done | `C` adaptiveSecondary applied at 34 sites |
| 37 | Escape closes sheets | done | `C` ManualControlsSheet cancel button keyboardShortcut(.cancelAction) |

## Packaging and docs

| # | Requirement | Status | Evidence |
|---|---|---|---|
| 38 | Documented, executable install/launch workflow | done | `B` `Scripts/make_app_bundle.sh` exit 0 |
| 39 | Bundle plist matches the bundled binary name | fixed | `B` script asserts CFBundleExecutable == fanctl-ui |
| 40 | Menu-bar-only agent (no Dock icon) | done | `C` LSUIElement true in the generated plist |
| 41 | Fixture flags and QA scripts documented | done | README "Fixture flags", "Offscreen rendering", "QA scripts" |

## Verification commands

```
swift build                                  exit 0, no warnings
swift build --product fanctl-ui              exit 0
swift test                                   exit 0, 82 tests, 0 failures
xcodebuild -scheme fanctl-ui -destination 'platform=macOS' build
                                             ** BUILD SUCCEEDED **, exit 0
Scripts/make_app_bundle.sh                   exit 0
Scripts/capture_fixtures.sh                  exit 0, 38 PNGs, 0 clipped, 0 blank
Scripts/verify_shots.py                      exit 0, 38/38 verified
```

## Known limitations

- Screenshots were verified mechanically: exact rendered bounds, opacity and
  flat-colour ratios from the renderer, plus Vision OCR asserting the expected
  copy is present and that no recognised text touches a panel edge. No human
  eyes have reviewed them, so subjective polish (visual balance, icon choice,
  colour harmony) is unverified.
- Contrast was not measured numerically. `adaptiveSecondary()` promotes secondary
  text to primary under Increase Contrast, but no WCAG ratio was computed, and
  two ternary foreground styles in the fan rows still use a raw `.secondary`.
- The bundle is ad-hoc signed only: not notarized, and there is no
  `SMAppService`/login-item install flow.
- Fixture data is canned, so real-hardware behaviour (actual SMC keys, fan ramp
  timing, daemon profile loops) is exercised only by the daemon-side tests, not
  by this UI work.
- The renderer drives real SwiftUI layout but not real user input: hover states,
  drag on the RPM slider, focus rings and sheet presentation animations are not
  covered by the screenshot suite.