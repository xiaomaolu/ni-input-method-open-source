import Testing

@testable import AIIMEDiagnostics

private typealias Installation = InputSourceInstallation
private let absent = Installation.Snapshot(
  parentFound: false, modeFound: false, parentEnabled: false, modeEnabled: false
)
private let disabled = Installation.Snapshot(
  parentFound: true, modeFound: true, parentEnabled: true, modeEnabled: false
)
private let enabled = Installation.Snapshot(
  parentFound: true, modeFound: true, parentEnabled: true, modeEnabled: true
)

@Test func freshInstallationRegistersBeforeEnabling() {
  var state = absent
  var events: [String] = []
  let result = Installation.reconcile(
    snapshot: { state },
    register: {
      events.append("register")
      state = disabled
      return true
    },
    enable: {
      events.append("enable")
      state = enabled
      return true
    },
    waitBeforeRetry: { events.append("wait") }
  )
  #expect(result == .registeredAndEnabled)
  #expect(events == ["register", "enable"])
}

@Test func upgradePreservesCompleteEnabledRegistrationWithoutAnyWrites() {
  var events: [String] = []
  let result = Installation.reconcile(
    snapshot: { enabled },
    register: {
      events.append("register")
      return true
    },
    enable: {
      events.append("enable-request")
      return true
    },
    waitBeforeRetry: { events.append("wait") }
  )
  #expect(result == .preservedEnabled)
  #expect(events.isEmpty)
}

@Test func failedResubmissionCannotPassUsingOldEnabledFlags() {
  var state = Installation.Snapshot(
    parentFound: false, modeFound: true, parentEnabled: false, modeEnabled: true
  )
  var enableCalls = 0
  var waits = 0
  let result = Installation.reconcile(
    snapshot: { state }, register: { state = enabled; return true },
    enable: { enableCalls += 1; return false },
    waitBeforeRetry: { waits += 1 }
  )
  #expect(result == .enablementFailed)
  #expect(enableCalls == 3)
  #expect(waits == 2)
}

@Test func automaticallyDiscoveredInactiveRecordsRequireManualEnablement() {
  var enableCalls = 0
  let result = Installation.reconcile(
    snapshot: { disabled }, register: { true },
    enable: {
      enableCalls += 1
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .preservedDisabled)
  #expect(enableCalls == 0)
}

@Test(arguments: [false, true])
func inactiveModeIsPreservedRegardlessOfParentEnablement(_ parentEnabled: Bool) {
  let state = Installation.Snapshot(
    parentFound: true, modeFound: true, parentEnabled: parentEnabled, modeEnabled: false
  )
  var enableCalls = 0
  let result = Installation.reconcile(
    snapshot: { state }, register: { true },
    enable: { enableCalls += 1; return true }, waitBeforeRetry: {}
  )
  #expect(result == .preservedDisabled)
  #expect(enableCalls == 0)
}

@Test func upgradePreservesUserDisabledMode() {
  var registered = 0
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { disabled },
    register: {
      registered += 1
      return true
    },
    enable: {
      enabledCalls += 1
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .preservedDisabled)
  #expect(registered == 0)
  #expect(enabledCalls == 0)
}

@Test func partialInactiveRegistrationDoesNotSilentlyOptIn() {
  var state = Installation.Snapshot(
    parentFound: true, modeFound: false, parentEnabled: true, modeEnabled: false
  )
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { state },
    register: {
      state = disabled
      return true
    },
    enable: {
      enabledCalls += 1
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .preservedDisabled)
  #expect(enabledCalls == 0)
}

@Test func partialRegistrationFailureNeverEnablesAnOldMode() {
  var registrations = 0
  var waits = 0
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { .init(parentFound: false, modeFound: true, parentEnabled: false, modeEnabled: true) },
    register: {
      registrations += 1
      return false
    },
    enable: {
      enabledCalls += 1
      return true
    },
    waitBeforeRetry: { waits += 1 }
  )
  #expect(result == .registrationFailed)
  #expect(registrations == 3)
  #expect(waits == 2)
  #expect(enabledCalls == 0)
}

@Test func incompleteRegistrationNeverProceedsToEnable() {
  var registrations = 0
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { absent },
    register: {
      registrations += 1
      return true
    },
    enable: {
      enabledCalls += 1
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .registrationFailed)
  #expect(registrations == 3)
  #expect(enabledCalls == 0)
}

@Test func registrationRetryRetainsFreshInstallIntent() {
  var state = absent
  var registrations = 0
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { state },
    register: {
      registrations += 1
      state = disabled
      return registrations > 1
    },
    enable: {
      enabledCalls += 1
      state = enabled
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .registeredAndEnabled)
  #expect(registrations == 2)
  #expect(enabledCalls == 1)
}

@Test func enableReturnCodeAloneDoesNotEstablishEnabledState() {
  var state = absent
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { state },
    register: {
      state = disabled
      return true
    },
    enable: {
      enabledCalls += 1
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .enablementFailed)
  #expect(enabledCalls == 3)
}

@Test func delayedEnablementReadbackCanRecoverWithoutReregistering() {
  var state = absent
  var registrations = 0
  var enabledCalls = 0
  let result = Installation.reconcile(
    snapshot: { state },
    register: {
      registrations += 1
      state = disabled
      return true
    },
    enable: {
      enabledCalls += 1
      if enabledCalls == 2 { state = enabled }
      return true
    },
    waitBeforeRetry: {}
  )
  #expect(result == .registeredAndEnabled)
  #expect(registrations == 1)
  #expect(enabledCalls == 2)
}

@Test func parentMustAlsoBeEnabled() {
  let broken = Installation.Snapshot(
    parentFound: true, modeFound: true, parentEnabled: false, modeEnabled: true
  )
  let result = Installation.reconcile(
    snapshot: { broken }, register: { true }, enable: { true }, waitBeforeRetry: {}
  )
  #expect(result == .enablementFailed)
}

@Test func repeatedUpgradeNeverInvalidatesExistingRegistration() {
  var mutations = 0
  for _ in 0..<5 {
    let result = Installation.reconcile(
      snapshot: { enabled }, register: { mutations += 1; return false },
      enable: { mutations += 1; return false }, waitBeforeRetry: { mutations += 1 }
    )
    #expect(result == .preservedEnabled)
  }
  #expect(mutations == 0)
}

@Test func disabledUpgradeDoesNotRepublishOrRequestConsent() {
  var mutations = 0
  let result = Installation.reconcile(
    snapshot: { disabled }, register: { mutations += 1; return false },
    enable: { mutations += 1; return false }, waitBeforeRetry: { mutations += 1 }
  )
  #expect(result == .preservedDisabled)
  #expect(mutations == 0)
}

@Test func registeredChildWithDisabledParentOnlyRepairsEnablement() {
  var state = Installation.Snapshot(
    parentFound: true, modeFound: true, parentEnabled: false, modeEnabled: true
  )
  var events: [String] = []
  let result = Installation.reconcile(
    snapshot: { state }, register: { events.append("register"); return false },
    enable: { events.append("enable"); state = enabled; return true },
    waitBeforeRetry: { events.append("wait") }
  )
  #expect(result == .registeredAndEnabled)
  #expect(events == ["enable"])
}
