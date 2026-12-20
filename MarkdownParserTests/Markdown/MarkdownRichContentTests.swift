import Testing

@testable import LamoMLX

@MainActor
struct MarkdownRichContentTests {

    // MARK: - Mixed lists

    @Test func bulletsNestedUnderNumberedStepsStayOneList() {
        let blocks = MarkdownParser.parse(
            "1. **Шаг**\n   - деталь\n   - ещё\n2. Второй шаг\n   1. вложенный")
        #expect(blocks.count == 1)
        guard case .numberedList(let items)? = blocks.first?.kind else {
            Issue.record("Expected one numbered list")
            return
        }
        #expect(items.map(\.depth) == [0, 1, 1, 0, 1])
        #expect(items.map(\.number) == [1, nil, nil, 2, 1])
    }

    @Test func topLevelListOfAnotherKindStartsANewList() {
        let blocks = MarkdownParser.parse("1. one\n2. two\n- bullet")
        #expect(blocks.count == 2)
    }

    @Test func indentedParagraphAfterBlankLineBelongsToTheItem() {
        let blocks = MarkdownParser.parse("1. Первый\n\n   Пояснение\n2. Второй")
        #expect(blocks.count == 1)
        guard case .numberedList(let items)? = blocks.first?.kind else {
            Issue.record("Expected one numbered list")
            return
        }
        #expect(items.map(\.text) == ["Первый\nПояснение", "Второй"])
    }

    @Test func mixedListStaysWholeWhileStreaming() {
        let cache = MarkdownParseCache()
        _ = cache.blocks(for: "1. one\n\n   - nested\n\n")
        let blocks = cache.blocks(for: "1. one\n\n   - nested\n\n2. two")
        #expect(blocks.count == 1)
        guard case .numberedList(let items)? = blocks.first?.kind else {
            Issue.record("Expected one numbered list")
            return
        }
        #expect(items.map(\.number) == [1, nil, 2])
    }

    // MARK: - Callouts

    @Test func githubAlertBecomesCallout() {
        let blocks = MarkdownParser.parse("> [!WARNING]\n> Не трогайте провод.")
        guard case .callout(let kind, let title, let text)? = blocks.first?.kind else {
            Issue.record("Expected a callout")
            return
        }
        #expect(kind == .warning)
        #expect(title == nil)
        #expect(text == "Не трогайте провод.")
    }

    @Test func calloutKeepsCustomTitle() {
        let blocks = MarkdownParser.parse("> [!tip] Быстрый способ\n> Нажмите ⌘K")
        guard case .callout(let kind, let title, _)? = blocks.first?.kind else {
            Issue.record("Expected a callout")
            return
        }
        #expect(kind == .tip)
        #expect(title == "Быстрый способ")
    }

    @Test func unknownAlertStaysAQuote() {
        let blocks = MarkdownParser.parse("> [!FOO]\n> text")
        guard case .quote? = blocks.first?.kind else {
            Issue.record("Expected a quote")
            return
        }
    }

    // MARK: - Display math

    @Test func displayMathBlocksAreRecognized() {
        let blocks = MarkdownParser.parse(
            "Формула:\n$$\nE = mc^2\n$$\nи ещё\n\\[ a^2 + b^2 = c^2 \\]")
        let math = blocks.compactMap { block -> String? in
            guard case .math(let latex) = block.kind else { return nil }
            return latex
        }
        #expect(math == ["E = mc^2", "a^2 + b^2 = c^2"])
        #expect(blocks.count == 4)
    }

    @Test func unclosedDisplayMathRunsToTheEnd() {
        let blocks = MarkdownParser.parse("$$\n\\frac{1}{2}")
        guard case .math(let latex)? = blocks.first?.kind else {
            Issue.record("Expected math")
            return
        }
        #expect(latex == "\\frac{1}{2}")
    }

    @Test func moneyIsNotDisplayMath() {
        let blocks = MarkdownParser.parse("$$100 за час")
        guard case .paragraph? = blocks.first?.kind else {
            Issue.record("Expected a paragraph")
            return
        }
    }

    @Test func displayMathStaysWholeWhileStreaming() {
        let cache = MarkdownParseCache()
        _ = cache.blocks(for: "$$\nx = 1\n\n")
        let blocks = cache.blocks(for: "$$\nx = 1\n\ny = 2\n$$\n\nПосле")
        #expect(blocks.count == 2)
        guard case .math(let latex)? = blocks.first?.kind else {
            Issue.record("Expected math first")
            return
        }
        #expect(latex.contains("x = 1") && latex.contains("y = 2"))
    }

    // MARK: - LaTeX rendering

    @Test func latexBecomesReadableUnicode() {
        #expect(MarkdownMath.render("x^2 + y^{2} = z_1") == "x² + y² = z₁")
        #expect(MarkdownMath.render("\\frac{a+b}{2}") == "(a+b)/2")
        #expect(MarkdownMath.render("\\frac{1}{2}") == "½")
        #expect(MarkdownMath.render("\\sqrt{x+1} \\cdot \\pi") == "√(x+1) · π")
        #expect(MarkdownMath.render("\\alpha \\leq \\beta \\to \\infty") == "α ≤ β → ∞")
        #expect(MarkdownMath.render("90^\\circ") == "90°")
        #expect(MarkdownMath.render("\\text{скорость} = \\dfrac{s}{t}") == "скорость = s/t")
        #expect(MarkdownMath.render("\\left( x \\right)") == "( x )")
        #expect(MarkdownMath.render("\\mathbb{R}") == "ℝ")
        #expect(MarkdownMath.render("x_{1,2}") == "x₁,₂")
    }

    @Test func unmappableScriptsFallBackToCarets() {
        #expect(MarkdownMath.render("x^{q}") == "x^q")
        #expect(MarkdownMath.render("a_{\\text{max}}") == "aₘₐₓ")
    }

    // MARK: - Inline source

    @Test func inlineLatexIsRendered() {
        let attributed = MarkdownInline.attributed("Площадь \\(\\pi r^2\\) и $a_1 + b$")
        #expect(String(attributed.characters) == "Площадь π r² и a₁ + b")
    }

    @Test func moneyIsNotInlineMath() {
        let text = "Стоит $5 или $10 за штуку"
        #expect(String(MarkdownInline.attributed(text).characters) == text)
    }

    @Test func inlineMathIsNotParsedInsideCode() {
        let attributed = MarkdownInline.attributed("`$x^2$` и $x^2$")
        #expect(String(attributed.characters) == "$x^2$ и x²")
    }

    @Test func simpleHTMLTagsBecomeMarkdown() {
        let attributed = MarkdownInline.attributed("one<br>two <b>bold</b> H<sub>2</sub>O")
        #expect(String(attributed.characters) == "one\ntwo bold H₂O")
        #expect(attributed.runs.contains {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        })
    }

    @Test func comparisonsAreNotTags() {
        let text = "если a < b и c > d"
        #expect(String(MarkdownInline.attributed(text).characters) == text)
    }

    // MARK: - Streaming repair

    @Test func streamingClosesOpenBold() {
        #expect(MarkdownInlineSource.closingOpenDelimiters("Это **важ") == "Это **важ**")
        #expect(MarkdownInlineSource.closingOpenDelimiters("Это **") == "Это")
        #expect(MarkdownInlineSource.closingOpenDelimiters("**a** и **b") == "**a** и **b**")
    }

    @Test func streamingClosesOpenCode() {
        #expect(MarkdownInlineSource.closingOpenDelimiters("вызов `fo") == "вызов `fo`")
        #expect(MarkdownInlineSource.closingOpenDelimiters("вызов `") == "вызов")
        #expect(MarkdownInlineSource.closingOpenDelimiters("`**` **x") == "`**` **x**")
    }

    @Test func streamingHidesHalfWrittenLink() {
        #expect(
            MarkdownInlineSource.closingOpenDelimiters("См. [документацию](https://exa")
                == "См. документацию")
    }

    @Test func balancedTextIsUntouched() {
        let text = "**a** `b` ~~c~~ [d](https://e.com) 2 * 3"
        #expect(MarkdownInlineSource.closingOpenDelimiters(text) == text)
    }
}
