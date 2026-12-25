import Foundation
import os

// MARK: - Sources

extension NotebookController {
    /// Adds things that came from outside the window (Shortcuts, the share
    /// sheet) to any notebook, open or not. What is already there is skipped.
    /// Returns how many sources were added; throws when none could be.
    @discardableResult
    func add(_ items: [SharedItem], to notebookID: UUID) throws -> Int {
        guard let database, notebooks.contains(where: { $0.id == notebookID }) else {
            throw NotebookSharingError.missingNotebook
        }
        var added = 0
        var failure: (any Error)?
        for item in items {
            do {
                let source: NotebookSource
                switch item {
                case .file(let url):
                    source = try SourceImporter.importFile(
                        url, notebookID: notebookID, database: database)
                case .link(let link):
                    source = try SourceImporter.importLink(
                        link, notebookID: notebookID, database: database)
                case .text(let text):
                    source = try SourceImporter.importText(
                        text, title: SharedItem.title(for: text), notebookID: notebookID,
                        database: database)
                }
                added += 1
                if notebookID == currentID { sources.append(source) }
                Task { await ingestor?.enqueue(source.id) }
            } catch {
                failure = error
            }
        }
        if let failure {
            guard added > 0 else { throw failure }
            showNotice(failure.localizedDescription)
        }
        if let index = notebooks.firstIndex(where: { $0.id == notebookID }) {
            notebooks[index].updatedAt = Date()
            save { try $0.update(notebooks[index]) }
        }
        return added
    }

    func addFiles(_ urls: [URL]) {
        guard let database, let notebookID = currentID else { return }
        for url in urls {
            do {
                let source = try SourceImporter.importFile(
                    url, notebookID: notebookID, database: database)
                sources.append(source)
                Task { await ingestor?.enqueue(source.id) }
            } catch {
                showNotice(error.localizedDescription)
            }
        }
        touch()
    }

    func addLink(_ string: String) {
        guard let database, let notebookID = currentID else { return }
        do {
            let source = try SourceImporter.importLink(
                string, notebookID: notebookID, database: database)
            sources.append(source)
            Task { await ingestor?.enqueue(source.id) }
            touch()
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func addText(title: String, text: String) {
        guard let database, let notebookID = currentID else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let source = try SourceImporter.importText(
                text, title: name.isEmpty ? String(localized: "Текст") : name,
                notebookID: notebookID, database: database)
            sources.append(source)
            Task { await ingestor?.enqueue(source.id) }
            touch()
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func deleteSource(_ source: NotebookSource) {
        guard let database else { return }
        sources.removeAll { $0.id == source.id }
        Task {
            await ingestor?.cancel(source.id)
            await enricher?.cancel(source.id)
            await vectorIndex?.invalidate(sourceID: source.id)
            save { try $0.deleteSource(source) }
            await chat.engine.resetGroundedSession()
        }
    }

    func retrySource(_ source: NotebookSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index].status = .queued
        sources[index].error = nil
        save { try $0.updateStatus(source.id, status: .queued) }
        Task { await ingestor?.enqueue(source.id) }
    }

    func renameSource(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sources.firstIndex(where: { $0.id == id }),
            sources[index].title != trimmed
        else { return }
        sources[index].title = trimmed
        sources[index].hasOwnTitle = true
        save { try $0.renameSource(id, to: trimmed) }
        // The titles are part of the text the model has already read.
        Task { await chat.engine.resetGroundedSession() }
    }

    /// Downloads the page again. The saved copy stays until the new one is
    /// here: a site that is offline must not cost the user the source.
    func refreshPage(_ source: NotebookSource) {
        guard source.kind == .web, let ingestor,
            let index = sources.firstIndex(where: { $0.id == source.id })
        else { return }
        sources[index].status = .extracting
        sources[index].progress = 0
        Task {
            do {
                try await ingestor.refreshPage(source.id)
            } catch {
                if let stored = database?.attempt({ try $0.fetchSource(source.id) }) ?? nil {
                    handle(.updated(stored))
                }
                showNotice(
                    String(localized: "Страница не обновилась: \(error.localizedDescription)"))
            }
        }
    }

    /// The next answers use this source alone.
    func selectOnly(_ id: UUID) {
        guard let notebookID = currentID else { return }
        for index in sources.indices { sources[index].isSelected = sources[index].id == id }
        save {
            try $0.setAllSelected(notebookID: notebookID, false)
            try $0.setSelected(id, true)
        }
    }

    /// Photos and scans arrive as data; the importer wants a file with a name.
    func addData(_ items: [Data], name: String, fileExtension: String) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var urls: [URL] = []
            for (index, data) in items.enumerated() {
                let title = items.count == 1 ? name : "\(name) \(index + 1)"
                let url = folder.appendingPathComponent(title)
                    .appendingPathExtension(fileExtension)
                try data.write(to: url)
                urls.append(url)
            }
            addFiles(urls)
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func toggleSource(_ id: UUID) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[index].isSelected.toggle()
        save { try $0.setSelected(id, sources[index].isSelected) }
    }

    func selectAllSources(_ selected: Bool) {
        guard let notebookID = currentID else { return }
        for index in sources.indices { sources[index].isSelected = selected }
        save { try $0.setAllSelected(notebookID: notebookID, selected) }
    }

    func sections(of source: NotebookSource) async -> [SourceSection] {
        guard let database else { return [] }
        return await Self.readSections(source.id, database: database)
    }

    func fileURL(for source: NotebookSource) -> URL? {
        database?.fileURL(for: source)
    }

    func handle(_ event: IngestionEvent) {
        let source: NotebookSource
        switch event {
        case .updated(let value), .failed(let value):
            source = value
        case .ready(let value):
            source = value
            Task { await chat.engine.resetGroundedSession() }
            enqueueGuide(for: value)
        }
        guard source.notebookID == currentID,
            let index = sources.firstIndex(where: { $0.id == source.id })
        else { return }
        var updated = source
        // The checkbox is the user's; a pipeline snapshot must not undo it.
        updated.isSelected = sources[index].isSelected
        sources[index] = updated
    }
}
