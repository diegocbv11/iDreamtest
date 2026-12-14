import Foundation

@main
struct AppLanguageTests {
    static func main() throws {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            checks += 1
        }

        let suiteName = "com.henge.tests.language.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("Could not create isolated preferences")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        expect(AppLanguage.read(from: defaults) == .en, "New installs use English")
        defaults.set("unsupported-language", forKey: AppLanguage.storageKey)
        expect(AppLanguage.read(from: defaults) == .en, "Unknown preferences fall back to English")
        defaults.set(42, forKey: AppLanguage.storageKey)
        expect(AppLanguage.read(from: defaults) == .en, "Invalid preferences do not crash")
        for language in AppLanguage.allCases {
            language.save(to: defaults)
            expect(AppLanguage.read(from: defaults) == language, "The language choice persists")
            expect(defaults.string(forKey: AppLanguage.storageKey) == language.rawValue,
                   "Storage uses stable language identifiers")
        }
        expect(AppLanguage.ptBR.locale.identifier == "pt-BR", "Portuguese locale is explicit")
        expect(AppLanguage.en.locale.identifier == "en", "English locale is explicit")
        expect(L10n.text("nonlocalized technical ID", language: .en) == "nonlocalized technical ID",
               "Unknown keys retain their original value")
        expect(L10n.format("literal 100%% %@", arguments: ["value"], language: .en)
               == "literal 100% value", "Fallback formatting preserves escaped percent signs")
        expect(L10n.format("%2$@ / %1$@", arguments: ["first", "second"], language: .en)
               == "second / first", "Translators can reorder placeholders")
        expect(L10n.format("%.2f", arguments: [1.25], language: .en) == "1.25",
               "Formatting uses the selected locale")

        guard CommandLine.arguments.count == 2,
              let bundle = Bundle(path: CommandLine.arguments[1]) else {
            fatalError("Pass the compiled localization bundle as the only argument")
        }
        for language in AppLanguage.allCases {
            expect(bundle.path(forResource: language.rawValue, ofType: "lproj") != nil,
                   "Both language resources are compiled")
        }
        for (key, value) in [("App language", "Idioma do app"), ("Enable JIT", "Ativar JIT"),
                             ("Best Performance", "Melhor desempenho"), ("Settings", "Ajustes")] {
            expect(L10n.text(key, language: .ptBR, bundle: bundle) == value, "Portuguese catalog")
            expect(L10n.text(key, language: .en, bundle: bundle) == key, "Switch back to English")
        }
        expect(L10n.format("Unable to open: %@", arguments: ["abc.app"], language: .ptBR, bundle: bundle)
               == "Não foi possível abrir: abc.app", "Keep dynamic details intact")
        print("App language: \(checks) checks passed")
    }
}
