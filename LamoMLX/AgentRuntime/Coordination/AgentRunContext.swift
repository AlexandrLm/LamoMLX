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
        /// Problems the project had before this turn; not the agent's to fix.
        let knownProblems: Set<String>
        var readLedger: [String: String] = [:]
        var editing = AgentEditing.patching
        var rewritesFiles: Bool { editing != .patching }
        /// Line ranges the model still has in its context, by path.
        var shownLines: [String: [ClosedRange<Int>]] = [:]
        var appliedMutations: Set<String> = []
        var refusedNames: Set<String> = []
        /// One line per finished edit, for a model that starts over with an
        /// empty context.
        var journal: [String] = []
        var toolCalls = 0
        var perTool: [AgentFileToolName: Int] = [:]
        /// Every call that got an answer, whatever it was.
        var answeredCalls = 0
        /// Calls after the whole turn ran out of steps or time.
        var refusedCalls = 0
        var idleCalls = 0
        /// Edits in this window: all of them, and those before the last call.
        var windowEdits = 0
        var seenEdits = 0
        /// The model was given a second chance after it got stuck.
        var wasRetried = false
        var outputCharacters = 0
        var startedAt: ContinuousClock.Instant?
        /// Tokens in the model's window by the engine's last count.
        var measuredTokens = 0
        /// Estimated tokens of the tool results that came after it.
        var addedTokens = 0
        var brokeTheApp = false
    }

    enum CallDecision: Sendable, Equatable {
        case allowed
        case denied(AgentRuntimeError)
    }

    enum MutationOutcome: Sendable, Equatable {
        case changed
        case unchanged(AgentRuntimeError)
    }

    /// What the engine does after a tool call.
    enum Directive: Sendable, Equatable {
        case proceed
        /// The edits are made and the model only looks at them again and again.
        case done
        /// The model does not react to STOP: end the turn with what it did.
        case finish
        /// The model repeats itself. Its own failures in the window make it go
        /// on like that, so it gets a fresh one, once.
        case retry
        /// The window is nearly full of file contents: start a fresh one.
        case restart
    }

    let policy: AgentRunPolicy
    let contextTokens: Int
    private let state: Mutex<State>

    /// - Parameter staged: edits of an earlier turn that were never applied.
    ///   The baseline stays the live project, so the result covers both turns.
    init(
        project: MiniAppProject?,
        resuming staged: AgentRunResult? = nil,
        policy: AgentRunPolicy = .standard,
        contextTokens: Int,
        startedAt: ContinuousClock.Instant? = nil
    ) {
        var workspace = AgentWorkspace(project: project)
        let baseline = workspace.snapshot()
        if let staged { workspace.restore(staged) }
        self.policy = policy
        self.contextTokens = contextTokens
        self.state = Mutex(
            State(
                workspace: workspace,
                baseline: baseline,
                knownProblems: Set(AgentCodeCheck.problems(in: baseline).map(\.identity)),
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

    var answeredCalls: Int {
        state.withLock { $0.answeredCalls }
    }

    var remainingCalls: Int {
        max(0, policy.maxToolCalls - state.withLock { $0.toolCalls })
    }

    func beginCall(_ name: AgentFileToolName) -> CallDecision {
        state.withLock { state in
            let now = ContinuousClock().now
            let startedAt = state.startedAt ?? now
            state.startedAt = startedAt

            if now - startedAt > policy.timeLimit, !name.isEdit || state.refusedCalls > 0 {
                state.refusedCalls += 1
                return .denied(.timeLimitReached)
            }
            guard state.toolCalls < policy.maxToolCalls else {
                state.refusedCalls += 1
                return .denied(.toolBudgetExhausted)
            }
            // One tool is used up; the others still work.
            guard state.perTool[name, default: 0] < (policy.perTool[name] ?? 0) else {
                return .denied(.toolLimitReached(name.rawValue))
            }

            state.toolCalls += 1
            state.perTool[name, default: 0] += 1
            return .allowed
        }
    }

    /// Records what a call came to and decides whether the turn goes on.
    func finishCall(_ outcome: AgentToolOutcome) -> Directive {
        state.withLock { state in
            state.answeredCalls += 1
            let hasEdited = state.windowEdits > state.seenEdits
            state.seenEdits = state.windowEdits
            let editedInWindow = state.windowEdits > 0
            // With every file in the prompt, reading after an edit leads nowhere.
            let isProductive =
                hasEdited || outcome.isProductive && !(state.rewritesFiles && editedInWindow)
            state.idleCalls = isProductive ? 0 : state.idleCalls + 1
            state.addedTokens += PromptComposition.estimatedTokens(outcome.text)

            if state.refusedCalls >= policy.maxRefusedCalls { return .finish }
            if state.idleCalls >= policy.maxIdleCalls {
                if editedInWindow, state.rewritesFiles { return .done }
                guard !state.wasRetried else { return .finish }
                state.wasRetried = true
                state.idleCalls = 0
                return .retry
            }
            // The next step has to fit a whole file, not just a sentence.
            let used = state.measuredTokens + state.addedTokens
            return used > contextTokens * 7 / 10 ? .restart : .proceed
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

    // MARK: - Context window

    /// The model starts reading from an empty window that holds `tokens`.
    /// Whatever it saw before is gone, so it has to read files again.
    func beginWindow(tokens: Int) {
        state.withLock { state in
            state.measuredTokens = tokens
            state.addedTokens = 0
            state.idleCalls = 0
            state.windowEdits = 0
            state.seenEdits = 0
            // The prompt of a small project already contains its files.
            state.readLedger =
                AgentPromptBuilder.showsFiles(of: state.workspace, contextTokens: contextTokens)
                ? state.workspace.snapshot().mapValues(Self.digest) : [:]
            state.editing = AgentPromptBuilder.editing(
                of: state.workspace, contextTokens: contextTokens)
            state.shownLines = [:]
            state.outputCharacters = 0
            state.perTool[.readFile] = 0
            state.perTool[.listFiles] = 0
            state.perTool[.searchFiles] = 0
        }
    }

    /// Tokens the engine counted after the model's last step.
    func recordUsage(tokens: Int) {
        state.withLock { state in
            state.measuredTokens = tokens
            state.addedTokens = 0
        }
    }

    var journal: [String] {
        state.withLock { $0.journal }
    }

    /// Tokens a step may take. Files that are written again do not get several
    /// times longer; a model that goes on is repeating itself inside a call,
    /// where nobody sees the text before it ends.
    var rewriteLimit: Int {
        state.withLock { state in
            guard state.rewritesFiles else { return .max }
            let files = state.workspace.snapshot().values.reduce(0) {
                $0 + PromptComposition.estimatedTokens($1)
            }
            return max(2_048, files * 2 + 1_000)
        }
    }

    /// How this window changes files. A project that grows during the turn
    /// keeps the tools the model was shown.
    var editing: AgentEditing {
        state.withLock { $0.editing }
    }

    // MARK: - Workspace access

    var workspace: AgentWorkspace {
        state.withLock { $0.workspace }
    }

    func manifest(glob: String?) -> [AgentFileEntry] {
        let entries = workspace.manifest()
        guard let glob,
            !glob.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return entries }
        return entries.filter {
            AgentTextSearch.matchesGlob($0.path, pattern: glob)
        }
    }

    func resolvedPath(_ path: String) -> String? {
        workspace.resolvedPath(path)
    }

    /// Reading records a hash of the whole file, not of the returned window:
    /// the model may patch any part of a file it has opened.
    func read(_ path: String) throws -> String {
        try state.withLock { state in
            guard let path = state.workspace.resolvedPath(path) else {
                throw AgentRuntimeError.invalidPath
            }
            let content = try state.workspace.read(path)
            state.readLedger[path] = Self.digest(content)
            return content
        }
    }

    /// A read that returned only a STOP instruction did not show the model any
    /// content, so it must not unlock a write.
    func forgetRead(_ path: String) {
        state.withLock { state in
            guard let path = state.workspace.resolvedPath(path) else { return }
            state.readLedger[path] = nil
            state.shownLines[path] = nil
        }
    }

    /// Whether the model already has these lines of the unchanged file.
    func hasShown(_ path: String, lines: ClosedRange<Int>) -> Bool {
        state.withLock { state in
            state.shownLines[path]?.contains {
                $0.lowerBound <= lines.lowerBound && $0.upperBound >= lines.upperBound
            } ?? false
        }
    }

    func markShown(_ path: String, lines: ClosedRange<Int>) {
        state.withLock { $0.shownLines[path, default: []].append(lines) }
    }

    func write(_ path: String, content: String) throws -> MutationOutcome {
        try state.withLock { state in
            guard let path = state.workspace.resolvedPath(path) else {
                throw AgentRuntimeError.invalidPath
            }
            let exists = state.workspace.fileExists(path)
            if exists {
                let current = try state.workspace.read(path)
                // Overwriting its own file needs no second look.
                if current == content {
                    return .unchanged(.alreadyWritten(path))
                }
                try Self.checkRead(path, current: current, in: state)
            } else if let existing = state.workspace.lookalike(of: path),
                state.refusedNames.insert(path).inserted
            {
                throw AgentRuntimeError.lookalike(path: path, existing: existing)
            }

            try state.workspace.write(path, content: content)
            state.recordEdit(of: path, content: content, note: exists ? "Rewrote" : "Created")
            return .changed
        }
    }

    func patch(_ path: String, old: String, new: String) throws -> MutationOutcome {
        try state.withLock { state in
            guard let path = state.workspace.resolvedPath(path) else {
                throw AgentRuntimeError.invalidPath
            }
            let mutationKey =
                "patch|\(path)|\(Self.digest(old))|\(Self.digest(new))"
            guard !state.appliedMutations.contains(mutationKey) else {
                return .unchanged(.alreadyApplied(path))
            }

            let current = try state.workspace.read(path)
            try Self.checkRead(path, current: current, in: state)

            try state.workspace.patch(path, old: old, new: new)
            let updated = try state.workspace.read(path)
            guard updated != current else { throw AgentRuntimeError.samePatch(path) }
            state.recordEdit(of: path, content: updated, note: "Patched")
            state.appliedMutations.insert(mutationKey)
            return .changed
        }
    }

    func delete(_ path: String) throws -> String {
        try state.withLock { state in
            guard let path = state.workspace.resolvedPath(path) else {
                throw AgentRuntimeError.invalidPath
            }
            try state.workspace.delete(path)
            state.readLedger[path] = nil
            state.shownLines[path] = nil
            state.journal.append("Deleted \(path)")
            state.windowEdits += 1
            return path
        }
    }

    private static func checkRead(
        _ path: String, current: String, in state: State
    ) throws {
        guard let recorded = state.readLedger[path] else {
            throw AgentRuntimeError.notRead(path)
        }
        guard recorded == digest(current) else {
            throw AgentRuntimeError.stale(path)
        }
    }

    func search(_ query: String, prefix: String? = nil) -> [AgentSearchHit] {
        workspace.search(query, prefix: prefix)
    }

    func snapshot() -> [String: String] {
        workspace.snapshot()
    }

    /// The app worked before the turn and does not work with its edits.
    var brokeTheApp: Bool {
        state.withLock { $0.brokeTheApp }
    }

    func markAppAsBroken() {
        state.withLock { $0.brokeTheApp = true }
    }

    /// The project before the turn.
    var baselineProject: MiniAppProject {
        Self.project(state.withLock { $0.baseline })
    }

    var hasChanges: Bool {
        state.withLock { $0.workspace.snapshot() != $0.baseline }
    }

    /// The project as it would be with the staged edits.
    var stagedProject: MiniAppProject {
        Self.project(snapshot())
    }

    private static func project(_ files: [String: String]) -> MiniAppProject {
        MiniAppProject(
            files: files.sorted { $0.key < $1.key }
                .compactMap { MiniAppFile(path: $0.key, content: $0.value) })
    }

    /// Problems in the staged project that were not there before the turn.
    /// Empty while nothing was changed.
    func newProblems() -> [AgentProblem] {
        let (files, baseline, known) = state.withLock {
            ($0.workspace.snapshot(), $0.baseline, $0.knownProblems)
        }
        guard files != baseline else { return [] }
        return AgentCodeCheck.problems(in: files).filter { !known.contains($0.identity) }
    }

    /// Only contents that differ from the turn's baseline are committed.
    func result() -> AgentRunResult {
        let (current, baseline) = state.withLock { ($0.workspace.snapshot(), $0.baseline) }
        return AgentRunResult(baseline: baseline, current: current)
    }

    // MARK: - Helpers

    fileprivate static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

nonisolated extension AgentRunContext.State {
    /// The model wrote this content, so it knows the file; line numbers it saw
    /// earlier are off now.
    fileprivate mutating func recordEdit(of path: String, content: String, note: String) {
        windowEdits += 1
        readLedger[path] = AgentRunContext.digest(content)
        shownLines[path] = nil
        let line = "\(note) \(path)"
        if journal.last != line { journal.append(line) }
    }
}
