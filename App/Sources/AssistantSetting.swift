import Foundation
import TabKit

/// Who answers the player's questions.
enum AssistantProvider: String, CaseIterable {
    case openAI
    case thisMac

    var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .thisMac: "This Mac"
        }
    }
}

/// Settings › AI, remembered for all songs (S9.5). The key itself goes to the key store and never
/// into the preferences.
@MainActor
final class AssistantSetting {
    static let shared = AssistantSetting(defaults: AppSettings.store, keys: AppSettings.keys)

    /// Posted (object: the setting) when it changes.
    static let didChange = Notification.Name("AssistantSettingDidChange")
    /// Posted for prices alone: they are no reason to read the key again.
    static let pricesDidChange = Notification.Name("AssistantPricesDidChange")

    private let defaults: UserDefaults
    private let keys: any KeyStore

    init(defaults: UserDefaults, keys: any KeyStore) {
        self.defaults = defaults
        self.keys = keys
    }

    /// nil until the player has chosen.
    var provider: AssistantProvider? {
        get {
            defaults.string(forKey: "assistantProvider").flatMap(AssistantProvider.init(rawValue:))
        }
        set {
            guard newValue != provider else { return }
            defaults.set(newValue?.rawValue, forKey: "assistantProvider")
            tell()
        }
    }

    /// Of the server on this Mac.
    var address: String {
        get { defaults.string(forKey: "assistantAddress") ?? LocalAddress.lmStudio.text }
        set {
            guard newValue != address else { return }
            defaults.set(newValue, forKey: "assistantAddress")
            tell()
        }
    }

    // MARK: Models

    /// As listed at the last check.
    func models(for provider: AssistantProvider) -> [AssistantModel] {
        (defaults.stringArray(forKey: "assistantModels-\(provider.rawValue)") ?? [])
            .map(AssistantModel.init(id:))
    }

    func model(for provider: AssistantProvider) -> AssistantModel? {
        defaults.string(forKey: "assistantModel-\(provider.rawValue)")
            .map(AssistantModel.init(id:))
    }

    func choose(_ model: AssistantModel, for provider: AssistantProvider) {
        guard model != self.model(for: provider) else { return }
        defaults.set(model.id, forKey: "assistantModel-\(provider.rawValue)")
        tell()
    }

    /// The model chosen before stays, if it is still there.
    func setModels(_ models: [AssistantModel], for provider: AssistantProvider) {
        let chosen =
            model(for: provider).flatMap { models.contains($0) ? $0 : nil }
            ?? AssistantModel.preferred(in: models)
        defaults.set(models.map(\.id), forKey: "assistantModels-\(provider.rawValue)")
        defaults.set(chosen?.id, forKey: "assistantModel-\(provider.rawValue)")
        tell()
    }

    // MARK: Prices

    enum PriceField: String, CaseIterable {
        case sent, sentAgain, received

        fileprivate var place: KeyPath<AssistantPrice, Double> {
            switch self {
            case .sent: \.sent
            case .sentAgain: \.sentAgain
            case .received: \.received
            }
        }
    }

    /// Only what the player corrected, so that new built-in prices count for the rest.
    private var corrections: [String: [String: Double]] {
        get { defaults.dictionary(forKey: "assistantPrices") as? [String: [String: Double]] ?? [:] }
        set {
            guard newValue != corrections else { return }
            defaults.set(newValue.isEmpty ? nil : newValue, forKey: "assistantPrices")
            NotificationCenter.default.post(name: Self.pricesDidChange, object: self)
        }
    }

    /// In dollars for a million tokens; nil when it isn't known.
    func price(_ field: PriceField, of model: AssistantModel) -> Double? {
        corrections[model.id]?[field.rawValue]
            ?? AssistantPrice.builtIn(for: model)?[keyPath: field.place]
    }

    /// Only when all three are known.
    func price(of model: AssistantModel) -> AssistantPrice? {
        guard let sent = price(.sent, of: model), let again = price(.sentAgain, of: model),
            let received = price(.received, of: model)
        else { return nil }
        return AssistantPrice(sent: sent, sentAgain: again, received: received)
    }

    /// nil, or the price that is built in, takes the correction back.
    func setPrice(_ dollars: Double?, _ field: PriceField, of model: AssistantModel) {
        let builtIn = AssistantPrice.builtIn(for: model)?[keyPath: field.place]
        var all = corrections
        all[model.id, default: [:]][field.rawValue] = dollars == builtIn ? nil : dollars
        if all[model.id]?.isEmpty == true { all[model.id] = nil }
        corrections = all
    }

    func hasChangedPrice(_ model: AssistantModel) -> Bool { corrections[model.id] != nil }

    func hasChangedPrice(_ field: PriceField, of model: AssistantModel) -> Bool {
        corrections[model.id]?[field.rawValue] != nil
    }

    var hasChangedPrices: Bool { !corrections.isEmpty }

    func useBuiltInPrices() { corrections = [:] }

    /// "0.10", "0,10" or "$0.10"; nil for anything else.
    nonisolated static func dollars(from text: String) -> Double? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("$") { digits.removeFirst() }
        digits = digits.replacingOccurrences(of: ",", with: ".")
        guard digits.contains(where: { $0 != "." }),
            digits.allSatisfy({ "0123456789.".contains($0) }),
            let dollars = Double(digits), dollars < 10_000
        else { return nil }
        return dollars
    }

    /// "0.10", "0.125".
    nonisolated static func text(dollars: Double) -> String {
        dollars.formatted(
            .number.precision(.fractionLength(2...4)).grouping(.never)
                .locale(Locale(identifier: "en_GB")))
    }

    // MARK: The key

    var hasKey: Bool { keys.hasKey }

    /// For the question being sent.
    func key() async throws -> String { try await keys.read() }

    func saveKey(_ key: String) throws {
        try keys.save(key)
        tell()
    }

    /// Its models go with it.
    func removeKey() throws {
        try keys.remove()
        setModels([], for: .openAI)
    }

    private func tell() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
