//
//  QueryContextView.swift
//  Easydict
//
//  Copyright © 2026 izual. All rights reserved.
//

import AppKit
import SFSafeSymbols
import SwiftUI

// MARK: - QueryContextButton

/// Compact toolbar pill shown only when reference context is attached to the active query.
final class QueryContextButton: QueryButton {
    // MARK: Lifecycle

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        style = .language
        cornerRadius = 10
        alphaValue = 0
        isHidden = true
        clickBlock = { [weak self] _ in self?.togglePopover() }
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // MARK: Internal

    override var intrinsicContentSize: NSSize {
        NSSize(width: attributedTitle.size().width + 18, height: 20)
    }

    var onUpdateContext: ((String) -> ())?

    var contextText: String = "" {
        didSet {
            let trimmed = contextText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                popover?.performClose(nil)
                toolTip = nil
                setFaded(true)
            } else {
                let preview = trimmed.count > 160 ? String(trimmed.prefix(160)) + "…" : trimmed
                toolTip = preview
                setFaded(false)
            }
            invalidateIntrinsicContentSize()
        }
    }

    override func updateAppearance() {
        super.updateAppearance()
        updateTitle()
    }

    // MARK: Private

    private var popover: NSPopover?

    private func updateTitle() {
        let font = NSFont.systemFont(ofSize: 10, weight: .medium)
        let title = NSMutableAttributedString()
        if let image = NSImage.querySymbol(.textQuote)?
            .imageWithTintColor(QueryColors.link)
            .queryImage(size: NSSize(width: 10, height: 10)) {
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: -1, width: 10, height: 10)
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: " ", attributes: [.font: font]))
        }
        title.append(NSAttributedString(
            string: NSLocalizedString("query.context.badge", comment: ""),
            attributes: [.foregroundColor: QueryColors.link, .font: font]
        ))
        attributedTitle = title
        invalidateIntrinsicContentSize()
    }

    private func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let content = QueryContextPopoverView(
            initialContext: contextText,
            onApply: { [weak self] updated in
                self?.popover?.performClose(nil)
                self?.onUpdateContext?(updated)
            },
            onClear: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onUpdateContext?("")
            }
        )
        .appLanguage()

        let controller = NSHostingController(rootView: content)
        let newPopover = NSPopover()
        newPopover.behavior = .transient
        newPopover.contentViewController = controller
        newPopover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
        popover = newPopover
    }
}

// MARK: - QueryContextPopoverView

private struct QueryContextPopoverView: View {
    // MARK: Lifecycle

    init(
        initialContext: String,
        onApply: @escaping (String) -> (),
        onClear: @escaping () -> ()
    ) {
        self.initialContext = initialContext
        self.onApply = onApply
        self.onClear = onClear
        self._draft = State(initialValue: initialContext)
    }

    // MARK: Internal

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("query.context.popover.title", systemSymbol: .textQuote)
                    .font(.headline)
                Text(verbatim: "\(draft.trimmingCharacters(in: .whitespacesAndNewlines).count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("query.context.popover.clear", role: .destructive) {
                    onClear()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            TextEditor(text: $draft)
                .font(.system(size: 12))
                .frame(width: 320, height: 120)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )

            HStack {
                Text("query.context.popover.hint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("query.context.popover.apply") {
                    onApply(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!hasChanges)
            }
        }
        .padding(12)
    }

    // MARK: Private

    @State private var draft: String

    private let initialContext: String
    private let onApply: (String) -> ()
    private let onClear: () -> ()

    private var hasChanges: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
            != initialContext.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
