import Foundation

/// An e-book (`.epub`): web pages in the order of the spine.
nonisolated enum EPUBBook {
    static func read(_ archive: ZipArchive, title: String) throws -> ExtractedDocument? {
        guard let container = try archive.contents(of: "META-INF/container.xml"),
            let package = XMLTree.parse(container)?.descendants("rootfile").first?
                .attributes["full-path"],
            let data = try archive.contents(of: package), let root = XMLTree.parse(data)
        else { return nil }
        // Books with copy protection keep their text encrypted.
        if let rights = try archive.contents(of: "META-INF/encryption.xml"),
            XMLTree.parse(rights)?.descendants("CipherReference").contains(where: {
                ["html", "xhtml", "htm"].contains(
                    ($0.attributes["URI"] as NSString?)?.pathExtension.lowercased())
            }) == true
        {
            throw NotebookIngestionError.locked(title)
        }

        let folder = (package as NSString).deletingLastPathComponent
        var files: [String: String] = [:]
        for item in root.first("manifest")?.all("item") ?? [] {
            guard let id = item.attributes["id"], let path = item.attributes["href"],
                item.attributes["properties"]?.contains("nav") != true
            else { continue }
            files[id] = OfficeDocument.resolve(path.removingPercentEncoding ?? path, in: folder)
        }

        var blocks: [SourceBlock] = []
        for item in root.first("spine")?.all("itemref") ?? [] {
            guard item.attributes["linear"] != "no",
                let path = item.attributes["idref"].flatMap({ files[$0] }),
                let data = try archive.contents(of: path),
                let html = FileTextExtractor.decode(data)
            else { continue }
            blocks += TextStructureParser.parse(HTMLStructure.markdown(from: html), isMarkdown: true)
        }
        let name = root.first("metadata")?.first("title")?.text
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ExtractedDocument(title: name.isEmpty ? title : name, blocks: blocks)
    }
}
