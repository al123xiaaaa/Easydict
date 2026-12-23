//
//  AppleScriptTask+Browser.swift
//  Easydict
//
//  Created by tisfeng on 2024/9/11.
//  Copyright © 2024 izual. All rights reserved.
//

import Foundation

extension AppleScriptTask {
    // MARK: Internal

    static let browsersSupportingAppleScript = [
        AppBundleIDs.safari,
        AppBundleIDs.googleChrome,
        AppBundleIDs.microsoftEdge,
    ]

    static func isBrowserSupportingAppleScript(_ bundleID: String) -> Bool {
        browsersSupportingAppleScript.contains(bundleID)
    }

    struct BrowserSelectionResult: Decodable {
        let text: String
        let context: String
    }

    static func getSelectedTextFromBrowser(_ bundleID: String) async throws -> String? {
        try await executeBrowserAction(.getSelectedText, bundleID: bundleID)
    }

    static func getSelectedTextWithContextFromBrowser(_ bundleID: String) async throws -> BrowserSelectionResult? {
        guard let raw = try await executeBrowserAction(.getSelectedTextWithContext, bundleID: bundleID),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(BrowserSelectionResult.self, from: data)
        else {
            return nil
        }
        return decoded
    }

    static func getSelectionContextFromBrowser(_ bundleID: String) async throws -> String? {
        try await getSelectedTextWithContextFromBrowser(bundleID)?.context
    }

    static func getCurrentTabURLFromBrowser(_ bundleID: String) async throws -> String? {
        try await executeBrowserAction(.getCurrentTabURL, bundleID: bundleID)
    }

    static func insertTextInBrowser(_ text: String, bundleID: String) async throws -> Bool {
        await executeBrowserBooleanAction(
            .insertText(text),
            bundleID: bundleID,
            failureMessage: "Failed to insert text in browser"
        )
    }

    static func selectAllInputTextInBrowser(_ bundleID: String) async throws -> Bool {
        await executeBrowserBooleanAction(
            .selectAllText,
            bundleID: bundleID,
            failureMessage: "Failed to select all text in browser"
        )
    }

    // MARK: Private

    private enum BrowserKind {
        case safari
        case chromium

        // MARK: Lifecycle

        init?(bundleID: String) {
            if bundleID == AppBundleIDs.safari {
                self = .safari
            } else if bundleID == AppBundleIDs.googleChrome || bundleID == AppBundleIDs.microsoftEdge {
                self = .chromium
            } else {
                return nil
            }
        }
    }

    private enum BrowserAction {
        case getCurrentTabURL
        case getSelectedText
        case getSelectedTextWithContext
        case insertText(String)
        case selectAllText

        // MARK: Internal

        var timeout: TimeInterval {
            switch self {
            case .getSelectedText:
                0.2
            case .getSelectedTextWithContext:
                0.25
            case .getCurrentTabURL:
                1.0
            case .insertText, .selectAllText:
                5.0
            }
        }

        var cacheCompiled: Bool {
            switch self {
            case .getCurrentTabURL, .getSelectedText, .getSelectedTextWithContext, .selectAllText:
                true
            case .insertText:
                false
            }
        }

        var logLabel: String {
            switch self {
            case .getCurrentTabURL:
                "current tab URL"
            case .getSelectedText:
                "selected text"
            case .getSelectedTextWithContext:
                "selected text with context"
            case .insertText:
                "insert text result"
            case .selectAllText:
                "select all text result"
            }
        }
    }

    // Single-quoted JS only so it embeds safely inside double-quoted AppleScript strings.
    private static let selectedTextWithContextJS = """
    (function(){var s='',c='',a=document.activeElement;\
    if(a&&(a.tagName==='TEXTAREA'||(a.tagName==='INPUT'&&a.type!=='password'&&a.type!=='hidden'))\
    &&typeof a.selectionStart==='number'&&typeof a.selectionEnd==='number'&&a.selectionEnd>a.selectionStart){\
    s=a.value.slice(a.selectionStart,a.selectionEnd);c=a.value||'';\
    if(c.length>4000){var st=Math.max(0,a.selectionStart-1500),ed=Math.min(c.length,a.selectionEnd+1500);\
    c=c.slice(st,ed);}return JSON.stringify({text:s,context:c});}\
    var sel=window.getSelection();if(!sel||sel.rangeCount===0){return JSON.stringify({text:'',context:''});}\
    s=sel.toString();if(!s||!s.trim()){return JSON.stringify({text:'',context:''});}\
    var n=sel.anchorNode;if(n&&n.nodeType!==1){n=n.parentElement;}\
    var tags={P:1,LI:1,BLOCKQUOTE:1,TD:1,TH:1,DD:1,DT:1,FIGCAPTION:1,PRE:1,H1:1,H2:1,H3:1,H4:1,H5:1,H6:1,ARTICLE:1,SECTION:1,DIV:1,MAIN:1};\
    var cur=n,best=null;while(cur&&cur!==document.body&&cur!==document.documentElement){\
    if(tags[cur.tagName]){var t=(cur.innerText||'').trim();\
    if(t.length>s.trim().length+12){best=t;break;}best=t||best;}cur=cur.parentElement;}\
    c=best||'';if(c.length>4000){var idx=c.indexOf(s.trim());\
    if(idx>=0){c=c.slice(Math.max(0,idx-1500),Math.min(c.length,idx+s.trim().length+1500));}else{c=c.slice(0,4000);}}\
    return JSON.stringify({text:s,context:c});})();
    """

    private static let selectAllInputTextJS = """
    (function() {
        const activeElement = document.activeElement;
        if (!activeElement) return false;
        if (activeElement.tagName === 'INPUT' || activeElement.tagName === 'TEXTAREA') {
            activeElement.select();
            return true;
        }
        if (activeElement.isContentEditable) {
            const range = document.createRange();
            range.selectNodeContents(activeElement);
            const selection = window.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            return true;
        }
        return false;
    })();
    """

    private static func executeBrowserAction(
        _ action: BrowserAction,
        bundleID: String
    ) async throws
        -> String? {
        guard let browser = BrowserKind(bundleID: bundleID) else { return nil }

        let script = buildBrowserScript(action: action, browser: browser, bundleID: bundleID)
        let result = try await runAppleScript(
            script,
            timeout: action.timeout,
            cacheCompiled: action.cacheCompiled
        )
        logInfo("\(browser) \(action.logLabel): \(result ?? "")")
        return result
    }

    private static func executeBrowserBooleanAction(
        _ action: BrowserAction,
        bundleID: String,
        failureMessage: String
    ) async
        -> Bool {
        do {
            let result = try await executeBrowserAction(action, bundleID: bundleID) ?? ""
            return result.boolValue
        } catch {
            logInfo("\(failureMessage): \(error)")
            return false
        }
    }

    /// Builds a `with timeout` AppleScript so hung browsers release `scriptQueue` promptly
    /// instead of waiting for Apple Event Manager's 120-second default timeout.
    private static func buildBrowserScript(
        action: BrowserAction,
        browser: BrowserKind,
        bundleID: String
    )
        -> String {
        let appleEventTimeout = max(1, Int(ceil(action.timeout)))
        let body: String = switch (browser, action) {
        case (.safari, .getCurrentTabURL):
            "return URL of front document"
        case (.chromium, .getCurrentTabURL):
            "return URL of active tab of front window"
        case (.safari, .getSelectedText):
            """
            tell front window
                return do JavaScript "window.getSelection().toString();" in current tab
            end tell
            """
        case (.chromium, .getSelectedText):
            chromiumJSBody("window.getSelection().toString();")
        case (.safari, .getSelectedTextWithContext):
            """
            tell front window
                return do JavaScript "\(selectedTextWithContextJS)" in current tab
            end tell
            """
        case (.chromium, .getSelectedTextWithContext):
            chromiumJSBody(selectedTextWithContextJS)
        case let (.safari, .insertText(text)):
            "do JavaScript \"document.execCommand('insertText', false, '\(escapeJavaScriptString(text))')\" in document 1"
        case let (.chromium, .insertText(text)):
            chromiumJSBody("document.execCommand('insertText', false, '\(escapeJavaScriptString(text))')")
        case (.safari, .selectAllText):
            "do JavaScript \"\(selectAllInputTextJS)\" in document 1"
        case (.chromium, .selectAllText):
            chromiumJSBody(selectAllInputTextJS)
        }

        return """
        with timeout of \(appleEventTimeout) seconds
            tell application id "\(bundleID)"
                \(body)
            end tell
        end timeout
        """
    }

    private static func chromiumJSBody(_ javascript: String) -> String {
        """
        tell active tab of front window
            execute javascript "\(javascript)"
        end tell
        """
    }

    /// Escapes text for a single-quoted JavaScript string embedded inside a double-quoted
    /// AppleScript string literal. Operates on Unicode scalars so CRLF (`\r\n`) is never skipped
    /// as a combined grapheme cluster.
    private static func escapeJavaScriptString(_ string: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(string.utf8.count)
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\\":
                escaped.append("\\\\\\\\")
            case "'":
                escaped.append("\\\\'")
            case "\"":
                escaped.append("\\\"")
            case "\n":
                escaped.append("\\\\n")
            case "\r":
                escaped.append("\\\\r")
            case "\u{2028}":
                escaped.append("\\\\u2028")
            case "\u{2029}":
                escaped.append("\\\\u2029")
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }
}
