import Testing

@testable import LamoMLX

struct AgentPatchMatcherTests {
    private let file = """
        function add(a, b) {
          const sum = a + b;
          return sum;
        }

        function twice(a) {
          return add(a, a);
        }
        """

    @Test func theExactTextIsReplaced() throws {
        let updated = try replace("return sum;", "return sum + 1;")
        #expect(updated.contains("  return sum + 1;\n}"))
    }

    @Test func lineNumbersFromTheListingAreIgnored() throws {
        let updated = try replace(
            "2|   const sum = a + b;\n3|   return sum;", "2|   return a + b;")
        #expect(updated.hasPrefix("function add(a, b) {\n  return a + b;\n}"))
    }

    @Test func aDoubleEscapedFragmentIsUnderstood() throws {
        let updated = try replace(#"const sum = a + b;\n  return sum;"#, "return a + b;")
        #expect(updated.hasPrefix("function add(a, b) {\n  return a + b;\n}"))
    }

    @Test func aFragmentAtAnotherDepthKeepsTheIndentationOfTheFile() throws {
        let updated = try replace(
            "const sum = a + b;\nreturn sum;", "if (a) {\n  return b;\n}\nreturn a;")
        #expect(
            updated.hasPrefix(
                "function add(a, b) {\n  if (a) {\n    return b;\n  }\n  return a;\n}"))
    }

    @Test func trailingSpacesAndCarriageReturnsDoNotMatter() throws {
        let updated = try AgentPatchMatcher.replacing(
            "one\ntwo", with: "three", in: "one  \r\ntwo\r\nend\r\n"
        ).get()
        #expect(updated == "three\nend\n")
    }

    @Test func anEmptyReplacementDeletesWholeLines() throws {
        let updated = try replace("    const sum = a + b;", "")
        #expect(updated.hasPrefix("function add(a, b) {\n  return sum;\n}"))
    }

    @Test func severalMatchesAreReportedWithTheirLines() {
        #expect(
            AgentPatchMatcher.replacing("a", with: "b", in: "a\nx\na")
                == .failure(.ambiguous(lines: [1, 3])))
    }

    @Test func aFailureNamesTheLineThatWasRecognized() {
        #expect(
            AgentPatchMatcher.replacing(
                "function twice(a) {\n  return 2 * a;", with: "", in: file)
                == .failure(.notFound(nearLine: 6)))
        #expect(
            AgentPatchMatcher.replacing("nothing like it", with: "", in: file)
                == .failure(.notFound(nearLine: nil)))
    }

    private func replace(_ old: String, _ new: String) throws -> String {
        try AgentPatchMatcher.replacing(old, with: new, in: file).get()
    }
}
