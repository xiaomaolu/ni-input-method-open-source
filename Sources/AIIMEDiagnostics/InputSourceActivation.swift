/// One-shot input-source selection policy. Selecting a source is not equivalent
/// to removing and re-adding it in System Settings: selecting an already-selected
/// source has no effect under the TIS contract. A successful API return and even
/// a verified current source do not prove native menu identity or visibility.
/// Selection changes the user's active input source, so
/// it is performed only when the source is already enabled (never overriding an
/// intentional opt-out) and only once (guarded by a persistent marker). All
/// side effects are injected so regression tests never select a source or touch
/// the developer Mac.
public enum InputSourceActivation {
  public enum Decision: String, Sendable, Equatable {
    /// Select the primary input mode once and record the marker.
    case selectAndRecord = "select_and_record"
    /// A previous run already selected once; leave the active source alone.
    case skipAlreadyRecorded = "skip_already_recorded"
    /// The source is not enabled (missing or a user opt-out); never select.
    case skipSourceNotEnabled = "skip_source_not_enabled"
  }

  /// Decide whether the automatic login helper should perform its one-shot
  /// select. `sourceEnabled` must reflect both the parent input method and the
  /// primary mode being enabled; `alreadyRecorded` is the persistent marker.
  public static func decide(
    sourceEnabled: Bool,
    alreadyRecorded: Bool
  ) -> Decision {
    guard sourceEnabled else { return .skipSourceNotEnabled }
    if alreadyRecorded { return .skipAlreadyRecorded }
    return .selectAndRecord
  }

  /// Outcome of actually performing the one-shot activation, kept separate from
  /// the decision so the select and marker side effects stay testable.
  public enum Result: String, Sendable, Equatable {
    case selected = "selected_and_recorded"
    case selectFailed = "select_failed"
    case selectionUnconfirmed = "selection_unconfirmed"
    case skippedAlreadyRecorded = "skipped_already_recorded"
    case skippedSourceNotEnabled = "skipped_source_not_enabled"
  }

  /// Run the one-shot activation. `select` must return whether the select call
  /// succeeded; `verifySelection` must read back enablement and the current
  /// source. Record only after both succeed. This marker prevents repeated
  /// automatic switching; it is never a native-menu acceptance result.
  public static func activate(
    sourceEnabled: Bool,
    alreadyRecorded: Bool,
    select: () -> Bool,
    verifySelection: () -> Bool,
    recordMarker: () -> Void
  ) -> Result {
    switch decide(sourceEnabled: sourceEnabled, alreadyRecorded: alreadyRecorded) {
    case .skipSourceNotEnabled:
      return .skippedSourceNotEnabled
    case .skipAlreadyRecorded:
      return .skippedAlreadyRecorded
    case .selectAndRecord:
      guard select() else { return .selectFailed }
      guard verifySelection() else { return .selectionUnconfirmed }
      recordMarker()
      return .selected
    }
  }
}
