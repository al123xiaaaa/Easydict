//
//  ChatMessage.swift
//  Easydict
//
//  Created by tisfeng on 2024/11/3.
//  Copyright © 2024 izual. All rights reserved.
//

import Foundation

func systemMessage(queryType: QueryTextType) -> ChatMessage {
    switch queryType {
    case .dictionary:
        .init(role: .system, content: StreamService.dictSystemPrompt)
    default:
        .init(role: .system, content: StreamService.translationSystemPrompt)
    }
}

func chatMessagePair(userContent: String, assistantContent: String) -> [ChatMessage] {
    [
        .init(role: .user, content: userContent),
        .init(role: .assistant, content: assistantContent),
    ]
}

// MARK: - ChatMessage

struct ChatMessage {
    // MARK: - ChatRole

    enum ChatRole: String, Codable, Equatable, CaseIterable {
        case system
        case user
        case assistant
        case tool
        case model // Gemini role, equal to OpenAI assistant role.
    }

    let role: ChatRole
    let content: String
}

// MARK: - AIToolType

enum AIToolType {
    case polishing
    case summary
}

// MARK: - ChatQueryParam

struct ChatQueryParam {
    // MARK: Lifecycle

    init(
        text: String,
        sourceLanguage: TranslationLanguage,
        targetLanguage: TranslationLanguage,
        queryType: QueryTextType,
        enableSystemPrompt: Bool,
        context: String? = nil
    ) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.queryType = queryType
        self.enableSystemPrompt = enableSystemPrompt
        self.context = context
    }

    // MARK: Internal

    let text: String
    let sourceLanguage: TranslationLanguage
    let targetLanguage: TranslationLanguage
    let queryType: QueryTextType
    let enableSystemPrompt: Bool
    let context: String?

    func unpack() -> (String, TranslationLanguage, TranslationLanguage, QueryTextType, Bool) {
        (text, sourceLanguage, targetLanguage, queryType, enableSystemPrompt)
    }

    func withContext(_ context: String?) -> ChatQueryParam {
        ChatQueryParam(
            text: text,
            sourceLanguage: sourceLanguage,
            targetLanguage: targetLanguage,
            queryType: queryType,
            enableSystemPrompt: enableSystemPrompt,
            context: context
        )
    }
}
