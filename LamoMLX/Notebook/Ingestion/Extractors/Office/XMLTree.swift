import Foundation

/// A parsed XML element. Names lose their namespace prefix: `w:p` and `p` are
/// the same element for the readers of office files.
nonisolated final class XMLTree {
    let name: String
    let attributes: [String: String]
    /// Text between the elements is kept in place, as children named `#text`.
    private(set) var children: [XMLTree] = []
    private var characters = ""

    fileprivate init(name: String, attributes: [String: String] = [:], characters: String = "") {
        self.name = name
        self.attributes = attributes
        self.characters = characters
    }

    /// Text of the element itself, without its child elements.
    var text: String {
        name == "#text"
            ? characters : children.filter { $0.name == "#text" }.map(\.characters).joined()
    }

    static func parse(_ data: Data) -> XMLTree? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }
        return builder.root
    }

    func first(_ name: String) -> XMLTree? { children.first { $0.name == name } }

    func all(_ name: String) -> [XMLTree] { children.filter { $0.name == name } }

    /// Follows direct children: `at("pPr", "pStyle")`.
    func at(_ path: String...) -> XMLTree? {
        var node: XMLTree? = self
        for name in path { node = node?.first(name) }
        return node
    }

    /// Every descendant with this name, in document order.
    func descendants(_ name: String) -> [XMLTree] {
        var result: [XMLTree] = []
        for child in children {
            if child.name == name { result.append(child) }
            result.append(contentsOf: child.descendants(name))
        }
        return result
    }

    /// The value of `w:val`, which most Word properties use.
    var value: String? { attributes["val"] }

    private nonisolated final class Builder: NSObject, XMLParserDelegate {
        /// Real files nest about thirty levels; the readers are recursive.
        static let maxDepth = 200

        var root: XMLTree?
        private var stack: [XMLTree] = []

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            guard stack.count < Self.maxDepth else { return parser.abortParsing() }
            var plain: [String: String] = [:]
            for (key, value) in attributes {
                let name = Self.local(key)
                // `r:id` must not replace `id`.
                if plain[name] == nil || key == name { plain[name] = value }
                if key != name { plain[key] = value }
            }
            let node = XMLTree(name: Self.local(elementName), attributes: plain)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
            qualifiedName: String?
        ) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard let parent = stack.last else { return }
            if let last = parent.children.last, last.name == "#text" {
                last.characters += string
            } else if !string.contains("\n")
                || string.contains(where: { !$0.isWhitespace })
            {
                // Line breaks alone are the layout of the file itself.
                parent.children.append(XMLTree(name: "#text", characters: string))
            }
        }

        private static func local(_ name: String) -> String {
            name.firstIndex(of: ":").map { String(name[name.index(after: $0)...]) } ?? name
        }
    }
}
