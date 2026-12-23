//
//  StringAnalysisTests.swift
//  EasydictTests
//
//  Created by Claude on 2025/1/30.
//  Copyright © 2025 izual. All rights reserved.
//

@testable import Easydict
import Foundation
import Testing

/// Tests for String analysis extensions
@Suite("String Analysis", .tags(.utilities, .unit))
struct StringAnalysisTests {
    @Test("Word count with NLTokenizer")
    func wordCount() {
        #expect("hello world".wordCount == 2)
        #expect("The quick brown fox".wordCount == 4)
        #expect("Hello, world!".wordCount == 2)
        #expect("".wordCount == 0)
        #expect("こんにちは".wordCount == 1)
        #expect("你好世界".wordCount > 2)
    }

    @Test("Word at character index", arguments: [
        ("Hello world test", 0, "Hello"),
        ("Hello world test", 6, "world"),
        ("Hello world test", 11, nil),
        ("Hello world test", 12, "test"),
        ("Hello world test", -1, nil),
        ("Hello world test", 100, nil),
        ("", 0, nil),
    ])
    func wordAtIndex(text: String, index: Int, expected: String?) {
        #expect(text.word(at: index) == expected)
    }

    @Test("Dictionary query detection", arguments: [
        ("hello", TranslationLanguage.english, 3, true),
        ("world", .english, 1, true),
        ("hel", .english, 2, true),
        ("hello world", .english, 3, false),
        ("supercalifragilisticexpialidocious", .english, 20, false),
        ("你好", .simplifiedChinese, 5, true),
        ("世界", .simplifiedChinese, 4, true),
        ("你好世界!!", .simplifiedChinese, 5, false),
    ])
    func dictionaryQueryDetection(text: String, language: TranslationLanguage, maxWordCount: Int, expected: Bool) {
        #expect(text.queryType(language: language, maxWordCount: maxWordCount).contains(.dictionary) == expected)
    }

    @Test("Sentence query detection", arguments: [
        ("Hello world, how are you today?", TranslationLanguage.english, true),
        ("This is a test", .english, true),
        ("SingleWord", .english, false),
        ("你好世界", .simplifiedChinese, false),
    ])
    func sentenceQueryDetection(text: String, language: TranslationLanguage, expected: Bool) {
        #expect(text.queryType(language: language, maxWordCount: 1).contains(.sentence) == expected)
    }

    @Test("Single word query detection", arguments: [
        ("apple", TranslationLanguage.english, true),
        ("Hello", .english, true),
        ("well-known", .english, true),
        ("state-of-the-art", .english, true),
        ("don't", .english, true),
        ("children’s", .english, true),
        ("café", .french, true),
        ("Straße", .german, true),
        ("\"apple\"", .english, true),
        ("  apple  ", .english, true),
        ("好", .simplifiedChinese, true),
        ("苹果", .simplifiedChinese, true),
        ("人工智能", .simplifiedChinese, true),
        ("画蛇添足", .simplifiedChinese, true),
        ("“苹果”", .simplifiedChinese, true),
        ("翻譯", .traditionalChinese, true),
        ("苹果", .auto, true),
        ("こんにちは", .japanese, true),
        ("今天天气不错", .simplifiedChinese, false),
        ("曾经沧海难为水", .classicalChinese, false),
        ("你好，世界", .simplifiedChinese, false),
        ("苹果！", .simplifiedChinese, false),
        ("今日はいい天気です", .japanese, false),
        ("hello world", .english, false),
        ("good morning", .english, false),
        ("Hello, how are you?", .english, false),
        ("apple.", .english, false),
        ("hello--world", .english, false),
        ("-apple", .english, false),
        ("apple-", .english, false),
        ("foo_bar", .english, false),
        ("https://example.com", .english, false),
        ("12345", .english, false),
        ("hello123", .english, false),
        ("", .english, false),
        ("   ", .english, false),
    ])
    func singleWordQueryDetection(text: String, language: TranslationLanguage, expected: Bool) {
        #expect(text.isSingleWordQuery(language: language) == expected)
    }

    @Test("Selection context extracts containing paragraph and ignores identical regions")
    func selectionContextParagraphExtraction() {
        let region = """
        First unrelated paragraph.

        The generator will yield values one at a time instead of buffering everything in memory.

        Third unrelated paragraph.
        """
        let context = SelectionContextExtractor.extractContext(
            from: region,
            selectedText: "yield"
        )
        #expect(context == "The generator will yield values one at a time instead of buffering everything in memory.")

        // Identical selection has no extra context.
        #expect(SelectionContextExtractor.extractContext(from: "  yield  ", selectedText: "yield") == nil)
        #expect(SelectionContextExtractor.extractContext(
            from: "hello\r\n\r\n\r\nworld",
            selectedText: "hello\n\nworld"
        ) == nil)
    }

    @Test("Selection context trims long paragraphs on word boundaries and handles UTF-16 ranges safely")
    func selectionContextWindowTrimming() {
        let prefix = String(repeating: "contextword ", count: 40)
        let suffix = String(repeating: "trailingword ", count: 40)
        let region = "😀 " + prefix + "targetterm " + suffix
        let targetNSRange = (region as NSString).range(of: "targetterm")
        let context = SelectionContextExtractor.extractContext(
            from: region,
            selectedText: "targetterm",
            selectedRange: targetNSRange,
            maxBefore: 80,
            maxAfter: 80,
            maxTotal: 200
        )
        #expect(context != nil)
        #expect(context?.contains("targetterm") == true)
        #expect(context?.hasPrefix("…") == true)
        #expect(context?.hasSuffix("…") == true)
        #expect((context?.count ?? 0) <= 220)

        // Out-of-bounds NSRange safely falls back to text search.
        let fallback = SelectionContextExtractor.extractContext(
            from: "A short surrounding sentence with targetterm inside.",
            selectedText: "targetterm",
            selectedRange: NSRange(location: 999, length: 10)
        )
        #expect(fallback == "A short surrounding sentence with targetterm inside.")
    }

    @Test("Selection context expands very short single-line paragraphs to neighboring text")
    func selectionContextNormalizesAndExpandsShortParagraph() {
        let region = "Intro heading\r\n\r\n\r\nyield\r\n\r\nUsed here to return one item lazily."
        let context = SelectionContextExtractor.extractContext(
            from: region,
            selectedText: "yield"
        )
        #expect(context?.contains("yield") == true)
        #expect(context?.contains("Intro heading") == true || context?.contains("lazily") == true)
    }
}
