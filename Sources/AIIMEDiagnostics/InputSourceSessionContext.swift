import Darwin
import Foundation
import Security
import SystemConfiguration

/// Structural, read-only facts for an explicit registration command or the
/// standalone collector. Never query this from typing/candidate callbacks.
public struct InputSourceSessionContext: Codable, Equatable, Sendable {
    public let realUID: UInt32
    public let effectiveUID: UInt32
    public let consoleUID: UInt32?
    public let securitySessionStatus: Int32
    public let securitySessionID: UInt32?
    public let hasGraphicAccess: Bool?
    public let isRootSession: Bool?
    public let isRemoteSession: Bool?

    // A UID match is NOT proof of the same bootstrap/graphics session, consent,
    // or native menu visibility. A failed lookup stays unknown, not false.
    public var effectiveUserMatchesConsole: Bool? {
        consoleUID.map { $0 == effectiveUID }
    }

    init(realUID: UInt32, effectiveUID: UInt32, consoleUID: UInt32?,
         securitySessionStatus: Int32, sessionID: UInt32, attributes: UInt32) {
        self.realUID = realUID
        self.effectiveUID = effectiveUID
        self.consoleUID = consoleUID
        self.securitySessionStatus = securitySessionStatus
        let valid = securitySessionStatus == errSecSuccess
        securitySessionID = valid ? sessionID : nil
        hasGraphicAccess = valid ? attributes & SessionAttributeBits.sessionHasGraphicAccess.rawValue != 0 : nil
        isRootSession = valid ? attributes & SessionAttributeBits.sessionIsRoot.rawValue != 0 : nil
        isRemoteSession = valid ? attributes & SessionAttributeBits.sessionIsRemote.rawValue != 0 : nil
    }

    public static func capture() -> Self {
        var sessionID: SecuritySessionId = 0
        var attributes: SessionAttributeBits = []
        let status = SessionGetInfo(callerSecuritySession, &sessionID, &attributes)
        var consoleUID: uid_t = 0
        // Discard the returned account name; persist numeric context only.
        let consoleKnown = SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil) != nil
        return Self(realUID: getuid(), effectiveUID: geteuid(), consoleUID: consoleKnown ? consoleUID : nil,
                    securitySessionStatus: status, sessionID: sessionID, attributes: attributes.rawValue)
    }

    public var logFields: String {
        func value<T>(_ value: T?) -> String { value.map { String(describing: $0) } ?? "unknown" }
        return "real_uid=\(realUID) effective_uid=\(effectiveUID) console_uid=\(value(consoleUID)) "
            + "security_session_status=\(securitySessionStatus) security_session_id=\(value(securitySessionID)) "
            + "has_graphic_access=\(value(hasGraphicAccess)) root_session=\(value(isRootSession)) "
            + "remote_session=\(value(isRemoteSession)) effective_user_matches_console=\(value(effectiveUserMatchesConsole))"
    }
}
