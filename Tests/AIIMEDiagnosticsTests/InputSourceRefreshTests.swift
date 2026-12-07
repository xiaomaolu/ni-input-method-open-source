import Foundation
import Testing
@testable import AIIMEDiagnostics

@Test func refreshPreservesEnabledRecordsWithoutEnablingAgain() {
  var events: [String] = []
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: true,
    refreshBundle: { events.append("bundle"); return true },
    register: { events.append("register"); return true },
    enabled: { true }, enable: { Issue.record("Already enabled"); return false },
    select: { events.append("select"); return true }, wait: {})
  #expect(result == .refreshed)
  #expect(events == ["bundle", "register", "select"])
}

@Test func refreshUsesStateAfterRegistration() {
  var enabled = false
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: false,
    refreshBundle: { true }, register: { enabled = true; return true },
    enabled: { enabled }, enable: { Issue.record("Registration already enabled Ni"); return false },
    select: { Issue.record("Preserve another active source"); return false }, wait: {})
  #expect(result == .refreshed)
}

@Test func disabledChoiceSkipsAllRegistrationAndActivation() {
  var changed = false
  let result = InputSourceRefresh.run(shouldEnable: false, restoreSelection: true,
    refreshBundle: { changed = true; return true }, register: { changed = true; return true },
    enabled: { false }, enable: { changed = true; return true },
    select: { changed = true; return true }, wait: {})
  #expect(!changed)
  #expect(result == .preservedDisabled)
}

@Test func refreshWaitsForDelayedEnablement() {
  var enabled = false
  var ticks = 0
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: false,
    refreshBundle: { true }, register: { true },
    enabled: { enabled }, enable: { true },
    select: { Issue.record("Preserve another active source"); return false },
    wait: { ticks += 1; if ticks == 3 { enabled = true } })
  #expect(result == .refreshed)
  #expect(enabled)
}

@Test func refreshReportsEnablementReadbackTimeout() {
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: true,
    refreshBundle: { true }, register: { true }, enabled: { false }, enable: { true },
    select: { Issue.record("Cannot select a disabled source"); return true }, wait: {})
  #expect(result == .enablementFailed)
}

@Test func refreshReportsSelectionFailureWhileKeepingEnablement() {
  var enableCalls = 0
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: true,
    refreshBundle: { true }, register: { true }, enabled: { true },
    enable: { enableCalls += 1; return true }, select: { false }, wait: {})
  #expect(result == .selectionFailed)
  #expect(enableCalls == 0)
}

@Test func refreshStopsAfterRegistrationFailure() {
  let result = InputSourceRefresh.run(shouldEnable: true, restoreSelection: true,
    refreshBundle: { true }, register: { false }, enabled: { true },
    enable: { Issue.record("Registration failed"); return true },
    select: { Issue.record("Registration failed"); return true }, wait: {})
  #expect(result == .registrationFailed)
}

@Test func upgradeWaitsForCommittedReceiptAndIsBoundToUserBuildAndInstallation() throws {
  let request = InputSourceUpgradeRequest(installationID: "installation", targetBuild: "b57", consoleUID: 501,
    previousReceiptTime: 100, createdAt: 200, restoreEnabled: true, restoreSelected: false)
  #expect(request.isEligible(build: "b57", uid: 501, completedID: nil, now: 201))
  #expect(!request.isEligible(build: "b56", uid: 501, completedID: nil, now: 201))
  #expect(!request.isEligible(build: "b57", uid: 502, completedID: nil, now: 201))
  #expect(!request.isEligible(build: "b57", uid: 501, completedID: "installation", now: 201))
  #expect(request.isEligible(build: "b57", uid: 501, completedID: nil, now: 200 + 86400))
  #expect(!request.isEligible(build: "b57", uid: 501, completedID: nil, now: 199))
  for (timestamp, expected) in [(100, false), (101, true)] {
    let data = try PropertyListSerialization.data(fromPropertyList: ["install-time": timestamp], format: .xml, options: 0)
    #expect(request.receiptCommitted(data) == expected)
  }
  #expect(!request.receiptCommitted(Data("not a receipt".utf8)))
}

@Test func confirmationIsBoundedAndAcceptsDelayedState() {
  var ticks = 0
  #expect(InputSourceRefresh.confirm(attempts: 4, read: { ticks == 3 }, wait: { ticks += 1 }))
  #expect(ticks == 3)
  ticks = 0
  #expect(!InputSourceRefresh.confirm(attempts: 4, read: { false }, wait: { ticks += 1 }))
  #expect(ticks == 4)
}
