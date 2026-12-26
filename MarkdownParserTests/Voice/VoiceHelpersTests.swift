import Foundation
import Testing

@testable import LamoMLX

struct VoiceHelpersTests {
    @Test func selectorPrefersInstalledLFM3OverAnotherReadyModel() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: true,
            installed: [.qwen35TwoB4Bit, .eightBit, .fourBit])
        #expect(chosen?.id == ModelVariant.fourBit.id)
    }

    @Test func selectorKeepsCurrentLFM3WhenReady() {
        let chosen = VoiceModelSelector.select(
            current: .eightBit,
            currentIsReady: true,
            installed: [.fourBit, .eightBit])
        #expect(chosen?.id == ModelVariant.eightBit.id)
    }

    @Test func selectorFallsBackToReadyModelWithoutLFM3() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: true,
            installed: [.qwen35TwoB4Bit])
        #expect(chosen?.id == ModelVariant.qwen35TwoB4Bit.id)
    }

    @Test func selectorReturnsNilWhenNothingCanAnswer() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: false,
            installed: [.miniCPM5OneB4Bit])
        #expect(chosen == nil)
    }

    @Test func selectorKeepsTheSystemModelWhenChosen() {
        // It starts at once, so it does not have to be loaded already.
        #expect(
            VoiceModelSelector.select(
                current: .system, currentIsReady: false, installed: [.fourBit, .system])
                == .system)
        // Not offered for this call: it does not speak the language.
        #expect(
            VoiceModelSelector.select(
                current: .system, currentIsReady: false, installed: [.fourBit]) == .fourBit)
    }

    @Test func selectorTurnsToTheSystemModelLast() {
        #expect(
            VoiceModelSelector.select(
                current: .qwen35TwoB4Bit, currentIsReady: true,
                installed: [.qwen35TwoB4Bit, .system]) == .qwen35TwoB4Bit)
        #expect(
            VoiceModelSelector.select(
                current: .qwen35TwoB4Bit, currentIsReady: false,
                installed: [.qwen35TwoB4Bit, .system]) == .system)
    }

    @Test func speechTextStripsMarkdownAndLinks() {
        let raw = """
            **Ответ:** смотрите [сайт](https://example.com).
            - Первый пункт
            ```
            let x = 1
            ```
            """
        let cleaned = VoiceSpeechText.clean(raw)
        #expect(cleaned.contains("Ответ:"))
        #expect(cleaned.contains("сайт"))
        #expect(!cleaned.contains("https://"))
        #expect(!cleaned.contains("**"))
        #expect(!cleaned.contains("- "))
        #expect(!cleaned.contains("```"))
        #expect(!cleaned.contains("\n"))
    }

    @Test func voiceHistoryKeepsRecentCompleteExchanges() {
        var exchanges: [(user: String, assistant: String)] = []
        for index in 0..<3 {
            exchanges.append((user: "вопрос \(index)", assistant: "ответ \(index)"))
        }
        exchanges.append((user: "без ответа", assistant: ""))
        let history = VoicePrompt.history(from: exchanges)
        #expect(history.count == 6)
        #expect(history.first?.text == "вопрос 0")
        #expect(history.last?.text == "ответ 2")
        #expect(!history.contains { $0.text == "без ответа" })
    }

    @Test func oldExchangesAreDroppedSeveralAtATime() {
        var start = 0
        var starts: [Int] = []
        for count in 0...20 {
            start = VoicePrompt.historyStart(from: start, count: count)
            starts.append(start)
            #expect(VoicePrompt.historyExchanges.contains(count - start) || start == 0)
        }
        // The beginning of the prompt changes rarely: it stays in the cache.
        #expect(Set(starts).count == 3)
    }

    @Test func voicePreferencesSurviveARestart() {
        let defaults = UserDefaults.scratch()
        #expect(VoiceSettingsStore.load(defaults: defaults) == VoicePreferences())
        var preferences = VoicePreferences()
        preferences.language = VoiceSettingsStore.language(for: "de")
        preferences.persona = .m3
        preferences.speed = 1.25
        preferences.patience = .patient
        preferences.interruptsByVoice = false
        preferences.savesCalls = false
        VoiceSettingsStore.save(preferences, defaults: defaults)
        #expect(VoiceSettingsStore.load(defaults: defaults) == preferences)

        defaults.set(9.0, forKey: VoiceSettingsStore.speedKey)
        defaults.set("X9", forKey: VoiceSettingsStore.personaKey)
        let repaired = VoiceSettingsStore.load(defaults: defaults)
        #expect(repaired.speed == VoicePreferences.speedRange.upperBound)
        #expect(repaired.persona == .standard)
    }

    @Test func everyVoiceHasItsOwnFileAndName() {
        let personas = VoicePersona.allCases
        #expect(Set(personas.map(\.style.fileName)).count == personas.count)
        #expect(Set(personas.map(\.title)).count == personas.count)
    }

    @Test func voiceInstructionsStayStableAndAskForShortSpeech() {
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let first = VoicePrompt.instructions(now: fixed)
        let second = VoicePrompt.instructions(now: fixed)
        #expect(first == second)
        #expect(first.contains("voice call"))
        #expect(first.contains("Current date:"))
        #expect(VoicePrompt.maxTokens <= 256)
    }

    @Test func voiceInstructionsNameTheSelectedLanguage() {
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let russian = VoicePrompt.instructions(
            language: VoiceLanguage(code: "ru"), now: fixed)
        #expect(russian.contains("- Answer only in Russian (ru)."))
        #expect(!russian.contains("user's language"))
        #expect(russian.contains("Current date:"))

        let english = VoicePrompt.instructions(
            language: VoiceLanguage(code: "en"), now: fixed)
        #expect(english.contains("- Answer only in English (en)."))

        let automatic = VoicePrompt.instructions(now: fixed)
        #expect(automatic.contains("- Answer in the user's language."))
    }

    @Test func voiceLanguageStoreKeepsOnlySupportedCodes() {
        let suite = "voiceLanguageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(VoiceSettingsStore.languageCode(defaults: defaults) == nil)
        VoiceSettingsStore.setLanguageCode("ru", defaults: defaults)
        #expect(VoiceSettingsStore.languageCode(defaults: defaults) == "ru")
        VoiceSettingsStore.setLanguageCode("xx", defaults: defaults)
        #expect(VoiceSettingsStore.languageCode(defaults: defaults) == nil)
        VoiceSettingsStore.setLanguageCode("en", defaults: defaults)
        VoiceSettingsStore.setLanguageCode(nil, defaults: defaults)
        #expect(VoiceSettingsStore.languageCode(defaults: defaults) == nil)
    }

    @Test func voiceLanguageCatalogCoversSupertonicLanguages() {
        #expect(VoiceLanguage.all.count == 31)
        #expect(Set(VoiceLanguage.all.map(\.code)).count == 31)
        #expect(VoiceLanguage.all.first?.code == "ru")
        #expect(VoiceSettingsStore.language(for: "ru")?.englishName == "Russian")
        #expect(VoiceSettingsStore.language(for: "en")?.englishName == "English")
        #expect(VoiceSettingsStore.language(for: "xx") == nil)
        #expect(VoiceSettingsStore.selectionTitle(for: nil).isEmpty == false)
    }

    @Test func voiceLanguageTagsMapToSupertonicCodes() {
        #expect(VoiceSpeaker.supertonicLanguage(for: "ru-RU") == "ru")
        #expect(VoiceSpeaker.supertonicLanguage(for: "en_US") == "en")
        #expect(VoiceSpeaker.supertonicLanguage(for: "uk") == "uk")
        #expect(VoiceSpeaker.supertonicLanguage(for: "xx-YY") == "na")
        #expect(VoiceTTSAssets.vectorVariant == "ane-int6")
    }

    @Test func voiceLanguageTagsMapToNemotronPromptTags() {
        let expected = [
            "ru": "ru-RU", "en": "en-US", "id": "id-ID", "pt": "pt-BR",
            "uk": "uk-UA", "vi": "vi-VN",
        ]
        for (code, tag) in expected {
            #expect(VoiceRecognizer.promptTag(for: code) == tag)
        }
        for language in VoiceLanguage.all {
            #expect(VoiceRecognizer.promptTag(for: language.code) != nil)
        }
        #expect(VoiceRecognizer.promptTag(for: "xx") == nil)
        #expect(VoiceRecognizer.promptTag(for: "RU") == "ru-RU")
        #expect(VoiceRecognizer.resolvedLanguageTag(for: nil, systemLanguage: "ru") == "ru-RU")
        #expect(VoiceRecognizer.resolvedLanguageTag(for: nil, systemLanguage: "zh") == "en-US")
        #expect(VoiceRecognizer.resolvedLanguageTag(for: "de", systemLanguage: "ru") == "de-DE")
    }

    @Test func voiceModelsKeepSeparateFoldersUnderTheVoiceRoot() {
        let models = VoiceModel.allCases
        #expect(models.count == 2)
        #expect(Set(models.map(\.id)).count == models.count)
        #expect(Set(models.map(\.directory)).count == models.count)
        #expect(VoiceASRAssets.modelsRoot == VoiceTTSAssets.modelsRoot)
        for model in models {
            #expect(!model.title.isEmpty)
            #expect(!model.role.isEmpty)
            #expect(!model.explanation.isEmpty)
            #expect(!model.publisher.isEmpty)
            #expect(model.approximateBytes > 100_000_000)
            #expect(model.directory.path.hasPrefix(VoiceASRAssets.modelsRoot.path + "/"))
            #expect(model.directory.path != VoiceASRAssets.modelsRoot.path)
            #expect(model.hfURL.host == "huggingface.co")
            #expect(model.hfURL.path.contains(model.repositoryID))
        }
        #expect(VoiceModel.speechRecognition.repositoryID == VoiceASRAssets.repositoryID)
        #expect(VoiceModel.synthesis.repositoryID == VoiceTTSAssets.repositoryID)
        #expect(Set(models.map(\.publisher)).count == models.count)
    }

    @Test func onlyTheNeededPartOfSpeechRecognitionIsDownloaded() {
        let tier = "multilingual/2240ms/"
        let skipped = [
            "decoder.mlmodelc", "decoder.mlmodelc/weights/weight.bin", "joint.mlmodelc",
            "encoder.mlmodelc/model.mil", "decoder_joint.mlpackage",
        ]
        let kept = [
            "decoder_joint.mlmodelc", "decoder_joint.mlmodelc/weights/weight.bin",
            "preprocessor.mlmodelc/model.mil", "metadata.json", "tokenizer.json",
        ]
        for path in skipped { #expect(VoiceASRAssets.skips(tier + path), "\(path)") }
        for path in kept { #expect(!VoiceASRAssets.skips(tier + path), "\(path)") }
    }

    @Test func onlyTheNeededPartOfTheVoiceIsDownloaded() {
        let needed = VoiceTTSAssets.neededFiles
        #expect(!needed.contains(VoiceTTSAssets.longBuild))
        // The folder on the way to a needed bundle, the bundle and its files.
        let kept = [
            "VectorEstimatorVariants",
            "VectorEstimatorVariants/VectorEstimator_v2_L128_int6.mlmodelc",
            "VectorEstimatorVariants/VectorEstimator_v2_L256_int6.mlmodelc/weights/weight.bin",
            "Vocoder.mlmodelc/model.mil", "tts.json",
        ]
        let skipped = [
            VoiceTTSAssets.longBuild, VoiceTTSAssets.longBuild + "/model.mil",
            "VectorEstimator_v2.mlmodelc", "VectorEstimatorVariants/VectorEstimator_v2_int4.mlmodelc",
            "Vocoder.mlmodelc.zip", "voice_styles", "README.md",
        ]
        for path in kept { #expect(VoiceAssetFiles.contains(path, in: needed), "\(path)") }
        for path in skipped { #expect(!VoiceAssetFiles.contains(path, in: needed), "\(path)") }
    }

    @Test func aHalfDownloadedModelIsNotComplete() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        let bundle = root.appendingPathComponent("A.mlmodelc")
        try manager.createDirectory(
            at: bundle.appendingPathComponent("weights"), withIntermediateDirectories: true)
        for file in ["model.mil", "coremldata.bin"] {
            try Data([1]).write(to: bundle.appendingPathComponent(file))
        }
        #expect(!VoiceAssetFiles.isComplete(["A.mlmodelc"], in: root))
        try Data([1]).write(to: bundle.appendingPathComponent("weights/weight.bin"))
        #expect(VoiceAssetFiles.isComplete(["A.mlmodelc"], in: root))
        #expect(!VoiceAssetFiles.isComplete(["A.mlmodelc", "tts.json"], in: root))
    }

    /// The package downloads everything again when the folder is missing; the
    /// files an earlier version put there are freed.
    @Test func theLongBuildLeavesAnEmptyFolder() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent(VoiceTTSAssets.longBuild)
        for _ in 0..<2 {
            try VoiceTTSAssets.leaveOutLongBuild(in: root)
            #expect(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
            try Data([1]).write(to: folder.appendingPathComponent("model.mil"))
        }
    }

    @Test func voiceInstructionsAddToolRuleOnlyWhenToolsEnabled() {
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let withTools = VoicePrompt.instructions(now: fixed, toolsEnabled: true)
        let withoutTools = VoicePrompt.instructions(now: fixed, toolsEnabled: false)
        #expect(withTools.contains("available tools"))
        #expect(withTools.contains("web search"))
        #expect(!withoutTools.contains("available tools"))
        #expect(withTools.contains("Current date:"))
        #expect(withoutTools.contains("Current date:"))
    }
}
