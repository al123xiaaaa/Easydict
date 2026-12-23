//
//  QueryInputToolbar.swift
//  Easydict
//
//  Copyright © 2026 izual. All rights reserved.
//

import AppKit
import SFSafeSymbols

final class QueryInputToolbar: NSView {
    // MARK: Lifecycle

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        [audio, copyButton, markdown, language, context, clear].forEach { addSubview($0) }
        audio.playStatus = { playing, button in
            let action = playing ? NSLocalizedString("stop_play_audio", comment: "") : NSLocalizedString(
                "play_audio",
                comment: ""
            )
            button.toolTip = "\(action), ⌘+S"
        }
        copyButton.toolTip = NSLocalizedString("copy_text", comment: "") + ", ⌘+⇧+C"
        markdown.isHidden = true
        markdown.markdownEnabled = false
        clear.image = NSImage.querySymbol(.xmarkCircleFill)?.imageWithTintColor(.color(withHexString: "#868686"))
        clear.toolTip = NSLocalizedString("clear_all", comment: "") + ", ⌘+⇧+K"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // MARK: Internal

    let audio = AudioButton(frame: .zero)
    let copyButton = CopyButton(frame: .zero)
    let markdown = MarkdownToggleButton(frame: .zero)
    let language = DetectedLanguageButton(frame: .zero)
    let context = QueryContextButton(frame: .zero)
    let clear = QueryButton(frame: .zero)

    override func layout() {
        super.layout()
        audio.frame = NSRect(x: 6, y: 4, width: 24, height: 24)
        copyButton.frame = audio.frame.offsetBy(dx: 25, dy: 0)
        markdown.frame = copyButton.frame.offsetBy(dx: 25, dy: 0)
        clear.frame = NSRect(x: bounds.width - 28, y: 4, width: 24, height: 24)
        let x = (markdown.isHidden ? copyButton : markdown).frame.maxX + 6.5
        let availableWidth = max(0, clear.frame.minX - x)
        let languageVisible = !(language.detectedLanguage == .auto && !language.showAutoLanguage)
        let width = languageVisible ? min(language.intrinsicContentSize.width, availableWidth) : 0
        let frame = NSRect(x: x, y: 6.5, width: width, height: 20)
        language.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
        let contextX = languageVisible ? language.frame.maxX + 6 : x
        let contextWidth = min(context.intrinsicContentSize.width, max(0, clear.frame.minX - contextX - 4))
        let contextFrame = NSRect(x: contextX, y: 6.5, width: contextWidth, height: 20)
        context.frame = backingAlignedRect(contextFrame, options: .alignAllEdgesNearest)
    }

    func refresh(model: QueryModel?, scroll: QueryTextScrollView) {
        markdown.isHidden = !scroll.canPreview
        markdown.markdownEnabled = scroll.isPreviewing
        language.isEnabled = model?.hasUserSourceLanguage != true
        language.showAutoLanguage = model?.showAutoLanguage == true
        language.detectedLanguage = model?.detectedLanguage ?? .auto
        context.contextText = model?.queryContext ?? ""
        needsLayout = true
    }
}
