import AIIMEDiagnostics
import SwiftUI

struct SmartFeaturesSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.smartLocationCandidateEnabled)
    private var locationCandidateEnabled = true
    @AppStorage(AIIMEPreferences.Key.smartAddressFormat)
    private var addressFormat = SmartAddressFormat.full.rawValue
    @AppStorage(AIIMEPreferences.Key.smartMarketCandidateEnabled)
    private var marketCandidateEnabled = true
    @AppStorage(AIIMEPreferences.Key.smartLiveQuotesEnabled)
    private var liveQuotesEnabled = false
    @AppStorage(AIIMEPreferences.Key.smartStockQuoteProxyEndpoint)
    private var stockQuoteProxyEndpoint = ""

    @State private var locationTestService: CurrentLocationAddressService?
    @State private var locationTestMessage = ""
    @State private var isTestingLocation = false
    @State private var twelveDataAPIKey = ""
    @State private var marketKeyMessage = ""
    @State private var didLoadMarketKey = false
    @State private var isTestingMarketKey = false
    @State private var marketTestTask: Task<Void, Never>?

    var body: some View {
        SettingsPage(
            title: "智能识别",
            subtitle: "在第 3 位候选中提供地址与行情。"
        ) {
            Form {
                Section("当前位置") {
                    Toggle(isOn: $locationCandidateEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("识别“地址 / 当前位置”")
                            Text("输入 dizhi、dangqianweizhi 等明确关键词时显示定位动作。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("输入格式", selection: $addressFormat) {
                        ForEach(SmartAddressFormat.allCases) { format in
                            Text(format.title).tag(format.rawValue)
                        }
                    }
                    Button {
                        testCurrentLocation()
                    } label: {
                        if isTestingLocation {
                            HStack(spacing: 7) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在定位…")
                            }
                        } else {
                            Label("授权并测试当前位置", systemImage: "location")
                        }
                    }
                    .disabled(isTestingLocation)
                    if !locationTestMessage.isEmpty {
                        Text(locationTestMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    SettingsHelp("定位与隐私") {
                        Text("只有点选候选或测试按钮时才请求定位；坐标不写入日志、词库或发送给 AI。结果仅在内存中缓存 5 分钟。")
                    }
                }

                Section("股票与数字货币") {
                    Toggle(isOn: $marketCandidateEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("识别证券代码")
                            Text("例如 NVDA、AAPL、BTC、ETH；名称识别完全在本机完成。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("联网补充价格和涨跌幅", isOn: $liveQuotesEnabled)
                        .disabled(!marketCandidateEnabled)
                    SecureField(
                        "Twelve Data API Key（仅存本机钥匙串）",
                        text: $twelveDataAPIKey
                    )
                    .textFieldStyle(.roundedBorder)
                    .disabled(!marketCandidateEnabled || !liveQuotesEnabled)
                    HStack {
                        Button("保存到钥匙串") {
                            saveMarketAPIKey()
                        }
                        Button {
                            testMarketAPIKey()
                        } label: {
                            if isTestingMarketKey {
                                HStack(spacing: 7) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("正在测试…")
                                }
                            } else {
                                Text("测试 NVDA 行情")
                            }
                        }
                        .disabled(
                            twelveDataAPIKey.trimmingCharacters(
                                in: .whitespacesAndNewlines
                            ).isEmpty || isTestingMarketKey
                        )
                    }
                    if !marketKeyMessage.isEmpty {
                        Text(marketKeyMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    DisclosureGroup("高级：自建行情代理") {
                        TextField(
                            "美股行情代理地址（HTTPS）",
                            text: $stockQuoteProxyEndpoint,
                            prompt: Text("例如 https://example.com/quote")
                        )
                        .textFieldStyle(.roundedBorder)
                        Text("填写代理后优先使用代理；响应需包含 price、currency、changePercent、timestamp、delayed。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(!marketCandidateEnabled || !liveQuotesEnabled)
                    SettingsHelp("行情来源与说明") {
                        Text("数字货币使用 CoinGecko，美股使用你自己的 Twelve Data Key。Key 只保存在本机钥匙串。")
                        Text("点选仍输入证券代码；价格显示更新时间或‘延迟’，仅供参考。")
                    }
                }

                Section("候选顺序") {
                    LabeledContent("第 1 位", value: "本地算法与个人词库")
                    LabeledContent("第 2 位", value: "AI 候选（启用且有结果时）")
                    LabeledContent("第 3 位", value: "智能识别动作")
                    SettingsHelp("排序说明") {
                        Text("AI 无有效结果时，第 2 位保留普通候选；候选不足 3 个时，智能动作自然前移。")
                    }
                }
            }
            .formStyle(.grouped)
        }
        .task {
            loadMarketAPIKeyIfNeeded()
        }
        .onDisappear {
            marketTestTask?.cancel()
        }
    }

    private func testCurrentLocation() {
        isTestingLocation = true
        locationTestMessage = ""
        let service = CurrentLocationAddressService()
        locationTestService = service
        service.requestAddress(
            format: SmartAddressFormat(rawValue: addressFormat) ?? .full
        ) { result in
            isTestingLocation = false
            locationTestService = nil
            switch result {
            case let .success(address):
                locationTestMessage = "定位成功：\(address)"
            case let .failure(error):
                locationTestMessage = error.localizedDescription
            }
        }
    }

    private func loadMarketAPIKeyIfNeeded() {
        guard !didLoadMarketKey else { return }
        didLoadMarketKey = true
        do {
            twelveDataAPIKey = try AIIMEKeychain.readTwelveDataAPIKey()
        } catch {
            marketKeyMessage = error.localizedDescription
        }
    }

    private func saveMarketAPIKey() {
        do {
            try AIIMEKeychain.saveTwelveDataAPIKey(twelveDataAPIKey)
            marketKeyMessage = twelveDataAPIKey.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty
                ? "已从钥匙串移除 Twelve Data API Key"
                : "已安全保存到 macOS 钥匙串"
        } catch {
            marketKeyMessage = error.localizedDescription
        }
    }

    private func testMarketAPIKey() {
        marketTestTask?.cancel()
        isTestingMarketKey = true
        marketKeyMessage = ""
        let apiKey = twelveDataAPIKey
        marketTestTask = Task { @MainActor in
            do {
                let quote = try await MarketQuoteService().quote(
                    for: SmartMarketInstrument(
                        symbol: "NVDA",
                        localizedName: "英伟达",
                        kind: .usEquity
                    ),
                    stockProxyEndpoint: "",
                    twelveDataAPIKey: apiKey
                )
                guard !Task.isCancelled else { return }
                try AIIMEKeychain.saveTwelveDataAPIKey(apiKey)
                marketKeyMessage = "连接成功：NVDA · \(quote.compactDescription)"
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                marketKeyMessage = error.localizedDescription
            }
            isTestingMarketKey = false
        }
    }
}
