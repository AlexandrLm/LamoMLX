import Foundation

extension ChatModel {
    /// The drafter turned on for a family, whether or not it is the family in
    /// use or its files are on device.
    func selectedDraft(familyID: String) -> DraftModel? {
        DraftModel.withID(draftSelection[familyID])
    }

    /// Turns a drafter on, or off with nil. The live session is rebuilt on the
    /// same weights, after the current answer if there is one.
    func selectDraft(_ draft: DraftModel?, familyID: String) {
        guard draftSelection[familyID] != draft?.id else { return }
        draftSelection[familyID] = draft?.id
        DraftSelection.save(draftSelection, defaults: defaults)
        reloadDraft(familyID: familyID)
    }

    /// A drafter has just been downloaded. Nobody downloads one to leave it
    /// off, so it is turned on unless another one already is. A build that is
    /// no longer offered gives way.
    func draftDownloaded(_ draft: DraftModel) {
        if draftSelection[draft.familyID] == draft.id {
            reloadDraft(familyID: draft.familyID)
        } else if selectedDraft(familyID: draft.familyID)?.isOffered != true {
            selectDraft(draft, familyID: draft.familyID)
        }
    }

    /// Turns the drafter off if it is in use, then deletes its files. Another
    /// downloaded drafter of the family takes over.
    func removeDraft(_ draft: DraftModel, library: ModelLibrary) {
        guard !isGenerating, !isBusy else {
            library.errorMessage = String(
                localized: "Дождитесь окончания ответа — модель сейчас занята.")
            return
        }
        do {
            // The weights are read into memory on load, not mapped, so the
            // session may outlive the files until it is rebuilt.
            try library.delete(draft)
        } catch {
            library.errorMessage = error.localizedDescription
            return
        }
        guard draftSelection[draft.familyID] == draft.id else { return }
        selectDraft(
            DraftModel.compatible(withFamily: draft.familyID).first { library.isDownloaded($0) },
            familyID: draft.familyID)
    }

    private func reloadDraft(familyID: String) {
        guard variant.familyID == familyID, isReady else { return }
        settingsNeedApply = true
        applySettingsIfNeeded()
    }
}
