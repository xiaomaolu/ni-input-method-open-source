import Foundation
import Testing
@testable import AIIMEDiagnostics

private let bundle = "com.bluuemp.inputmethod.aiime"
private let mode = bundle + ".pinyin"
private func snapshot(enabled: Bool? = true, listed: InputSourceListMembership = .present,
                      legacy: InputSourceListMembership = .absent, registered: Bool? = true,
                      selectable: Bool? = true, selected: Bool? = false,
                      parent: Bool? = true) -> InputSourceHealthSnapshot {
    .init(parentRegistered: parent, modeRegistered: registered, modeEnabled: enabled,
          modeSelectable: selectable, modeSelected: selected,
          preferences: .init(modern: listed, legacy: legacy))
}

@Test func enabledListRequiresExactNiModeRatherThanParentOrAnotherMethod() {
    let parent: [String: Any] = ["Bundle ID": bundle, "InputSourceKind": "Keyboard Input Method"]
    let other: [String: Any] = ["Bundle ID": bundle, "InputSourceKind": "Input Mode", "Input Mode": bundle + ".other"]
    let spoofed: [String: Any] = ["Bundle ID": bundle + ".other", "InputSourceKind": "Input Mode", "Input Mode": mode]
    let target: [String: Any] = ["Bundle ID": bundle, "InputSourceKind": "Input Mode", "Input Mode": mode]
    #expect(InputSourceListMembership.parse([parent, other, spoofed], bundleID: bundle, modeID: mode) == .absent)
    #expect(InputSourceListMembership.parse([parent, other, target], bundleID: bundle, modeID: mode) == .present)
}

@Test func unreadableAndMalformedListsNeverBecomeDisabledChoices() {
    #expect(InputSourceListMembership.parse(nil, bundleID: bundle, modeID: mode) == .unavailable)
    #expect(InputSourceListMembership.parse("unexpected", bundleID: bundle, modeID: mode) == .invalid)
    #expect(InputSourceListMembership.parse(["unexpected"], bundleID: bundle, modeID: mode) == .invalid)
    #expect(InputSourceListMembership.parse([["future_field": "value"]], bundleID: bundle, modeID: mode) == .invalid)
    #expect(InputSourceListMembership.parse([["InputSourceKind": "Input Mode", "Input Mode": mode]],
        bundleID: bundle, modeID: mode) == .invalid)
    #expect(InputSourceListMembership.parse([["InputSourceKind": "Keyboard Layout", "KeyboardLayout ID": 0]],
        bundleID: bundle, modeID: mode) == .absent)
    #expect(InputSourceListMembership.parse([["Bundle ID": bundle, "InputSourceKind": "Future Kind"]],
        bundleID: bundle, modeID: mode) == .invalid)
    #expect(InputSourceListMembership.parse([["Bundle ID": bundle, "InputSourceKind": "Input Mode"]],
        bundleID: bundle, modeID: mode) == .invalid)
    #expect(snapshot(listed: .unavailable, legacy: .unavailable).status == .unknown)
    #expect(snapshot(listed: .unavailable, legacy: .unavailable).configuredEnabled == nil)
    #expect(snapshot(listed: .invalid, legacy: .present).status == .unknown)
    #expect(snapshot(listed: .invalid, legacy: .present).configuredEnabled == nil)
}

@Test func modernOptOutTakesPrecedenceOverStaleLegacyRecord() {
    let result = snapshot(enabled: false, listed: .absent, legacy: .present)
    #expect(result.status == .notEnabled)
    #expect(result.configuredEnabled == false)
    #expect(snapshot(listed: .present, legacy: .absent).status == .recordsAgree)
    #expect(snapshot(listed: .unavailable, legacy: .present).status == .recordsAgree)
    #expect(snapshot(enabled: false, listed: .unavailable, legacy: .absent).status == .notEnabled)
}

@Test func missingParentOrModeAndNonselectableModeAreNotHealthy() {
    #expect(snapshot(registered: false).status == .missingRegistration)
    #expect(snapshot(registered: nil).status == .unknown)
    #expect(snapshot(selectable: false).status == .notSelectable)
    #expect(snapshot(parent: false).status == .inconsistent)
    #expect(snapshot(enabled: nil).status == .unknown)
    #expect(snapshot(selectable: nil).status == .unknown)
}

@Test func enabledFlagAndSelectedSourceCannotHideContradictoryLists() {
    #expect(snapshot(listed: .absent).status == .inconsistent)
    #expect(snapshot(enabled: false).status == .inconsistent)
    #expect(snapshot(enabled: false, listed: .absent, selected: true).status == .inconsistent)
    #expect(snapshot(selected: true).status == .recordsAgree)
    #expect(snapshot(selected: true).reportFields.contains("menu_visibility=not_verified physical_keyboard=not_verified"))
}

@Test @MainActor func healthProbeRecoversTransientMissingStateAndStopsOnAgreement() async throws {
    var calls = 0
    var waits = 0
    let result = try await InputSourceHealthProbe.observe(sample: {
        calls += 1
        return calls == 1 ? snapshot(registered: false) : snapshot()
    }, pause: { waits += 1 })
    #expect(calls == 2 && waits == 1)
    #expect(result.latest.status == .recordsAgree)
    #expect(result.samples.map(\.status) == [.missingRegistration, .recordsAgree])
    let immediate = try await InputSourceHealthProbe.observe(sample: { snapshot() },
        pause: { Issue.record("A healthy check must not wait") })
    #expect(immediate.samples.count == 1)
}

@Test @MainActor func persistentFailureIsBoundedAndKeepsEachObservation() async throws {
    var waits = 0
    let result = try await InputSourceHealthProbe.observe(sample: { snapshot(listed: .absent) }, pause: { waits += 1 })
    #expect(waits == 2 && result.samples.count == 3)
    #expect(result.latest.status == .inconsistent)
    #expect(result.reportLines.contains("source_health_history=inconsistent,inconsistent,inconsistent"))
}

@Test @MainActor func cancelledHealthCheckDoesNotSampleAgainOrReturnStaleSuccess() async {
    var calls = 0
    let task = Task { @MainActor in
        try await InputSourceHealthProbe.observe(sample: { calls += 1; return snapshot(registered: false) },
            pause: { withUnsafeCurrentTask { $0?.cancel() } })
    }
    do { _ = try await task.value; Issue.record("Cancelled observation returned a result") }
    catch { #expect(error is CancellationError) }
    #expect(calls == 1)
}
