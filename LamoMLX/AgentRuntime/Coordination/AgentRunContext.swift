import CryptoKit
import Foundation
import Synchronization

/// Shared state of one agent turn. It is a plain `Sendable` class with a
/// mutex, not an actor: file operations are synchronous and small, and
/// `ChatModel` must read `result()` immediately after the stream ends.
nonisolated final class AgentRunContext: Sendable {
    struct State: Sendable {
        var workspace: AgentWorkspace
        let baseline: [String: String]
        var readLedger: [String: String]
        var mutatedPaths: Set<String>
        var appliedMutations: Set<String>
        var toolCalls: Int
        var perTool: [AgentFileToolName: Int]
        var outputCharacters: Int
        let startedAt: ContinuousClock.Instant
    }

    enum CallDecision: Sendable, Equatable {
        case allowed
        case denied(AgentRuntimeError)
    }

    enum MutationOutcome: Sendable, Equatable {
        case changed
        case unchanged(AgentRuntimeError)
    }

    let policy: AgentRunPolicy
    let contextTokens: Int
    private let state: Mutex<State>

    init(
        project: MiniAppProject?,
        policy: AgentRunPolicy = .standard,
        contextTokens: Int,
        startedAt: ContinuousClock.Instant = ContinuousClock().now
    ) {
        let workspace = AgentWorkspace(project: project)
        self.policy = policy
        self.contextTokens = contextTokens
        self.state = Mutex(
            State(
                workspace: workspace,
                baseline: workspace.snapshot(),
                readLedger: [:],
                mutatedPaths: [],
                appliedMutations: [],
                toolCalls: 0,
                perTool: [:],
                outputCharacters: 0,
                startedAt: startedAt))
    }

    // MARK: - Budget

    var outputLimit: Int {
        policy.outputLimit(contextTokens: contextTokens)
    }

    var remainingOutputCharacters: Int {
        let used = state.withLock { $0.outputCharacters }
        return max(0, outputLimit - used)
    }

    func beginCall(_ name: AgentFileToolName) -> CallDecision {
        state.withLock { state in
            let elapsed = ContinuousClock().now - state.startedAt
            guard elapsed <= policy.timeLimit else {
                return .denied(.timeLimitReached)
            }
            guard state.toolCalls < policy.maxToolCalls else {
                return .denied(.toolBudgetExhausted)
            }
            let used = state.perTool[name, default: 0]
            guard used < (policy.perTool[name] ?? 0) else {
                return .denied(.toolBudgetExhausted)
            }

            state.toolCalls += 1
            state.perTool[name] = used + 1
            return .allowed
        }
    }

    /// Returns `false` when the result would cross the cumulative character
    /// limit. The caller then returns a STOP instruction instead of content.
    @discardableResult
    func consumeOutput(_ characters: Int) -> Bool {
        guard characters > 0 else { return true }
        return state.withLock { state in
            let limit = policy.outputLimit(contextTokens: contextTokens)
            guard state.outputCharacters + characters <= limit else {
                return false
            }
            state.outputCharacters += characters
            return true
        }
    }

    // MARK: - Workspace access

    func manifest(glob: String?) -> [AgentFileEntry] {
        let entries = state.withLock { $0.workspace.manifest() }
        guard let glob,
            !glob.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return entries }
        return entries.filter {
            AgentTextSearch.matchesGlob($0.path, pattern: glob)
        }
    }

    /// Reading records a hash of the whole file, not of the returned window:
    /// the model may patch any part of a file it has opened.
    func read(_ path: String) throws -> String {
        guard let path = AgentWorkspace.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        return try state.withLock { state in
            let content = try state.workspace.read(path)
            state.readLedger[path] = Self.digest(content)
            return content
        }
    }

    /// A read that returned only a STOP instruction did not show the model any
    /// content, so it must not unlock a write.
    func forgetRead(_ path: String) {
        guard let path = AgentWorkspace.validatedPath(path) else { return }
        state.withLock { $0.readLedger[path] = nil }
    }

    func write(_ path: String, content: String) throws -> MutationOutcome {
        guard let path = AgentWorkspace.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        return try state.withLock { state in
            let exists = state.workspace.fileExists(path)
            if exists {
                let current = try state.workspace.read(path)
                guard let recorded = state.readLedger[path] else {
                    throw AgentRuntimeError.notRead(path)
                }
                guard recorded == Self.digest(current) else {
                    throw AgentRuntimeError.stale(path)
                }
                if current == content {
                    return .unchanged(.alreadyWritten(path))
                }
            } else if let suggestion = state.workspace.suggestion(for: path) {
                throw AgentRuntimeError.notFound(
                    path: path, suggestion: suggestion)
            }

            try state.workspace.write(path, content: content)
            state.readLedger[path] = Self.digest(content)
            state.mutatedPaths.insert(path)
            return .changed
        }
    }

    func patch(_ path: String, old: String, new: String) throws -> MutationOutcome {
        guard let path = AgentWorkspace.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        let mutationKey =
            "patch|\(path)|\(Self.digest(old))|\(Self.digest(new))"

        return try state.withLock { state in
            guard !state.appliedMutations.contains(mutationKey) else {
                return .unchanged(.alreadyApplied(path))
            }
            guard state.workspace.fileExists(path) else {
                throw AgentRuntimeError.notFound(
                    path: path,
                    suggestion: state.workspace.suggestion(for: path))
            }

            let current = try state.workspace.read(path)
            guard let recorded = state.readLedger[path] else {
                throw AgentRuntimeError.notRead(path)
            }
            guard recorded == Self.digest(current) else {
                throw AgentRuntimeError.stale(path)
            }

            try state.workspace.patch(path, old: old, new: new)
            let updated = try state.workspace.read(path)
            state.readLedger[path] = Self.digest(updated)
            state.mutatedPaths.insert(path)
            state.appliedMutations.insert(mutationKey)
            return .changed
        }
    }

    func search(_ query: String, prefix: String? = nil) -> [AgentSearchHit] {
        state.withLock { $0.workspace.search(query, prefix: prefix) }
    }

    func snapshot() -> [String: String] {
        state.withLock { $0.workspace.snapshot() }
    }

    /// Only contents that differ from the turn's baseline are committed.
    func result() -> AgentRunResult {
        state.withLock { state in
            let current = state.workspace.snapshot()
            let changed = current.filter {
                state.baseline[$0.key] != $0.value
            }
            return AgentRunResult(
                baseline: state.baseline,
                changed: changed)
        }
    }

    // MARK: - Helpers

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
