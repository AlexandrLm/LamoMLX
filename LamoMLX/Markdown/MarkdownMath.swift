import Foundation

/// Turns the LaTeX that chat models write into readable Unicode text.
///
/// There is no TeX engine on device, and a full one would be overkill for chat
/// answers. Models mostly emit short formulas: Greek letters, operators,
/// fractions, roots, powers and indices. Those map well to Unicode, so
/// `\frac{a+b}{2} \cdot x^{2}` reads as `(a + b)/2 · x²` instead of raw TeX.
/// Anything unknown degrades to its command name, never to an error.
enum MarkdownMath {
    static func render(_ latex: String) -> String {
        var converter = Converter(latex)
        let output = converter.sequence(until: nil)
        return tidy(output)
    }

    /// Collapses the spacing the conversion leaves behind, line by line.
    private static func tidy(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                line
                    .split(separator: " ", omittingEmptySubsequences: true)
                    .joined(separator: " ")
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    // MARK: - Converter

    private struct Converter {
        let characters: [Character]
        var position = 0

        init(_ source: String) {
            characters = Array(source)
        }

        var isAtEnd: Bool { position >= characters.count }

        mutating func sequence(until closer: Character?) -> String {
            var output = ""
            while !isAtEnd {
                let character = characters[position]

                if let closer, character == closer {
                    position += 1
                    return output
                }

                switch character {
                case "\\":
                    output += command()
                case "{":
                    position += 1
                    output += sequence(until: "}")
                case "}":
                    // A stray closing brace: drop it.
                    position += 1
                case "^":
                    position += 1
                    output += MarkdownMath.superscript(argument())
                case "_":
                    position += 1
                    output += MarkdownMath.subscript(argument())
                case "&":
                    // Alignment points in `aligned` and matrices.
                    position += 1
                    output += " "
                case "~":
                    position += 1
                    output += " "
                case "'":
                    position += 1
                    output += "′"
                case "-":
                    position += 1
                    output += "−"
                case "*":
                    position += 1
                    output += "∗"
                case "\n", "\t":
                    position += 1
                    output += " "
                default:
                    position += 1
                    output.append(character)
                }
            }
            return output
        }

        /// One argument: a `{group}`, a command or a single character.
        mutating func argument() -> String {
            skipSpaces()
            guard !isAtEnd else { return "" }
            let character = characters[position]
            switch character {
            case "{":
                position += 1
                return sequence(until: "}")
            case "\\":
                return command()
            default:
                position += 1
                return String(character)
            }
        }

        /// `[n]` right after `\sqrt`.
        mutating func optionalArgument() -> String? {
            skipSpaces()
            guard !isAtEnd, characters[position] == "[" else { return nil }
            position += 1
            return sequence(until: "]")
        }

        mutating func skipSpaces() {
            while !isAtEnd, characters[position] == " " {
                position += 1
            }
        }

        mutating func name() -> String {
            var name = ""
            while !isAtEnd, characters[position].isLetter, characters[position].isASCII {
                name.append(characters[position])
                position += 1
            }
            return name
        }

        mutating func command() -> String {
            position += 1  // the backslash
            guard !isAtEnd else { return "" }

            let first = characters[position]
            guard first.isLetter, first.isASCII else {
                position += 1
                switch first {
                case "\\": return "\n"
                case ",", ":", ";", " ": return " "
                case "!": return ""
                case "|": return "‖"
                case "{", "}", "%", "$", "&", "#", "_": return String(first)
                default: return String(first)
                }
            }

            let command = name()
            switch command {
            case "frac", "dfrac", "tfrac", "cfrac":
                let numerator = argument()
                let denominator = argument()
                return MarkdownMath.fraction(numerator, denominator)

            case "binom", "dbinom", "tbinom":
                let n = argument()
                let k = argument()
                return "C(\(n), \(k))"

            case "sqrt":
                let index = optionalArgument()
                let radicand = MarkdownMath.grouped(argument())
                switch index {
                case "3"?: return "∛" + radicand
                case "4"?: return "∜" + radicand
                case let index?: return MarkdownMath.superscript(index) + "√" + radicand
                case nil: return "√" + radicand
                }

            case "text", "textrm", "textbf", "textit", "textsf", "texttt", "textnormal",
                "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal", "mathscr",
                "boldsymbol", "bm", "operatorname", "mbox", "boxed", "underbrace",
                "overbrace", "emph":
                return argument()

            case "mathbb":
                return MarkdownMath.doubleStruck(argument())

            case "hat", "widehat": return MarkdownMath.combining(argument(), "\u{0302}")
            case "bar": return MarkdownMath.combining(argument(), "\u{0304}")
            case "overline": return MarkdownMath.combiningEach(argument(), "\u{0305}")
            case "underline": return MarkdownMath.combiningEach(argument(), "\u{0332}")
            case "vec", "overrightarrow": return MarkdownMath.combining(argument(), "\u{20D7}")
            case "dot": return MarkdownMath.combining(argument(), "\u{0307}")
            case "ddot": return MarkdownMath.combining(argument(), "\u{0308}")
            case "tilde", "widetilde": return MarkdownMath.combining(argument(), "\u{0303}")

            case "left", "right", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr",
                "big", "Big", "bigg", "Bigg", "middle":
                // `\left.` is an invisible delimiter.
                skipSpaces()
                if !isAtEnd, characters[position] == "." {
                    position += 1
                }
                return ""

            case "begin":
                let environment = argument()
                if environment == "array" || environment == "tabular" {
                    _ = argument()
                }
                return ""

            case "end":
                _ = argument()
                return ""

            case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits",
                "nonumber", "notag", "label", "tag":
                if command == "label" || command == "tag" {
                    _ = argument()
                }
                return ""

            case "quad": return "  "
            case "qquad": return "    "

            case "pmod":
                return " (mod \(argument()))"
            case "bmod", "mod":
                return " mod "

            default:
                // Function names (`\sin`, `\log`) and unknown commands read
                // fine as plain words.
                return MarkdownMath.symbols[command] ?? command
            }
        }
    }

    // MARK: - Pieces

    /// `a/b` for simple operands, parentheses around compound ones.
    static func fraction(_ numerator: String, _ denominator: String) -> String {
        let top = numerator.trimmingCharacters(in: .whitespaces)
        let bottom = denominator.trimmingCharacters(in: .whitespaces)
        if let vulgar = vulgarFractions["\(top)/\(bottom)"] {
            return vulgar
        }
        return grouped(top) + "/" + grouped(bottom)
    }

    /// Wraps compound expressions in parentheses so `/` and `√` bind the way
    /// the formula meant.
    static func grouped(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 1 else { return trimmed }
        if trimmed.first == "(", trimmed.last == ")" { return trimmed }
        let isCompound = trimmed.contains { " +−-±·×/=,".contains($0) }
        return isCompound ? "(\(trimmed))" : trimmed
    }

    static func superscript(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch trimmed {
        case "∘", "\\circ": return "°"
        case "′", "′′", "′′′": return trimmed
        case "": return ""
        default: break
        }
        if let mapped = map(trimmed, superscripts) {
            return mapped
        }
        return trimmed.count == 1 ? "^" + trimmed : "^(\(trimmed))"
    }

    static func `subscript`(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if let mapped = map(trimmed, subscripts) {
            return mapped
        }
        return trimmed.count == 1 ? "_" + trimmed : "_(\(trimmed))"
    }

    private static func map(_ text: String, _ table: [Character: Character]) -> String? {
        var output = ""
        for character in text where character != " " {
            guard let mapped = table[character] else { return nil }
            output.append(mapped)
        }
        return output
    }

    static func combining(_ text: String, _ mark: Character) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 1 else {
            return combiningEach(trimmed, mark)
        }
        return trimmed + String(mark)
    }

    static func combiningEach(_ text: String, _ mark: Character) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .map { String($0) + String(mark) }
            .joined()
    }

    static func doubleStruck(_ text: String) -> String {
        let table: [Character: Character] = [
            "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "P": "ℙ", "H": "ℍ",
            "E": "𝔼", "1": "𝟙",
        ]
        return String(text.map { table[$0] ?? $0 })
    }

    // MARK: - Tables

    static let vulgarFractions: [String: String] = [
        "1/2": "½", "1/3": "⅓", "2/3": "⅔", "1/4": "¼", "3/4": "¾",
        "1/5": "⅕", "1/6": "⅙", "1/8": "⅛",
    ]

    static let symbols: [String: String] = [
        // Greek, lowercase
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "φ",
        "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Greek, uppercase
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ",
        "Omega": "Ω",
        // Operators
        "times": "×", "cdot": "·", "cdotp": "·", "div": "÷", "pm": "±", "mp": "∓",
        "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "•", "oplus": "⊕",
        "otimes": "⊗", "odot": "⊙",
        // Relations
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅",
        "propto": "∝", "ll": "≪", "gg": "≫", "leqslant": "⩽", "geqslant": "⩾",
        "prec": "≺", "succ": "≻", "perp": "⊥", "parallel": "∥", "mid": "∣",
        "nmid": "∤", "vdash": "⊢", "models": "⊨", "coloneqq": "≔", "doteq": "≐",
        // Arrows
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←",
        "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "Leftrightarrow": "⇔", "implies": "⇒", "impliedby": "⇐", "iff": "⇔",
        "mapsto": "↦", "longrightarrow": "⟶", "longleftarrow": "⟵",
        "Longrightarrow": "⟹", "Longleftrightarrow": "⟺", "uparrow": "↑",
        "downarrow": "↓", "nearrow": "↗", "searrow": "↘", "rightleftharpoons": "⇌",
        // Big operators and calculus
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬",
        "iiint": "∭", "oint": "∮", "partial": "∂", "nabla": "∇", "infty": "∞",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁",
        // Logic and sets
        "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬",
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨", "in": "∈",
        "notin": "∉", "ni": "∋", "subset": "⊂", "subseteq": "⊆", "supset": "⊃",
        "supseteq": "⊇", "cup": "∪", "cap": "∩", "setminus": "∖",
        "emptyset": "∅", "varnothing": "∅", "therefore": "∴", "because": "∵",
        "top": "⊤", "bot": "⊥",
        // Delimiters
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋",
        "lceil": "⌈", "rceil": "⌉", "lvert": "|", "rvert": "|", "vert": "|",
        "lVert": "‖", "rVert": "‖", "Vert": "‖", "lbrace": "{", "rbrace": "}",
        "{": "{", "}": "}",
        // Dots and misc
        "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
        "prime": "′", "angle": "∠", "triangle": "△", "square": "□", "degree": "°",
        "hbar": "ħ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘",
        "checkmark": "✓", "dagger": "†", "S": "§", "P": "¶", "%": "%",
        "colon": ":", "lt": "<", "gt": ">",
    ]

    static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶",
        "7": "⁷", "8": "⁸", "9": "⁹", "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼",
        "(": "⁽", ")": "⁾", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ",
        "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "i": "ⁱ", "j": "ʲ", "k": "ᵏ", "l": "ˡ",
        "m": "ᵐ", "n": "ⁿ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ",
        "u": "ᵘ", "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ", "A": "ᴬ",
        "B": "ᴮ", "D": "ᴰ", "E": "ᴱ", "G": "ᴳ", "H": "ᴴ", "I": "ᴵ", "J": "ᴶ",
        "K": "ᴷ", "L": "ᴸ", "M": "ᴹ", "N": "ᴺ", "O": "ᴼ", "P": "ᴾ", "R": "ᴿ",
        "T": "ᵀ", "U": "ᵁ", "V": "ⱽ", "W": "ᵂ", "α": "ᵅ", "β": "ᵝ", "γ": "ᵞ",
        "δ": "ᵟ", "ε": "ᵋ", "θ": "ᶿ", "φ": "ᵠ", "χ": "ᵡ", "∗": "*", "′": "′",
        "∞": "∞",
    ]

    static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆",
        "7": "₇", "8": "₈", "9": "₉", "+": "₊", "-": "₋", "−": "₋", "=": "₌",
        "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ",
        "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
        "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ", "β": "ᵦ", "γ": "ᵧ",
        "ρ": "ᵨ", "φ": "ᵩ", "χ": "ᵪ",
        // No subscript comma exists; a plain one keeps `x₁,₂` readable.
        ",": ",",
    ]
}
