//
//  SelectionContextExtractor.swift
//  Easydict
//
//  Copyright © 2026 izual. All rights reserved.
//

import AppKit
import ApplicationServices
import AXSwift
import Foundation

// MARK: - SelectionContextExtractor

/// Extracts and trims surrounding region text around the current selection for AI reference context.
enum SelectionContextExtractor {
    // MARK: Internal

    static func extractContext(
        from rawRegion: String,
        selectedText: String,
        selectedRange: NSRange? = nil,
        maxBefore: Int = 300,
        maxAfter: Int = 300,
        maxTotal: Int = 800
    )
        -> String? {
        let normalized = normalizeRegion(rawRegion)
        let target = normalizeRegion(selectedText)
        guard !normalized.isEmpty, !target.isEmpty else { return nil }

        let selectionRange = resolveSelectionRange(
            in: normalized,
            target: target,
            preferredRange: selectedRange
        )
        let region: String
        let localSelection: Range<String.Index>
        if let selectionRange {
            let expanded = expandToParagraphRegion(
                in: normalized,
                around: selectionRange,
                targetLength: target.count,
                maxTotal: maxTotal
            )
            region = String(normalized[expanded])
            let lowerOffset = normalized.distance(from: expanded.lowerBound, to: selectionRange.lowerBound)
            let upperOffset = normalized.distance(from: expanded.lowerBound, to: selectionRange.upperBound)
            let start = region.index(region.startIndex, offsetBy: lowerOffset)
            let end = region.index(region.startIndex, offsetBy: upperOffset)
            localSelection = start ..< end
        } else {
            region = normalized
            localSelection = region.startIndex ..< region.endIndex
        }

        let trimmed = if selectionRange != nil {
            trimWindow(
                in: region,
                around: localSelection,
                maxBefore: maxBefore,
                maxAfter: maxAfter,
                maxTotal: maxTotal
            )
        } else {
            trimLeadingOrTrailing(region, maxTotal: maxTotal)
        }

        return validatedContext(trimmed, target: target)
    }

    static func captureAXContext(for selectedText: String) -> String? {
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let selfID = Bundle.main.bundleIdentifier ?? ""
        guard !selfID.isEmpty, frontmostID != selfID else { return nil }

        guard let element = try? SystemUtility.shared.frontmostAppElement?.focusedUIElement() else {
            return nil
        }

        let subrole: String? = try? element.attribute(.subrole)
        guard subrole != kAXSecureTextFieldSubrole else { return nil }

        if let ranged = captureUsingSelectedRange(element: element, selectedText: selectedText) {
            return ranged
        }
        if let valued = captureUsingValue(element: element, selectedText: selectedText) {
            return valued
        }
        return captureFromNeighborNodes(element: element, selectedText: selectedText)
    }

    // MARK: Private

    private static let maxValueLength = 50_000
    private static let rangePadding = 350
    private static let maxAncestorDepth = 2
    private static let maxVisitedChildren = 20
    private static let textNodeRoles: Set<String> = [
        kAXStaticTextRole,
        Role.link.rawValue,
        kAXHeadingRole,
        kAXTextAreaRole,
    ]

    private static func normalizeRegion(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .removeInvisibleChar()
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validatedContext(_ candidate: String, target: String) -> String? {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let compactCandidate = trimmed.components(separatedBy: .whitespacesAndNewlines).joined()
        let compactTarget = target.components(separatedBy: .whitespacesAndNewlines).joined()
        guard !compactCandidate.isEmpty, compactCandidate != compactTarget else { return nil }
        return trimmed
    }

    private static func resolveSelectionRange(
        in text: String,
        target: String,
        preferredRange: NSRange?
    )
        -> Range<String.Index>? {
        if let preferredRange,
           preferredRange.location >= 0,
           preferredRange.length > 0,
           let range = Range(preferredRange, in: text) {
            let slice = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if slice.caseInsensitiveCompare(target) == .orderedSame
                || slice.localizedCaseInsensitiveContains(target) {
                return range
            }
        }
        if let exact = text.range(of: target) {
            return exact
        }
        return text.range(of: target, options: .caseInsensitive)
    }

    private static func expandToParagraphRegion(
        in text: String,
        around selection: Range<String.Index>,
        targetLength: Int,
        maxTotal: Int
    )
        -> Range<String.Index> {
        var lower = paragraphStart(in: text, before: selection.lowerBound)
        var upper = paragraphEnd(in: text, after: selection.upperBound)

        while text.distance(from: lower, to: upper) <= targetLength + 20,
              text.distance(from: lower, to: upper) < maxTotal {
            let prevLower = lower
            let prevUpper = upper
            if lower > text.startIndex {
                let candidateLower = previousParagraphStart(in: text, before: lower)
                if text.distance(from: candidateLower, to: upper) <= maxTotal {
                    lower = candidateLower
                }
            }
            if upper < text.endIndex {
                let candidateUpper = nextParagraphEnd(in: text, after: upper)
                if text.distance(from: lower, to: candidateUpper) <= maxTotal {
                    upper = candidateUpper
                }
            }
            if lower == prevLower, upper == prevUpper { break }
        }
        return lower ..< upper
    }

    private static func paragraphStart(in text: String, before index: String.Index) -> String.Index {
        guard let separator = text[..<index].range(of: "\n\n", options: .backwards) else {
            return text.startIndex
        }
        return separator.upperBound
    }

    private static func paragraphEnd(in text: String, after index: String.Index) -> String.Index {
        guard let separator = text[index...].range(of: "\n\n") else {
            return text.endIndex
        }
        return separator.lowerBound
    }

    private static func previousParagraphStart(in text: String, before lower: String.Index) -> String.Index {
        let skipped = text[..<lower].lastIndex(where: { !$0.isNewline }) ?? text.startIndex
        guard skipped > text.startIndex else { return text.startIndex }
        return paragraphStart(in: text, before: skipped)
    }

    private static func nextParagraphEnd(in text: String, after upper: String.Index) -> String.Index {
        guard let skipped = text[upper...].firstIndex(where: { !$0.isNewline }) else {
            return text.endIndex
        }
        return paragraphEnd(in: text, after: skipped)
    }

    private static func trimWindow(
        in text: String,
        around selection: Range<String.Index>,
        maxBefore: Int,
        maxAfter: Int,
        maxTotal: Int
    )
        -> String {
        let selectionLength = text.distance(from: selection.lowerBound, to: selection.upperBound)
        let remainingBudget = max(0, maxTotal - selectionLength)
        let allowedBefore = min(
            maxBefore,
            remainingBudget / 2 + max(0, remainingBudget - remainingBudget / 2 - maxAfter)
        )
        let allowedAfter = min(maxAfter, max(0, remainingBudget - allowedBefore))

        let rawBefore = text.distance(from: text.startIndex, to: selection.lowerBound)
        let rawAfter = text.distance(from: selection.upperBound, to: text.endIndex)
        let truncateStart = rawBefore > allowedBefore
        let truncateEnd = rawAfter > allowedAfter

        var start = truncateStart
            ? text.index(selection.lowerBound, offsetBy: -allowedBefore)
            : text.startIndex
        var end = truncateEnd
            ? text.index(selection.upperBound, offsetBy: allowedAfter)
            : text.endIndex

        if truncateStart {
            start = snapStartToBoundary(in: text, from: start, limit: selection.lowerBound)
        }
        if truncateEnd {
            end = snapEndToBoundary(in: text, from: end, limit: selection.upperBound)
        }

        let slice = String(text[start ..< end]).trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = truncateStart ? "…" : ""
        let suffix = truncateEnd ? "…" : ""
        return prefix + slice + suffix
    }

    private static func trimLeadingOrTrailing(_ text: String, maxTotal: Int) -> String {
        guard text.count > maxTotal else { return text }
        let rawEnd = text.index(text.startIndex, offsetBy: maxTotal)
        let end = snapEndToBoundary(in: text, from: rawEnd, limit: text.startIndex)
        return String(text[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func snapStartToBoundary(
        in text: String,
        from index: String.Index,
        limit: String.Index
    )
        -> String.Index {
        guard index < limit else { return index }
        let maxShift = min(40, text.distance(from: index, to: limit))
        let searchEnd = text.index(index, offsetBy: maxShift)
        if let space = text[index ..< searchEnd].firstIndex(where: { $0.isWhitespace }) {
            let next = text.index(after: space)
            if next <= limit { return next }
        }
        return index
    }

    private static func snapEndToBoundary(
        in text: String,
        from index: String.Index,
        limit: String.Index
    )
        -> String.Index {
        guard index > limit else { return index }
        let maxShift = min(40, text.distance(from: limit, to: index))
        let searchStart = text.index(index, offsetBy: -maxShift)
        if let space = text[searchStart ..< index].lastIndex(where: { $0.isWhitespace }) {
            if space >= limit { return space }
        }
        return index
    }

    private static func captureUsingSelectedRange(
        element: UIElement,
        selectedText: String
    )
        -> String? {
        guard let selectedRange: CFRange = try? element.selectedTextRange(),
              selectedRange.location >= 0,
              selectedRange.length > 0
        else {
            return nil
        }

        let totalLength = (try? element.attribute(.numberOfCharacters)) as Int?
        let windowStart = max(0, selectedRange.location - rangePadding)
        let rawEnd = selectedRange.location + selectedRange.length + rangePadding
        let windowEnd = totalLength.map { min($0, rawEnd) } ?? rawEnd
        let windowLength = windowEnd - windowStart
        guard windowLength > selectedRange.length else { return nil }

        var queryRange = CFRange(location: windowStart, length: windowLength)
        guard let axRange = AXValueCreate(.cfRange, &queryRange) else { return nil }
        let rawWindow: String? = try? element.parameterizedAttribute(
            .stringForRangeParameterized,
            param: axRange
        )
        guard let rawWindow, !rawWindow.isEmpty else { return nil }

        let relativeRange = NSRange(
            location: selectedRange.location - windowStart,
            length: selectedRange.length
        )
        return extractContext(
            from: rawWindow,
            selectedText: selectedText,
            selectedRange: relativeRange
        )
    }

    private static func captureUsingValue(
        element: UIElement,
        selectedText: String
    )
        -> String? {
        guard let fullText = try? element.value(),
              !fullText.isEmpty,
              fullText.count <= maxValueLength
        else {
            return nil
        }
        let range = (try? element.selectedTextRange()).map {
            NSRange(location: $0.location, length: $0.length)
        }
        return extractContext(
            from: fullText,
            selectedText: selectedText,
            selectedRange: range
        )
    }

    private static func captureFromNeighborNodes(
        element: UIElement,
        selectedText: String
    )
        -> String? {
        let target = normalizeRegion(selectedText)
        guard !target.isEmpty else { return nil }

        var current: UIElement = element
        for _ in 0 ..< maxAncestorDepth {
            guard let parent: UIElement = try? current.attribute(.parent) else { break }
            if let text = aggregateText(in: parent, matching: target) {
                return extractContext(from: text, selectedText: selectedText)
            }
            current = parent
        }
        return nil
    }

    private static func aggregateText(in container: UIElement, matching target: String) -> String? {
        guard let children: [UIElement] = try? container.attribute(.children),
              !children.isEmpty
        else {
            return nil
        }
        var chunks: [String] = []
        for child in children.prefix(maxVisitedChildren) {
            guard let role = try? child.roleValue(), textNodeRoles.contains(role) else { continue }
            let rawValue = (try? child.value()) ?? (try? child.attribute(.title) as String?)
            guard let text = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                continue
            }
            chunks.append(text)
        }
        guard !chunks.isEmpty else { return nil }
        let combined = chunks.joined(separator: "\n")
        return combined.localizedCaseInsensitiveContains(target) ? combined : nil
    }
}
