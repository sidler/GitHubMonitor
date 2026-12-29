import Foundation

/// What a pull request still needs before it can merge.
extension RefreshController {
    /// Reads it, leaving what is there until the answer has come.
    func loadMergeRequirements(for id: String) {
        guard let service, let item = state.pullRequest(withID: id), item.state == .open else { return }
        requirementsReadFor[id] = item
        if case .loaded = state.mergeRequirements[id] {} else { state.mergeRequirements[id] = .loading }

        accountTask { [weak self] in
            let files = await self?.files(for: id)?.value
            let answer: MergeRequirementsState
            do {
                answer = .loaded(try await service.mergeRequirements(
                    id: id, repository: item.repository, files: files
                ))
            } catch {
                answer = .failed(error.localizedDescription)
            }
            // Of two readings under way, the later one counts.
            guard let self, !Task.isCancelled, requirementsReadFor[id] == item else { return }
            if case .failed(let why) = answer {
                Log.api.error("merge requirements failed: \(why, privacy: .public)")
            }
            state.mergeRequirements[id] = answer
        }
    }

    /// Reads the open pull requests again where something about them has
    /// moved: a check that finished or a review that came in is what
    /// somebody waiting to merge has the pane open for.
    ///
    /// Not on every refresh while checks run: that would be several
    /// requests a minute for each open review, and the row moves when the
    /// checks as a whole do.
    func rereadOpenDetails() {
        let open = Set(state.openedDiffs.map(\.pullRequestID) + [state.inspectedPullRequestID].compactMap { $0 })
        for id in open {
            guard case .loaded = state.pullRequestDetails[id], let read = requirementsReadFor[id],
                let item = state.pullRequest(withID: id), item != read
            else { continue }
            accountTask { [weak self] in await self?.readDetailAgain(for: id) }
        }
    }
}
