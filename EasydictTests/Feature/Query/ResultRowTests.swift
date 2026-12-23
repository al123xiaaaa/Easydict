//
//  ResultRowTests.swift
//  EasydictTests
//
//  Copyright © 2026 izual. All rights reserved.
//

import AppKit
import Defaults
@testable import Easydict
import Testing

// MARK: - ResultRowTests

@MainActor
@Suite("Query result lifetime", .tags(.unit))
struct ResultRowTests {
    // MARK: Internal

    @Test("Queued stream callbacks consume completion once per request and reset")
    func streamCompletion() {
        let row = ResultRowState(service: OpenAIService(), onlyService: true)
        row.beginRequest()
        row.result.isStreamFinished = false
        #expect(!row.consumeCompletion())
        row.result.isStreamFinished = true
        #expect(row.consumeCompletion())
        #expect(!row.consumeCompletion())
        row.beginRequest()
        row.result.isStreamFinished = true
        #expect(row.consumeCompletion())
        row.service.resetServiceResult()
        row.synchronize()
        row.result.isStreamFinished = true
        #expect(row.consumeCompletion())
    }

    @Test("Expand state waits for visible content and empty stream chunks keep loading")
    func expandStateAndEmptyStreamLoading() {
        let service = OpenAIService()
        service.hideThinkTagContent = true
        let session = QuerySession(windowType: .fixed, services: [service])
        let row = session.results.rows[0]
        row.beginRequest()
        row.result.isLoading = true
        row.result.isStreamFinished = false
        #expect(row.isExpanded && !row.showsContent)

        session.results.receive(row, error: nil, text: "hello", record: false, growth: .incremental)
        #expect(row.result.isLoading && !row.showsContent)

        for prefix in [" \n", "<think>one", "<think>one</think>"] {
            service.updateResultText(prefix, queryType: .translation, error: nil) { _ in }
            session.results.receive(row, error: nil, text: "hello", record: false, growth: .incremental)
            #expect(row.result.isLoading && !row.showsContent)
        }

        service.updateResultText("<think>one</think>你好", queryType: .translation, error: nil) { _ in }
        session.results.receive(row, error: nil, text: "hello", record: false, growth: .incremental)
        #expect(!row.result.isLoading && row.showsContent)

        row.toggle()
        #expect(!row.showsContent)
    }

    @Test("Folding the row during an incremental translation preserves selection and the next chunk")
    func collapseDuringTranslation() throws {
        let service = AppleService()
        let row = ResultRowState(service: service, onlyService: true)
        let cell = ResultCardView(frame: NSRect(x: 0, y: 0, width: 504, height: 300))
        row.result.translatedResults = ["A long translation.\n译文内容应保持原样。"]
        row.isExpanded = true
        cell.display(row)
        let body = try #require(cell.subviews.compactMap { $0 as? ResultContentView }.first)
        let text = try #require(body.subviews.compactMap { $0 as? NSTextView }.first { !$0.isHidden })
        let selection = NSRange(location: 2, length: 4)
        text.setSelectedRange(selection)
        row.toggle()
        cell.display(row)
        row.toggle()
        cell.display(row)
        #expect(text.selectedRange() == selection && text.superview === body)
        row.result.translatedResults = ["Updated output."]
        cell.display(row)
        #expect(text.string == "Updated output.")
    }

    @Test("Reopening a pending row keeps the same request but cancels a superseded one before the first chunk")
    func expandWhileLoading() throws {
        let session = QuerySession(windowType: .fixed, services: [AppleService()])
        let row = try #require(session.results.rows.first)
        let model = session.model
        let identifier = row.service.serviceTypeWithUniqueIdentifier()
        model.inputText = "Original"
        row.result.queryText = model.queryText
        row.result.isLoading = true
        var stopped = false
        model.setStop({ stopped = true }, serviceType: identifier)
        #expect(!session.results.prepareExpansion(row))
        #expect(!stopped && row.result.isLoading)
        model.inputText = "Replacement"
        #expect(session.results.prepareExpansion(row))
        #expect(stopped && row.isExpanded && !row.result.isLoading)
    }

    @Test("An old WebKit navigation cannot deliver dictionary text to a replacement query", .timeLimit(.minutes(1)))
    func replacingDictionaryEntry() async throws {
        let service = MDictService()
        let row = ResultRowState(service: service, onlyService: true)
        defer { row.discardDocument() }
        try render("Obsolete definition", in: row)
        service.resetServiceResult()
        try render("Replacement definition", in: row)
        await waitForText(in: row)
        #expect(row.result.copiedText?.trim() == "Replacement definition")
        #expect(row.documentHeight > 0 && !row.awaitingDictionary)
    }

    @Test("A dictionary measured while folded is ready for reverse translation on reopening", .timeLimit(.minutes(1)))
    func foldWhileMeasuringDictionary() async throws {
        let row = ResultRowState(service: MDictService(), onlyService: true)
        defer { row.discardDocument() }
        let model = row.result.queryModel
        model.inputText = "good"
        row.result.queryText = model.queryText
        row.result.isLoading = true
        try render("pleasant, enjoyable", in: row)
        row.toggle()
        await waitForText(in: row)
        #expect(!row.isExpanded && !row.result.isLoading)
        row.toggle()
        model.userSourceLanguage = .auto
        model.userTargetLanguage = .auto
        let reverse = try #require(ReverseTranslation(model: model, result: row.result, streaming: false))
        #expect(reverse.input?.trim() == "pleasant, enjoyable")
    }

    // MARK: Private

    private func render(_ text: String, in row: ResultRowState) throws {
        let path = try #require(Bundle.main.url(forResource: "MDictEntryScript", withExtension: "js"))
        let script = try String(contentsOf: path, encoding: .utf8)
        row.synchronize()
        row.isExpanded = true
        row.result.htmlString = "<html><head><script>\(script)</script></head><body>\(text)</body></html>"
        _ = row.dictionaryView(width: 384)
    }

    private func waitForText(in row: ResultRowState) async {
        let (changes, updates) = AsyncStream<()>.makeStream(bufferingPolicy: .bufferingNewest(1))
        row.onChange = { updates.yield(()) }
        defer { updates.finish() }
        for await _ in changes {
            if row.result.copiedText != nil || row.dictionaryFailed { break }
        }
    }
}

// MARK: - AnkiConnectIntegrationTests

@MainActor
@Suite("Anki Connect integration", .tags(.unit))
struct AnkiConnectIntegrationTests {
    @Test("Context template trims whitespace, escapes HTML, and preserves newlines")
    func contextTemplateRendering() {
        let result = QueryResult()
        result.queryText = "flush"
        result.queryModel.inputText = "flush"
        result.queryModel.queryContext = "  Always <flush> the buffer.\nLine 2  "
        result.translatedResults = ["刷新"]

        let values = AnkiTemplateRenderer.fieldValues(from: result)
        #expect(values[.context] == "Always <flush> the buffer.\nLine 2")

        let rendered = AnkiTemplateRenderer.renderedFields(
            from: result,
            mappings: [
                AnkiFieldMapping(ankiField: "Context", easydictField: .context),
            ]
        )
        #expect(rendered["Context"] == "Always &lt;flush&gt; the buffer.<br>Line 2")

        let emptyResult = QueryResult()
        emptyResult.queryText = "flush"
        #expect(AnkiTemplateRenderer.fieldValues(from: emptyResult)[.context] == "")
    }

    @Test("PrimaryMeaning and Detail adapt cleanly across dictionary, AI, and Apple Dictionary results")
    func primaryMeaningAndDetailByServiceType() {
        let youdaoResult = QueryResult()
        youdaoResult.serviceTypeWithUniqueIdentifier = ServiceType.youdao.rawValue
        youdaoResult.queryText = "flush"
        youdaoResult.translatedResults = ["冲洗；刷新"]
        youdaoResult.dictionaryEntry = DictionaryEntry(
            phonetics: [WordPhonetic(word: "flush", language: .english, value: "flʌʃ", name: "US")],
            parts: [WordPart(part: "v.", means: ["刷新缓冲区", "冲洗"])],
            exchanges: [WordExchange(name: "Past", words: ["flushed"])],
            etymology: "From Old French flussier.",
            synonyms: [WordPart(part: "v.", means: ["rinse"])]
        )
        let youdaoRendered = AnkiTemplateRenderer.renderedFields(
            from: youdaoResult,
            mappings: [
                AnkiFieldMapping(ankiField: "Meaning", easydictField: .primaryMeaning),
                AnkiFieldMapping(ankiField: "Detail", easydictField: .detail),
            ]
        )
        #expect(youdaoRendered["Meaning"] == "v. 刷新缓冲区<br>v. 冲洗")
        #expect(youdaoRendered["Detail"]?.contains("Past: flushed") == true)
        #expect(youdaoRendered["Detail"]?.contains("From Old French flussier.") == true)
        #expect(youdaoRendered["Detail"]?.contains("rinse") == true)
        #expect(youdaoRendered["Detail"]?.contains("刷新缓冲区") == false)

        let aiResult = QueryResult()
        aiResult.serviceTypeWithUniqueIdentifier = ServiceType.openAI.rawValue
        aiResult.queryText = "idempotent"
        aiResult.translatedResults = ["意译：\n  幂等的\n\n核心词汇：\n  idempotent /ˌaɪdɪmˈpoʊtənt/"]
        let aiRendered = AnkiTemplateRenderer.renderedFields(
            from: aiResult,
            mappings: [
                AnkiFieldMapping(ankiField: "Meaning", easydictField: .primaryMeaning),
                AnkiFieldMapping(ankiField: "Detail", easydictField: .detail),
            ]
        )
        #expect(aiRendered["Meaning"] == "意译：<br>  幂等的<br><br>核心词汇：<br>  idempotent /ˌaɪdɪmˈpoʊtənt/")
        #expect(aiRendered["Detail"] == "")

        let appleResult = QueryResult()
        appleResult.serviceTypeWithUniqueIdentifier = ServiceType.appleDictionary.rawValue
        appleResult.queryText = "flush"
        appleResult.htmlString = "<div class=\"entry\"><span>flush</span></div>"
        let appleRendered = AnkiTemplateRenderer.renderedFields(
            from: appleResult,
            mappings: [
                AnkiFieldMapping(ankiField: "Meaning", easydictField: .primaryMeaning),
                AnkiFieldMapping(ankiField: "Detail", easydictField: .detail),
            ]
        )
        #expect(appleRendered["Meaning"] == "<div class=\"entry\"><span>flush</span></div>")
        #expect(appleRendered["Detail"] == "")
    }

    @Test("Anki button appears for completed AI, translation, and dictionary results only when enabled")
    func resultPresentationHasAnki() {
        let original = Defaults[.enableAnkiConnect]
        defer { Defaults[.enableAnkiConnect] = original }

        Defaults[.enableAnkiConnect] = false
        let aiRow = ResultRowState(service: OpenAIService(), onlyService: true)
        aiRow.result.queryText = "hello"
        aiRow.result.translatedResults = ["你好"]
        aiRow.result.isStreamFinished = true
        #expect(!ResultPresentation(aiRow).hasAnki)

        Defaults[.enableAnkiConnect] = true
        aiRow.result.isStreamFinished = false
        #expect(!ResultPresentation(aiRow).hasAnki)

        aiRow.result.isStreamFinished = true
        #expect(ResultPresentation(aiRow).hasAnki)

        aiRow.result.error = QueryError(type: .api, message: "failed")
        #expect(!ResultPresentation(aiRow).hasAnki)

        let appleRow = ResultRowState(service: AppleService(), onlyService: true)
        appleRow.result.queryText = "hello"
        appleRow.result.translatedResults = ["你好"]
        #expect(ResultPresentation(appleRow).hasAnki)

        let dictRow = ResultRowState(service: YoudaoService(), onlyService: true)
        dictRow.result.queryText = "flush"
        dictRow.result.dictionaryEntry = DictionaryEntry(parts: [WordPart(part: "v.", means: ["刷新"])])
        #expect(ResultPresentation(dictRow).hasAnki)
    }
}
