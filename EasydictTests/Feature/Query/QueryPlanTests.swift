//
//  QueryPlanTests.swift
//  EasydictTests
//
//  Copyright © 2026 izual. All rights reserved.
//

import Defaults
@testable import Easydict
import Foundation
import Testing

@MainActor
@Suite("Query service selection", .serialized, .tags(.unit))
struct QueryPlanTests {
    @Test("The combined result keeps its slot and does not trigger a second translation")
    func reuse() {
        let session = QuerySession(windowType: .none, services: [AppleService(), GoogleService()])
        let rows = session.results.rows
        for row in rows {
            let plan = QueryPlan(rows: rows, reusing: row.service)
            #expect(plan.first === rows[0])
            #expect(plan.reused === row)
            #expect(plan.requests.count == 1 && plan.requests.first !== row)
        }
    }

    @Test("A dictionary opened before the final OCR source runs once without replacing the automatic result")
    func manualExpansion() throws {
        let key = "IntelligentQueryMode-window\(QueryWindowType.none.rawValue)"
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key)
        defaults.set(true, forKey: key)
        defer { defaults.set(saved, forKey: key) }
        let model = QueryModel()
        model.inputText = "Das ist ein vollständiger Satz."
        model.userSourceLanguage = .german
        let services: [QueryService] = [AppleDictionary(), AppleService()]
        let rows = services.map { service in
            service.windowType = .none
            service.queryModel = model
            return ResultRowState(service: service, onlyService: false)
        }
        let manual = rows[0]
        let combined = rows[1]
        try #require(!manual.service.enabledAutoQuery && combined.service.enabledAutoQuery)
        manual.toggle()
        let plan = QueryPlan(rows: rows, reusing: combined.service)
        #expect(plan.first === combined)
        #expect(plan.requests.count == 1 && plan.requests.first === manual)
        manual.toggle()
        #expect(QueryPlan(rows: rows, reusing: combined.service).requests.isEmpty)
    }

    @Test("Changing inputText does not carry over a previous word's manual language override")
    func manualLanguageOverrideDoesNotLeakToNextQuery() {
        let model = QueryModel()
        let config = MyConfiguration.shared
        let previous = config.replaceNewlineWithSpace
        defer { config.replaceNewlineWithSpace = previous }
        config.replaceNewlineWithSpace = true
        model.inputText = "bonjour\nParis"
        #expect(model.queryText != model.inputText)
        model.rememberSourceLanguage(.french)
        model.detectedLanguage = .french
        #expect(!model.needDetectLanguage)

        model.inputText = "你好"
        #expect(model.queryText == "你好")
        #expect(model.needDetectLanguage)

        model.inputText = "bonjour\nParis"
        #expect(model.detectedLanguage == .french)
        #expect(!model.needDetectLanguage)
    }

    @Test("App links cannot start a query through manual service actions")
    func rejectAppLinks() throws {
        let session = QuerySession(windowType: .none, services: [AppleService()])
        let row = try #require(session.results.rows.first)
        session.edit("  EasyDictD://unknown?text=test  ")
        #expect(!session.model.canQueryText)
        #expect(!session.results.prepareExpansion(row))
        session.results.start(row)
        #expect(!row.result.isLoading)
        session.edit("https://example.com")
        #expect(session.model.canQueryText)
    }

    @Test("Conversion follows the requested target when another window changes languages")
    func conversionTarget() throws {
        let session = QuerySession(windowType: .none, services: [AppleService()])
        let row = try #require(session.results.rows.first)
        for target in [TranslationLanguage.traditionalChinese, .simplifiedChinese] {
            session.model.userTargetLanguage = target == .traditionalChinese ? .simplifiedChinese : .traditionalChinese
            row.result.from = .english
            row.result.to = target
            row.result.translatedResults = ["电话"]
            session.results.receive(row, error: nil, text: "phone", record: false, growth: .batch)
            #expect(row.result.translatedText == (target == .traditionalChinese ? "電話" : "电话"))
        }
    }

    @Test("An earlier window cannot replace the translation of a newer language pair")
    func historyIdentity() throws {
        let saved = Defaults[.queryHistory]
        defer { Defaults[.queryHistory] = saved }
        let manager = QueryRecordManager.shared
        let old = try #require(manager.addRecord(
            queryText: "Hello", fromLanguage: .english, toLanguage: .simplifiedChinese, to: .history
        ))
        let latest = try #require(manager.addRecord(
            queryText: "Hello", fromLanguage: .english, toLanguage: .japanese, to: .history
        ))
        let result = QueryResult()
        result.queryText = "Hello"
        result.from = .english
        result.to = .japanese
        result.translatedResults = ["こんにちは"]
        manager.updateTranslatedResult(result, for: latest, in: .history)
        result.translatedResults = ["stale"]
        manager.updateTranslatedResult(result, for: old, in: .history)
        result.to = .simplifiedChinese
        result.translatedResults = ["你好"]
        manager.updateTranslatedResult(result, for: latest, in: .history)
        let records = Defaults[.queryHistory].filter { $0.queryText == "Hello" }
        #expect(records.count == 1)
        #expect(records.first?.translatedResult == "こんにちは")
    }

    @Test("Single-word lookups skip default AI services while keeping Always On services enabled")
    func skipAIAutoQueryForSingleWord() {
        let savedDisableAI = Defaults[.disableAIAutoQueryForSingleWord]
        let openAI = OpenAIService()
        let ollama = OllamaService()
        let deepSeek = DeepSeekService()
        let apple = AppleService()

        let savedOpenAIStatus = Defaults[openAI.serviceUsageStatusKey]
        let savedOllamaStatus = Defaults[ollama.serviceUsageStatusKey]
        let savedDeepSeekStatus = Defaults[deepSeek.serviceUsageStatusKey]
        let savedServiceInfos = [openAI, ollama, deepSeek, apple].map { service in
            (service, LocalStorage.shared().serviceInfo(
                withType: service.serviceType(),
                serviceId: service.uuid,
                windowType: .none
            ))
        }
        defer {
            Defaults[.disableAIAutoQueryForSingleWord] = savedDisableAI
            Defaults[openAI.serviceUsageStatusKey] = savedOpenAIStatus
            Defaults[ollama.serviceUsageStatusKey] = savedOllamaStatus
            Defaults[deepSeek.serviceUsageStatusKey] = savedDeepSeekStatus
            for (service, savedInfo) in savedServiceInfos {
                if let savedInfo {
                    LocalStorage.shared().setServiceInfo(savedInfo, windowType: .none)
                } else {
                    LocalStorage.shared().setEnabledQuery(
                        true,
                        serviceType: service.serviceType(),
                        serviceId: service.uuid,
                        windowType: .none
                    )
                }
            }
        }

        Defaults[openAI.serviceUsageStatusKey] = .default
        Defaults[ollama.serviceUsageStatusKey] = .alwaysOn
        Defaults[deepSeek.serviceUsageStatusKey] = .alwaysOff

        let model = QueryModel()
        let rows = [openAI, ollama, deepSeek, apple].map { service in
            service.windowType = .none
            service.queryModel = model
            service.enabledQuery = true
            return ResultRowState(service: service, onlyService: false)
        }

        Defaults[.disableAIAutoQueryForSingleWord] = true

        for (text, language) in [("apple", TranslationLanguage.english), ("苹果", .simplifiedChinese)] {
            model.inputText = text
            model.userSourceLanguage = language
            let plan = QueryPlan(rows: rows, reusing: nil)
            #expect(plan.first === rows[1])
            #expect(!plan.requests.contains { $0.service === openAI })
            #expect(!plan.requests.contains { $0.service === deepSeek })
            #expect(plan.requests.contains { $0.service === ollama })
            #expect(plan.requests.contains { $0.service === apple })
        }

        // First slot falls through to AppleService when Ollama is not ahead of it.
        let orderedRows = [rows[0], rows[3]]
        model.inputText = "apple"
        model.userSourceLanguage = .english
        let fallbackPlan = QueryPlan(rows: orderedRows, reusing: nil)
        #expect(fallbackPlan.first === rows[3])
        #expect(fallbackPlan.requests.count == 1 && fallbackPlan.requests.first === rows[3])

        // Multi-word and longer Chinese inputs still auto-query default AI services.
        for (text, language) in [("hello world", TranslationLanguage.english), ("今天天气不错", .simplifiedChinese)] {
            model.inputText = text
            model.userSourceLanguage = language
            let plan = QueryPlan(rows: rows, reusing: nil)
            #expect(plan.requests.contains { $0.service === openAI })
            #expect(!plan.requests.contains { $0.service === deepSeek })
            #expect(plan.requests.contains { $0.service === ollama })
            #expect(plan.requests.contains { $0.service === apple })
        }

        // Disabling the toggle restores default single-word AI auto-query behavior.
        Defaults[.disableAIAutoQueryForSingleWord] = false
        model.inputText = "apple"
        model.userSourceLanguage = .english
        let restoredPlan = QueryPlan(rows: rows, reusing: nil)
        #expect(restoredPlan.first === rows[0])
        #expect(restoredPlan.requests.contains { $0.service === openAI })
    }

    @Test("Folding a single-word-skipped AI row preserves persisted query enablement")
    func foldingSkippedAIRowPreservesEnabledQuery() throws {
        let savedDisableAI = Defaults[.disableAIAutoQueryForSingleWord]
        let openAI = OpenAIService()
        let savedStatus = Defaults[openAI.serviceUsageStatusKey]
        let savedInfo = LocalStorage.shared().serviceInfo(
            withType: openAI.serviceType(),
            serviceId: openAI.uuid,
            windowType: .none
        )
        defer {
            Defaults[.disableAIAutoQueryForSingleWord] = savedDisableAI
            Defaults[openAI.serviceUsageStatusKey] = savedStatus
            if let savedInfo {
                LocalStorage.shared().setServiceInfo(savedInfo, windowType: .none)
            } else {
                LocalStorage.shared().setEnabledQuery(
                    true,
                    serviceType: openAI.serviceType(),
                    serviceId: openAI.uuid,
                    windowType: .none
                )
            }
        }

        Defaults[.disableAIAutoQueryForSingleWord] = true
        Defaults[openAI.serviceUsageStatusKey] = .default
        openAI.windowType = .none
        openAI.enabledQuery = true

        let session = QuerySession(windowType: .none, services: [openAI, AppleService()])
        let row = try #require(session.results.rows.first { $0.service === openAI })

        session.model.inputText = "apple"
        session.model.userSourceLanguage = .english
        #expect(!openAI.enabledAutoQuery)
        row.isExpanded = true
        row.toggle()
        #expect(!row.isExpanded)
        #expect(openAI.enabledQuery)

        session.model.inputText = "hello world"
        session.model.userSourceLanguage = .english
        #expect(openAI.enabledAutoQuery)
        row.isExpanded = true
        row.toggle()
        #expect(!row.isExpanded)
        #expect(!openAI.enabledQuery)
    }

    @Test("Context stays attached for single words while skipping default AI auto-query and enriches prompts")
    func singleWordContextSkipsAutoQueryAndInjectsPrompt() {
        let savedDisableAI = Defaults[.disableAIAutoQueryForSingleWord]
        let savedEnableContext = Defaults[.enableTranslationContext]
        let openAI = OpenAIService()
        let savedStatus = Defaults[openAI.serviceUsageStatusKey]
        let savedCustomPrompt = openAI.enableCustomPrompt
        let savedUserPrompt = openAI.userPrompt
        let savedSystemPrompt = openAI.systemPrompt
        let savedInfo = LocalStorage.shared().serviceInfo(
            withType: openAI.serviceType(),
            serviceId: openAI.uuid,
            windowType: .none
        )
        defer {
            Defaults[.disableAIAutoQueryForSingleWord] = savedDisableAI
            Defaults[.enableTranslationContext] = savedEnableContext
            Defaults[openAI.serviceUsageStatusKey] = savedStatus
            openAI.enableCustomPrompt = savedCustomPrompt
            openAI.userPrompt = savedUserPrompt
            openAI.systemPrompt = savedSystemPrompt
            if let savedInfo {
                LocalStorage.shared().setServiceInfo(savedInfo, windowType: .none)
            } else {
                LocalStorage.shared().setEnabledQuery(
                    true,
                    serviceType: openAI.serviceType(),
                    serviceId: openAI.uuid,
                    windowType: .none
                )
            }
        }

        Defaults[.disableAIAutoQueryForSingleWord] = true
        Defaults[.enableTranslationContext] = true
        Defaults[openAI.serviceUsageStatusKey] = .default
        openAI.enableCustomPrompt = false
        openAI.windowType = .none
        openAI.enabledQuery = true

        let model = QueryModel()
        model.inputText = "yield"
        model.userSourceLanguage = .english
        model.userTargetLanguage = .simplifiedChinese
        model.queryContext = "The generator will yield values one at a time."
        openAI.queryModel = model

        let apple = AppleService()
        apple.windowType = .none
        apple.queryModel = model
        apple.enabledQuery = true

        let rows = [openAI, apple].map { ResultRowState(service: $0, onlyService: false) }
        let plan = QueryPlan(rows: rows, reusing: nil)
        #expect(!plan.requests.contains { $0.service === openAI })
        #expect(plan.first === rows[1])
        #expect(model.queryContext == "The generator will yield values one at a time.")

        let translationParam = ChatQueryParam(
            text: "yield",
            sourceLanguage: .english,
            targetLanguage: .simplifiedChinese,
            queryType: .translation,
            enableSystemPrompt: true
        )
        let contextualMessages = openAI.chatMessageDicts(translationParam)
        #expect(contextualMessages.first?.content.contains("Never translate or repeat the surrounding context") == true)
        #expect(contextualMessages.last?.content.contains("Target text:") == true)
        #expect(contextualMessages.last?.content.contains("Surrounding context") == true)
        #expect(contextualMessages.last?.content.contains("generator will yield values") == true)

        let dictParam = ChatQueryParam(
            text: "yield",
            sourceLanguage: .english,
            targetLanguage: .simplifiedChinese,
            queryType: .dictionary,
            enableSystemPrompt: true
        )
        let dictMessages = openAI.chatMessageDicts(dictParam)
        #expect(dictMessages.last?.content.contains("Surrounding context where this word appears") == true)

        openAI.enableCustomPrompt = true
        openAI.systemPrompt = ""
        openAI.userPrompt = "Word=${{queryText}} Context=${{queryContext}}"
        let customMessages = openAI.chatMessageDicts(translationParam)
        #expect(customMessages.last?.content == "Word=yield Context=The generator will yield values one at a time.")

        openAI.enableCustomPrompt = false
        model.queryContext = ""
        let plainMessages = openAI.chatMessageDicts(translationParam)
        #expect(plainMessages.first?.content == StreamService.translationSystemPrompt)
        #expect(plainMessages.last?.content.contains("Surrounding context") == false)
    }

    @Test("QuerySession preserves context on rerun and clears it on clear or reverse")
    func sessionContextLifecycle() {
        let config = MyConfiguration.shared
        let savedFrom = config.fromLanguage
        let savedTo = config.toLanguage
        defer {
            config.fromLanguage = savedFrom
            config.toLanguage = savedTo
        }
        let session = QuerySession(windowType: .none, services: [])
        session.model.userSourceLanguage = .english
        session.model.userTargetLanguage = .simplifiedChinese
        session.start("yield", action: .autoSelectQuery, context: "The generator will yield values.")
        #expect(session.model.queryContext == "The generator will yield values.")

        session.start("yield", action: .autoSelectQuery)
        #expect(session.model.queryContext == "The generator will yield values.")

        session.updateContext("   ")
        #expect(session.model.queryContext.isEmpty)

        session.setContext("Some surrounding context.")
        #expect(session.model.queryContext == "Some surrounding context.")
        session.reverse()
        #expect(session.model.queryContext.isEmpty)

        session.setContext("Another context.")
        session.clear()
        #expect(session.model.queryContext.isEmpty)
    }
}
