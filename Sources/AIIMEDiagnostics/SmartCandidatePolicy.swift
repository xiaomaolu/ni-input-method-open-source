import Foundation

public enum SmartMarketKind: String, Equatable, Sendable {
    case usEquity
    case cryptocurrency

    public var title: String {
        switch self {
        case .usEquity: "美股"
        case .cryptocurrency: "数字货币"
        }
    }
}

public struct SmartMarketInstrument: Equatable, Sendable {
    public let symbol: String
    public let localizedName: String
    public let kind: SmartMarketKind
    public let providerIdentifier: String?

    public init(
        symbol: String,
        localizedName: String,
        kind: SmartMarketKind,
        providerIdentifier: String? = nil
    ) {
        self.symbol = symbol
        self.localizedName = localizedName
        self.kind = kind
        self.providerIdentifier = providerIdentifier
    }
}

public enum SmartCandidateAction: Equatable, Sendable {
    case currentLocation
    case market(SmartMarketInstrument)
}

/// Detects explicit smart-action triggers without sending composition text to
/// a network service. Keeping this recognizer deterministic makes it safe to
/// run for every keystroke on the input-method hot path.
public enum SmartCandidateRecognizer {
    private static let marketInstruments: [String: SmartMarketInstrument] = [
        "AAPL": .init(
            symbol: "AAPL",
            localizedName: "苹果",
            kind: .usEquity
        ),
        "AMD": .init(
            symbol: "AMD",
            localizedName: "超威半导体",
            kind: .usEquity
        ),
        "AMZN": .init(
            symbol: "AMZN",
            localizedName: "亚马逊",
            kind: .usEquity
        ),
        "COIN": .init(
            symbol: "COIN",
            localizedName: "Coinbase",
            kind: .usEquity
        ),
        "GOOG": .init(
            symbol: "GOOG",
            localizedName: "谷歌",
            kind: .usEquity
        ),
        "GOOGL": .init(
            symbol: "GOOGL",
            localizedName: "谷歌",
            kind: .usEquity
        ),
        "META": .init(
            symbol: "META",
            localizedName: "Meta",
            kind: .usEquity
        ),
        "MSFT": .init(
            symbol: "MSFT",
            localizedName: "微软",
            kind: .usEquity
        ),
        "NVDA": .init(
            symbol: "NVDA",
            localizedName: "英伟达",
            kind: .usEquity
        ),
        "PLTR": .init(
            symbol: "PLTR",
            localizedName: "Palantir",
            kind: .usEquity
        ),
        "TSLA": .init(
            symbol: "TSLA",
            localizedName: "特斯拉",
            kind: .usEquity
        ),
        "BNB": .init(
            symbol: "BNB",
            localizedName: "BNB",
            kind: .cryptocurrency,
            providerIdentifier: "binancecoin"
        ),
        "BTC": .init(
            symbol: "BTC",
            localizedName: "比特币",
            kind: .cryptocurrency,
            providerIdentifier: "bitcoin"
        ),
        "DOGE": .init(
            symbol: "DOGE",
            localizedName: "狗狗币",
            kind: .cryptocurrency,
            providerIdentifier: "dogecoin"
        ),
        "ETH": .init(
            symbol: "ETH",
            localizedName: "以太坊",
            kind: .cryptocurrency,
            providerIdentifier: "ethereum"
        ),
        "SOL": .init(
            symbol: "SOL",
            localizedName: "Solana",
            kind: .cryptocurrency,
            providerIdentifier: "solana"
        ),
        "XRP": .init(
            symbol: "XRP",
            localizedName: "XRP",
            kind: .cryptocurrency,
            providerIdentifier: "ripple"
        ),
    ]

    public static func action(
        preedit: String,
        rawInput: String?
    ) -> SmartCandidateAction? {
        let normalizedPinyin = preedit.lowercased().filter {
            $0.isASCII && $0.isLetter
        }
        if ["dizhi", "dangqiandizhi", "weizhi", "dangqianweizhi"]
            .contains(normalizedPinyin)
        {
            return .currentLocation
        }

        let marketToken = (rawInput?.isEmpty == false ? rawInput! : preedit)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
        guard
            marketToken.count >= 3,
            marketToken.count <= 5,
            marketToken.allSatisfy({ $0.isASCII && $0.isLetter }),
            let instrument = marketInstruments[marketToken]
        else {
            return nil
        }
        return .market(instrument)
    }
}

public enum SmartCandidatePlacementPolicy {
    public static let preferredPosition = 3

    /// Keep the smart action in slot 3 whenever at least two normal candidates
    /// exist. AI may occupy slot 2, but its presence never changes this rule.
    public static func insertionIndex(
        candidateCount: Int,
        hasAICandidate _: Bool
    ) -> Int {
        let preferredZeroBasedIndex = preferredPosition - 1
        return min(max(preferredZeroBasedIndex, 0), max(candidateCount, 0))
    }
}
