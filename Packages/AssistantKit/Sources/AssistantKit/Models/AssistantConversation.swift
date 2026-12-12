//
//  AssistantConversation.swift
//  AssistantKit
//
//  Conversation metadata, interaction mode, per-conversation tool toggle policy,
//  and extensible `customMetadata` dictionary for host-specific state.
//

import Foundation

// MARK: - Interaction Mode

public nonisolated enum AssistantInteractionMode: String, Codable, CaseIterable, Hashable, Sendable {
    case agent
    case ask

    public var localizedTitle: String {
        switch self {
        case .agent: String(localized: "Agent", bundle: .module)
        case .ask: String(localized: "Ask", bundle: .module)
        }
    }

    public var systemImage: String {
        switch self {
        case .agent: "bolt.shield"
        case .ask: "bubble.left.and.text.bubble.right"
        }
    }
}

// MARK: - Conversation Metadata

public nonisolated struct AssistantConversation: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var icon: String
    public var shouldAutoRename: Bool
    public var isPinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var lastMessagePreview: String
    public var messageCount: Int
    public var providerSelection: AIActiveSelection?
    public var modelOverride: String?
    public var pinnedSkillIDs: Set<String>
    public var draftText: String
    public var summary: String?
    public var summaryMessageCount: Int
    /// Rolling LLM summary of earlier turns compacted in place within this conversation.
    public var compactedSummary: String?
    /// Last message ID covered by `compactedSummary`; wire turns start after this message.
    public var compactedUpToMessageID: UUID?
    public var interactionMode: AssistantInteractionMode?
    /// Per-conversation override for enabling tools (nil = follow global default `true`).
    public var toolsEnabled: Bool?
    /// Optional chat template metadata applied when creating this conversation.
    public var templateID: UUID?
    public var templateSystemPrompt: String?
    public var templateInheritDefaultPrompt: Bool?
    /// Snapshot of the base + additional system prompt captured on the first turn so
    /// later global preference edits never invalidate this conversation's prompt cache.
    public var frozenSystemPrompt: String?
    /// Mode under which `frozenSystemPrompt` was captured.
    public var frozenSystemPromptMode: AssistantInteractionMode?
    /// Extensible host-defined metadata (e.g., workspace/project/server scope).
    public var customMetadata: [String: AssistantJSONValue]

    public var effectiveMode: AssistantInteractionMode {
        interactionMode ?? .agent
    }

    public var effectiveToolsEnabled: Bool {
        toolsEnabled ?? true
    }

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        icon: String = "💬",
        shouldAutoRename: Bool = true,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastMessagePreview: String = "",
        messageCount: Int = 0,
        providerSelection: AIActiveSelection? = nil,
        modelOverride: String? = nil,
        pinnedSkillIDs: Set<String> = [],
        draftText: String = "",
        summary: String? = nil,
        summaryMessageCount: Int = 0,
        compactedSummary: String? = nil,
        compactedUpToMessageID: UUID? = nil,
        interactionMode: AssistantInteractionMode? = nil,
        toolsEnabled: Bool? = nil,
        templateID: UUID? = nil,
        templateSystemPrompt: String? = nil,
        templateInheritDefaultPrompt: Bool? = nil,
        frozenSystemPrompt: String? = nil,
        frozenSystemPromptMode: AssistantInteractionMode? = nil,
        customMetadata: [String: AssistantJSONValue] = [:]
    ) {
        self.id = id
        self.title = title ?? String(localized: "New Conversation", bundle: .module)
        self.icon = icon
        self.shouldAutoRename = shouldAutoRename
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastMessagePreview = lastMessagePreview
        self.messageCount = messageCount
        self.providerSelection = providerSelection
        self.modelOverride = modelOverride
        self.pinnedSkillIDs = pinnedSkillIDs
        self.draftText = draftText
        self.summary = summary
        self.summaryMessageCount = summaryMessageCount
        self.compactedSummary = compactedSummary
        self.compactedUpToMessageID = compactedUpToMessageID
        self.interactionMode = interactionMode
        self.toolsEnabled = toolsEnabled
        self.templateID = templateID
        self.templateSystemPrompt = templateSystemPrompt
        self.templateInheritDefaultPrompt = templateInheritDefaultPrompt
        self.frozenSystemPrompt = frozenSystemPrompt
        self.frozenSystemPromptMode = frozenSystemPromptMode
        self.customMetadata = customMetadata
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, icon, shouldAutoRename, isPinned, createdAt, updatedAt
        case lastMessagePreview, messageCount, providerSelection, modelOverride
        case pinnedSkillIDs, draftText, summary, summaryMessageCount
        case compactedSummary, compactedUpToMessageID
        case interactionMode, toolsEnabled
        case templateID, templateSystemPrompt, templateInheritDefaultPrompt
        case frozenSystemPrompt, frozenSystemPromptMode
        case customMetadata
        // Legacy key decoded into `customMetadata["targetScope"]` if present.
        case targetScope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? String(localized: "New Conversation", bundle: .module)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "💬"
        shouldAutoRename = try c.decodeIfPresent(Bool.self, forKey: .shouldAutoRename) ?? true
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        lastMessagePreview = try c.decodeIfPresent(String.self, forKey: .lastMessagePreview) ?? ""
        messageCount = try c.decodeIfPresent(Int.self, forKey: .messageCount) ?? 0
        providerSelection = try c.decodeIfPresent(AIActiveSelection.self, forKey: .providerSelection)
        modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride)
        pinnedSkillIDs = try c.decodeIfPresent(Set<String>.self, forKey: .pinnedSkillIDs) ?? []
        draftText = try c.decodeIfPresent(String.self, forKey: .draftText) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        summaryMessageCount = try c.decodeIfPresent(Int.self, forKey: .summaryMessageCount) ?? 0
        compactedSummary = try c.decodeIfPresent(String.self, forKey: .compactedSummary)
        compactedUpToMessageID = try c.decodeIfPresent(UUID.self, forKey: .compactedUpToMessageID)
        interactionMode = try c.decodeIfPresent(AssistantInteractionMode.self, forKey: .interactionMode)
        toolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolsEnabled)
        templateID = try c.decodeIfPresent(UUID.self, forKey: .templateID)
        templateSystemPrompt = try c.decodeIfPresent(String.self, forKey: .templateSystemPrompt)
        templateInheritDefaultPrompt = try c.decodeIfPresent(Bool.self, forKey: .templateInheritDefaultPrompt)
        frozenSystemPrompt = try c.decodeIfPresent(String.self, forKey: .frozenSystemPrompt)
        frozenSystemPromptMode = try c.decodeIfPresent(AssistantInteractionMode.self, forKey: .frozenSystemPromptMode)
        var meta = try c.decodeIfPresent([String: AssistantJSONValue].self, forKey: .customMetadata) ?? [:]
        if meta["targetScope"] == nil, let legacyScope = try c.decodeIfPresent(AssistantJSONValue.self, forKey: .targetScope) {
            meta["targetScope"] = legacyScope
        }
        customMetadata = meta
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(icon, forKey: .icon)
        try c.encode(shouldAutoRename, forKey: .shouldAutoRename)
        try c.encode(isPinned, forKey: .isPinned)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(lastMessagePreview, forKey: .lastMessagePreview)
        try c.encode(messageCount, forKey: .messageCount)
        try c.encodeIfPresent(providerSelection, forKey: .providerSelection)
        try c.encodeIfPresent(modelOverride, forKey: .modelOverride)
        try c.encode(pinnedSkillIDs, forKey: .pinnedSkillIDs)
        try c.encode(draftText, forKey: .draftText)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encode(summaryMessageCount, forKey: .summaryMessageCount)
        try c.encodeIfPresent(compactedSummary, forKey: .compactedSummary)
        try c.encodeIfPresent(compactedUpToMessageID, forKey: .compactedUpToMessageID)
        try c.encodeIfPresent(interactionMode, forKey: .interactionMode)
        try c.encodeIfPresent(toolsEnabled, forKey: .toolsEnabled)
        try c.encodeIfPresent(templateID, forKey: .templateID)
        try c.encodeIfPresent(templateSystemPrompt, forKey: .templateSystemPrompt)
        try c.encodeIfPresent(templateInheritDefaultPrompt, forKey: .templateInheritDefaultPrompt)
        try c.encodeIfPresent(frozenSystemPrompt, forKey: .frozenSystemPrompt)
        try c.encodeIfPresent(frozenSystemPromptMode, forKey: .frozenSystemPromptMode)
        if !customMetadata.isEmpty {
            try c.encode(customMetadata, forKey: .customMetadata)
        }
    }
}

// MARK: - Tools Selection Policy

/// Pure policy decisions behind the composer's Tools menu & cache-invalidation hint.
public nonisolated enum AssistantToolsSelectionPolicy {
    /// Picking any tool group turns the master tools toggle on; deselecting never turns it off.
    public static func toolsEnabledAfterSelection(
        selectionTurnedOn: Bool,
        toolsEnabled: Bool,
        modelSupportsTools: Bool
    ) -> Bool {
        if toolsEnabled { return true }
        return selectionTurnedOn && modelSupportsTools
    }

    /// Changing offered tools mid-conversation invalidates provider prompt caches;
    /// show a lightweight hint only when the conversation already has sent messages.
    public static func shouldHintToolsChange(
        toolsEnabledBefore: Bool,
        toolsEnabledAfter: Bool,
        selectionChanged: Bool,
        conversationHasMessages: Bool
    ) -> Bool {
        guard conversationHasMessages else { return false }
        if toolsEnabledBefore != toolsEnabledAfter { return true }
        return toolsEnabledAfter && selectionChanged
    }

    public static func conversationHasMessages(_ messages: [AssistantChatMessage]) -> Bool {
        messages.contains { $0.role == .user || $0.role == .assistant }
    }
}
