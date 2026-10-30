import Foundation
import Testing
@testable import Prompter

struct SettingsStoreTests {
    private func makeStore() -> (SettingsStore, UserDefaults, String) {
        let suite = "prompter.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("could not create UserDefaults suite \(suite)")
            return (SettingsStore(), .standard, suite)
        }
        return (SettingsStore(defaults: defaults), defaults, suite)
    }

    @Test func returnsDefaultsWhenNothingSaved() throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(try store.load() == AppSettings())
    }

    @Test func roundTripsEveryField() throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = AppSettings()
        settings.scrollSpeed = 77.5
        settings.fontSize = 50
        settings.lineSpacing = 12
        settings.textOpacity = 0.7
        settings.backgroundDim = 0.2
        settings.textAreaHeight = 0.5
        settings.showGuide = false
        settings.mirrorText = true
        settings.resolution = .uhd4K
        settings.frameRate = .fps24
        settings.mirrorPreview = false
        settings.selectedScriptID = UUID()
        try store.save(settings)
        #expect(try store.load() == settings)
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        // An older build saved only a few keys.
        defaults.set(Data(#"{"scrollSpeed": 90, "mirrorText": true}"#.utf8), forKey: SettingsStore.defaultKey)
        let loaded = try store.load()
        #expect(loaded.scrollSpeed == 90)
        #expect(loaded.mirrorText)
        #expect(loaded.fontSize == AppSettings().fontSize)
        #expect(loaded.resolution == AppSettings().resolution)
        #expect(loaded.version == AppSettings.currentVersion)
    }

    @Test func unknownEnumValueIsAnError() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"resolution": "8K"}"#.utf8), forKey: SettingsStore.defaultKey)
        #expect(throws: SettingsError.self) { try store.load() }
    }

    @Test func corruptDataIsAnError() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: SettingsStore.defaultKey)
        #expect(throws: SettingsError.self) { try store.load() }
    }
}
