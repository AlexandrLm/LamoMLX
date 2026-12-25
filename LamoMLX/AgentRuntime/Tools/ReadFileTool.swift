import Foundation
import MLXLMCommon

nonisolated enum ReadFileTool {
    struct Input: Codable, Sendable {
        let path: String
        let startLine: Int?
        let lineCount: Int?
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.readFile.rawValue,
        description:
            "Read a window of lines from one text file. Always call this before "
            + "changing a file. Use start_line and line_count to page through "
            + "large files instead of requesting everything.",
        parameters: [
            .required(
                "path", type: .string,
                description: "Relative path inside the project, such as app.js."),
            .optional(
                "start_line", type: .string,
                description: "First line to return, 1-based. Defaults to 1."),
            .optional(
                "line_count", type: .string,
                description: "How many lines to return. Defaults to 80, maximum 160."),
        ],
        handler: { _ in "" }
    )

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let arguments = AgentToolArguments(call: call)
        let requestedPath = try arguments.required("path")
        let content = try context.read(requestedPath)
        let path = context.resolvedPath(requestedPath) ?? requestedPath
        let lines = AgentFileEntry.lines(in: content)

        guard !lines.isEmpty else {
            let text = "File \(path) is empty (0 lines). Write content with write_file."
            return output(text, path: path, context: context)
        }

        let total = lines.count
        let start = max(1, arguments.integer("start_line") ?? 1)
        let requestedCount =
            arguments.integer("line_count")
            ?? context.policy.defaultReadLines
        let count = min(max(1, requestedCount), context.policy.maxReadLines)
        let end = min(total, start + count - 1)

        guard start <= total else {
            context.forgetRead(path)
            let text =
                "File \(path) has \(total) lines; start_line \(start) is past the end. "
                + "Call read_file with a smaller start_line."
            return output(text, path: path, context: context)
        }

        // Reading the same lines again fills the window and teaches nothing.
        guard !context.hasShown(path, lines: start...end) else {
            return .stop(.alreadyRead(path: path, lines: start...end))
        }

        let header =
            "[FILE \(path) · \(total) lines · "
            + (start == end ? "read line \(start)" : "read lines \(start)–\(end)")
            + "]"
        let footer = "[END \(path)]"
        let budget = min(
            context.policy.maxReadCharacters,
            context.remainingOutputCharacters)
        guard budget > header.count + footer.count + 160 else {
            context.forgetRead(path)
            return .stop(.outputLimitReached)
        }

        let width = String(end).count
        let reserve = footer.count + 100
        var body = ""
        var last = start - 1
        var truncated = false

        for number in start...end {
            let numberText = String(number)
            let prefix =
                String(repeating: " ", count: max(0, width - numberText.count))
                + numberText + "| "
            let available =
                budget - header.count - body.count - prefix.count - reserve
            guard available > 8 else {
                truncated = true
                break
            }

            var line = ToolDataBoundary.neutralizeTemplateTokens(lines[number - 1])
            if line.count > available {
                line = String(line.prefix(max(0, available - 1))) + "…"
                body += prefix + line + "\n"
                last = number
                truncated = true
                break
            }

            body += prefix + line + "\n"
            last = number
        }

        let note: String
        if truncated, last < end {
            note =
                "\n[TRUNCATED: call read_file with start_line=\(last + 1) "
                + "for the rest.]"
        } else if truncated {
            note = "\n[TRUNCATED: this line is longer than the read limit.]"
        } else {
            note = ""
        }

        let text = header + "\n" + body + note + "\n" + footer
        let outcome = output(text, path: path, context: context)
        if outcome.isProductive, last >= start {
            context.markShown(path, lines: start...last)
        }
        return outcome
    }

    private static func output(
        _ text: String,
        path: String,
        context: AgentRunContext
    ) -> AgentToolOutcome {
        guard context.consumeOutput(text.count) else {
            context.forgetRead(path)
            return .stop(.outputLimitReached)
        }
        return AgentToolOutcome(text: text, detailSuffix: path)
    }
}
