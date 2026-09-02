import AIIMEAI
import Combine
import Foundation

@MainActor
final class AIServiceProfilesStore: ObservableObject {
    @Published private(set) var profiles: [AIServiceProfile]
    @Published private(set) var activeProfileID: UUID

    init() {
        let loadedProfiles = AIIMEPreferences.aiServiceProfiles
        profiles = loadedProfiles
        let requestedID = AIIMEPreferences.activeAIServiceProfileID
        activeProfileID = loadedProfiles.contains(where: {
            $0.id == requestedID
        }) ? requestedID : loadedProfiles[0].id
    }

    var activeProfile: AIServiceProfile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    func select(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileID = id
        persist()
    }

    func updateActive<Value>(
        _ keyPath: WritableKeyPath<AIServiceProfile, Value>,
        to value: Value
    ) {
        guard let index = activeIndex else { return }
        profiles[index][keyPath: keyPath] = value
        persist()
    }

    func applyProvider(_ provider: AIServiceProvider) {
        guard let index = activeIndex else { return }
        let oldProvider = profiles[index].provider
        guard oldProvider != provider else { return }
        profiles[index].provider = provider

        if provider != .custom {
            profiles[index].endpoint = provider.suggestedEndpoint
            if !provider.suggestedModel.isEmpty {
                profiles[index].model = provider.suggestedModel
            } else if oldProvider.suggestedModel == profiles[index].model {
                profiles[index].model = ""
            }
        }
        persist()
    }

    @discardableResult
    func add(_ provider: AIServiceProvider) -> UUID {
        let profile = AIServiceProfile.preset(
            provider,
            name: uniqueName(provider.suggestedProfileName)
        )
        profiles.append(profile)
        activeProfileID = profile.id
        persist()
        return profile.id
    }

    @discardableResult
    func duplicateActive() -> (sourceID: UUID, newID: UUID) {
        let source = activeProfile
        let duplicate = source.duplicated(
            name: uniqueName("\(source.name) 副本")
        )
        profiles.append(duplicate)
        activeProfileID = duplicate.id
        persist()
        return (source.id, duplicate.id)
    }

    @discardableResult
    func deleteActive() -> UUID? {
        guard profiles.count > 1, let index = activeIndex else { return nil }
        let removedID = profiles[index].id
        profiles.remove(at: index)
        activeProfileID = profiles[min(index, profiles.count - 1)].id
        persist()
        return removedID
    }

    private var activeIndex: Int? {
        profiles.firstIndex(where: { $0.id == activeProfileID })
    }

    private func persist() {
        AIIMEPreferences.saveAIServiceProfiles(
            profiles,
            activeProfileID: activeProfileID
        )
    }

    private func uniqueName(_ requestedName: String) -> String {
        let base = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = base.isEmpty ? "AI 服务" : base
        let existingNames = Set(profiles.map { $0.name.lowercased() })
        guard !existingNames.contains(resolvedBase.lowercased()) else {
            for suffix in 2...999 {
                let candidate = "\(resolvedBase) \(suffix)"
                if !existingNames.contains(candidate.lowercased()) {
                    return candidate
                }
            }
            return "\(resolvedBase) \(UUID().uuidString.prefix(4))"
        }
        return resolvedBase
    }
}
