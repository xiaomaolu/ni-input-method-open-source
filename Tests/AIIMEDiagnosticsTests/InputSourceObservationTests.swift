import Foundation
import OSLog
import Security
import Testing
@testable import AIIMEDiagnostics

@Test func captureOptionsRequireExplicitBoundedInstallationWindow() {
    #expect(InputSourceCaptureOptions(arguments: [])?.duration == 15)
    #expect(InputSourceCaptureOptions(arguments: ["0"])?.duration == 0)
    #expect(InputSourceCaptureOptions(arguments: ["60"])?.duration == 60)
    #expect(InputSourceCaptureOptions(arguments: ["--installation"])?.duration == 300)
    #expect(InputSourceCaptureOptions(arguments: ["--installation"])?.observesInstallation == true)
    #expect(InputSourceCaptureOptions(arguments: ["60"])?.observesInstallation == false)
    for arguments in [["300"], ["61"], ["-1"], ["001"], [""], ["６０"], ["--installation", "0"], ["--install"], ["1", "2"]] {
        #expect(InputSourceCaptureOptions(arguments: arguments) == nil)
    }
}

@Test func sessionContextDistinguishesUIDFromGraphicsSession() {
    let context = InputSourceSessionContext(realUID: 501, effectiveUID: 501, consoleUID: 501,
                                           securitySessionStatus: 0, sessionID: 42, attributes: 0)
    #expect(context.effectiveUserMatchesConsole == true)
    #expect(context.hasGraphicAccess == false)
    #expect(context.securitySessionID == 42)
    // Matching user IDs must not be promoted into a menu-ready verdict.
    #expect(!context.logFields.contains("menu_visible=true"))
    #expect(!context.logFields.contains("authorized=true"))
}

@Test func sessionContextKeepsUnavailableFieldsUnknown() {
    let context = InputSourceSessionContext(realUID: 501, effectiveUID: 0, consoleUID: nil,
                                           securitySessionStatus: -60502, sessionID: 42, attributes: UInt32.max)
    #expect(context.securitySessionID == nil)
    #expect(context.hasGraphicAccess == nil)
    #expect(context.isRootSession == nil)
    #expect(context.isRemoteSession == nil)
    #expect(context.effectiveUserMatchesConsole == nil)
    #expect(context.logFields.contains("security_session_id=unknown"))
    #expect(context.logFields.contains("has_graphic_access=unknown"))
}

@Test func sessionContextPreservesRootRemoteAndDifferentUsers() throws {
    let attributes: SessionAttributeBits = [.sessionIsRoot, .sessionIsRemote]
    let context = InputSourceSessionContext(realUID: 501, effectiveUID: 0, consoleUID: 501,
                                           securitySessionStatus: 0, sessionID: 9, attributes: attributes.rawValue)
    #expect(context.effectiveUserMatchesConsole == false)
    #expect(context.isRootSession == true)
    #expect(context.isRemoteSession == true)
    let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(context)) as? [String: Any])
    #expect(Set(object.keys) == Set(["realUID", "effectiveUID", "consoleUID", "securitySessionStatus",
                                  "securitySessionID", "hasGraphicAccess", "isRootSession", "isRemoteSession"]))
}

@Test func sessionContextReadOnlyUnifiedLogSmoke() {
    let context = InputSourceSessionContext.capture()
    #expect(context.realUID == getuid())
    #expect(context.effectiveUID == geteuid())
    let logger = Logger(subsystem: "com.bluuemp.inputmethod.aiime", category: "InputSourceRegistration")
    logger.notice("diagnostic=true event=session_context_smoke \(context.logFields, privacy: .public)")
}

@Test @MainActor func observationTimelineOrdersEventsAndMarksGlobalScope() throws {
    var now: TimeInterval = 10
    var lines = [String]()
    let timeline = InputSourceObservationTimeline(uptime: { now }, emit: { lines.append($0) })
    timeline.record(.initial) { ["installed": [], "enabled_list": []] }
    now += 0.125
    timeline.record(.enabledNotification) { ["installed": [], "enabled_list": []] }
    timeline.record(.final) { [:] }
    let records = try lines.map { try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
    #expect(records.map { $0["sequence"] as? Int } == [0, 1, 2])
    #expect(records[1]["elapsed_ms"] as? Int == 125)
    #expect(records[1]["event_scope"] as? String == "global_notification_not_necessarily_ni")
    #expect(records[1]["scope"] as? String == "tis_only_not_menu_validation")
    #expect((records[1]["time"] as? String)?.contains(".") == true)
    #expect(timeline.finished)
}

@Test @MainActor func observationTimelineReservesFinalAndStopsExpensiveSnapshots() throws {
    var lines = [String]()
    var snapshotCalls = 0
    let timeline = InputSourceObservationTimeline(limit: 4, emit: { lines.append($0) })
    for _ in 0..<100 {
        timeline.record(.selectedNotification) { snapshotCalls += 1; return [:] }
    }
    timeline.record(.final) { snapshotCalls += 1; return [:] }
    timeline.record(.poll) { snapshotCalls += 1; return [:] }
    timeline.record(.final) { snapshotCalls += 1; return [:] }
    #expect(lines.count == 4)
    #expect(snapshotCalls == 4)
    #expect(timeline.droppedEvents == 97)
    let finalLine = try #require(lines.last)
    let final = try #require(JSONSerialization.jsonObject(with: Data(finalLine.utf8)) as? [String: Any])
    #expect(final["event"] as? String == "final")
    #expect(final["dropped_events"] as? Int == 97)
}

@Test @MainActor func observationTimelineBoundsCallerLimitAndProtectsMetadata() throws {
    var lines = [String]()
    let timeline = InputSourceObservationTimeline(limit: Int.max, emit: { lines.append($0) })
    for _ in 0..<300 {
        timeline.record(.poll) { ["event": "fake-success", "scope": "menu_verified", "sequence": -1] }
    }
    timeline.record(.final) { [:] }
    #expect(timeline.count == 240)
    let firstLine = try #require(lines.first)
    let first = try #require(JSONSerialization.jsonObject(with: Data(firstLine.utf8)) as? [String: Any])
    #expect(first["event"] as? String == "poll")
    #expect(first["scope"] as? String == "tis_only_not_menu_validation")
    #expect(first["sequence"] as? Int == 0)
}
