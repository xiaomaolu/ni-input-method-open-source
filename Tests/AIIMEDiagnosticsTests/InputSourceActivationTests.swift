import Testing

@testable import AIIMEDiagnostics

private typealias Activation = InputSourceActivation

@Test func enabledAndNotYetRecordedSelectsOnce() {
  #expect(
    Activation.decide(sourceEnabled: true, alreadyRecorded: false) == .selectAndRecord
  )
}

@Test func alreadyRecordedNeverSelectsAgain() {
  #expect(
    Activation.decide(sourceEnabled: true, alreadyRecorded: true) == .skipAlreadyRecorded
  )
}

@Test(arguments: [false, true])
func disabledSourceIsNeverSelected(_ alreadyRecorded: Bool) {
  #expect(
    Activation.decide(sourceEnabled: false, alreadyRecorded: alreadyRecorded)
      == .skipSourceNotEnabled
  )
}

@Test func activationSelectsAndRecordsWhenEligible() {
  var selects = 0
  var records = 0
  let result = Activation.activate(
    sourceEnabled: true,
    alreadyRecorded: false,
    select: {
      selects += 1
      return true
    },
    verifySelection: { true },
    recordMarker: { records += 1 }
  )
  #expect(result == .selected)
  #expect(selects == 1)
  #expect(records == 1)
}

@Test func activationDoesNotRecordWhenSelectFails() {
  var records = 0
  let result = Activation.activate(
    sourceEnabled: true,
    alreadyRecorded: false,
    select: { false },
    verifySelection: { true },
    recordMarker: { records += 1 }
  )
  #expect(result == .selectFailed)
  #expect(records == 0)
}

@Test func activationNeverSelectsADisabledSource() {
  var selects = 0
  var records = 0
  let result = Activation.activate(
    sourceEnabled: false,
    alreadyRecorded: false,
    select: {
      selects += 1
      return true
    },
    verifySelection: { true },
    recordMarker: { records += 1 }
  )
  #expect(result == .skippedSourceNotEnabled)
  #expect(selects == 0)
  #expect(records == 0)
}

@Test func activationIsIdempotentAfterRecording() {
  var selects = 0
  let result = Activation.activate(
    sourceEnabled: true,
    alreadyRecorded: true,
    select: {
      selects += 1
      return true
    },
    verifySelection: { true },
    recordMarker: {}
  )
  #expect(result == .skippedAlreadyRecorded)
  #expect(selects == 0)
}

// An accepted API request may leave WeType (or another source) selected.
// Do not permanently suppress the next attempt in that case.
@Test func acceptedRequestWithWrongCurrentSourceDoesNotRecordSuccess() {
  var records = 0
  let result = Activation.activate(
    sourceEnabled: true,
    alreadyRecorded: false,
    select: { true },
    verifySelection: { false },
    recordMarker: { records += 1 }
  )
  #expect(result == .selectionUnconfirmed)
  #expect(records == 0)
}

@Test func failedRequestDoesNotVerifyOrRecord() {
  var verifies = 0
  var records = 0
  let result = Activation.activate(
    sourceEnabled: true,
    alreadyRecorded: false,
    select: { false },
    verifySelection: { verifies += 1; return true },
    recordMarker: { records += 1 }
  )
  #expect(result == .selectFailed)
  #expect(verifies == 0)
  #expect(records == 0)
}
