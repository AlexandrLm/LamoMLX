import Foundation
import FoundationModels
import MLXLMCommon
import Synchronization

/// One of the app's network tools as the system model calls it. The
/// description and the arguments come from the same `ToolSpec` the MLX models
/// read, so a tool is described in one place.
nonisolated struct SystemModelTool: FoundationModels.Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    private let relay: SystemToolRelay

    nonisolated enum SpecError: Error {
        case unreadable
    }

    init(_ spec: ToolSpec, relay: SystemToolRelay) throws {
        guard let function = spec["function"] as? [String: any Sendable],
            let name = function["name"] as? String,
            let description = function["description"] as? String
        else { throw SpecError.unreadable }
        self.name = name
        self.description = description
        self.relay = relay
        parameters = try Self.schema(
            name: name, function["parameters"] as? [String: any Sendable] ?? [:])
    }

    @concurrent
    func call(arguments: GeneratedContent) async throws -> String {
        try await relay.call(
            ToolCall(
                function: ToolCall.Function(
                    name: name, arguments: Self.arguments(fromJSON: arguments.jsonString))))
    }

    /// An optional argument the model left out comes as null; the tools expect
    /// it to be missing.
    static func arguments(fromJSON json: String) -> [String: JSONValue] {
        let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
        return (decoded ?? [:]).filter { $0.value != .null }
    }

    private static func schema(
        name: String, _ parameters: [String: any Sendable]
    ) throws -> GenerationSchema {
        let properties = parameters["properties"] as? [String: any Sendable] ?? [:]
        let required = Set(parameters["required"] as? [String] ?? [])
        let fields = properties.keys.sorted().map { key in
            let property = properties[key] as? [String: any Sendable] ?? [:]
            return DynamicGenerationSchema.Property(
                name: key,
                description: property["description"] as? String,
                schema: schema(of: property, named: "\(name)_\(key)"),
                isOptional: !required.contains(key))
        }
        return try GenerationSchema(
            root: DynamicGenerationSchema(name: name, properties: fields), dependencies: [])
    }

    private static func schema(
        of property: [String: any Sendable], named name: String
    ) -> DynamicGenerationSchema {
        if let choices = property["enum"] as? [String], !choices.isEmpty {
            return DynamicGenerationSchema(name: name, anyOf: choices)
        }
        return switch property["type"] as? String {
        case "integer": DynamicGenerationSchema(type: Int.self)
        case "number": DynamicGenerationSchema(type: Double.self)
        case "boolean": DynamicGenerationSchema(type: Bool.self)
        default: DynamicGenerationSchema(type: String.self)
        }
    }
}

/// A session gets its tools when it is made, while the limits of a call and
/// the stream it reports to belong to one answer. The relay stands between.
nonisolated final class SystemToolRelay: Sendable {
    typealias Dispatch = @Sendable (ToolCall) async throws -> String

    private struct State {
        var dispatch: Dispatch?
        var calls = 0
        /// The model may call several tools at once; the time is counted once.
        var running = 0
        var runningSince: ContinuousClock.Instant?
        var waited = Duration.zero
    }

    private let state = Mutex(State())

    /// Calls since the answer began.
    var calls: Int { state.withLock { $0.calls } }

    /// How long the model has waited for tools in this answer.
    var waited: Duration { state.withLock { $0.waited } }

    func begin(_ dispatch: Dispatch?) {
        state.withLock { $0 = State(dispatch: dispatch) }
    }

    func call(_ call: ToolCall) async throws -> String {
        let dispatch = state.withLock { state -> Dispatch? in
            state.calls += 1
            if state.running == 0 { state.runningSince = .now }
            state.running += 1
            return state.dispatch
        }
        defer {
            state.withLock { state in
                state.running -= 1
                if state.running == 0, let since = state.runningSince {
                    state.waited += since.duration(to: .now)
                    state.runningSince = nil
                }
            }
        }
        guard let dispatch else {
            return "Tools are switched off. Answer the user without them."
        }
        return try await dispatch(call)
    }
}
