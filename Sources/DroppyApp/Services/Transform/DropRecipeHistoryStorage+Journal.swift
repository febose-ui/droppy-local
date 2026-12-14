import Darwin
import Foundation

extension DropRecipeHistoryStorage {
    func settleInactiveJournal(discardUnreadable: Bool = false) throws {
        guard active == nil else { return }
        switch readJournal() {
        case .absent:
            return
        case .interrupted(let batch, _):
            let saved = readArchive()
            if !saved.batches.contains(where: { $0.id == batch.id }) {
                try saveArchive(inserting(batch, into: saved.batches))
            }
        case .unreadable:
            guard discardUnreadable else { throw Failure.unreadableJournal }
        }
        try retireJournal()
    }

    func retireJournal(expected: ActiveJournal? = nil) throws {
        var st = stat()
        guard lstat(journalURL.deletingLastPathComponent().path, &st) == 0 else {
            if errno == ENOENT { return }
            throw Failure.retirement
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw Failure.retirement }
        if lstat(journalURL.path, &st) != 0 {
            if errno == ENOENT { return }
            throw Failure.retirement
        }
        guard (st.st_mode & S_IFMT) == S_IFREG,
              expected.map({ $0.device == st.st_dev && $0.inode == st.st_ino }) != false,
              unlink(journalURL.path) == 0 else { throw Failure.retirement }
        try syncDirectory(journalURL.deletingLastPathComponent(), failure: Failure.retirement)
    }

    func readJournal() -> RecoveredJournal {
        switch read(journalURL, limit: Self.journalByteLimit) {
        case .absent:
            return .absent
        case .unreadable:
            return .unreadable
        case .data(let data):
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            let decoder = makeDecoder()
            guard lines.count >= 2, lines.count <= 2 * DropRecipeHistoryStore.maxReportsPerBatch + 2,
                  let header = try? decoder.decode(JournalHeader.self, from: Data(lines[0])),
                  header.version == 1, header.batch.completionState == .inProgress,
                  isValid(header.batch), header.batch.inputCount != nil else {
                return .unreadable
            }
            var reports = header.batch.reports
            guard reports.allSatisfy({ report in
                switch report.status {
                case .notAttempted, .skipped: return report.outputIdentity == nil
                default: return false
                }
            }) else { return .unreadable }

            let ready = reports.indices.filter { reports[$0].status == .notAttempted }
            var next = 0
            var pending = false
            for raw in lines.dropFirst().dropLast() {
                guard let entry = try? decoder.decode(Checkpoint.self, from: Data(raw)),
                      next < ready.count, entry.index == ready[next] else { return .unreadable }
                let previous = reports[entry.index]
                if entry.status == .inProgress {
                    guard !pending, entry.outputIdentity == nil else { return .unreadable }
                    pending = true
                } else {
                    guard pending else { return .unreadable }
                    switch entry.status {
                    case .succeeded:
                        break
                    case .failed, .cancelled:
                        guard entry.outputIdentity == nil else { return .unreadable }
                    default:
                        return .unreadable
                    }
                    pending = false
                    next += 1
                }
                reports[entry.index] = DropRecipeItemReport(
                    id: previous.id, sourceURL: previous.sourceURL, sourceName: previous.sourceName,
                    sourceIdentity: previous.sourceIdentity, outputIdentity: entry.outputIdentity, status: entry.status
                )
            }
            let tornTail = lines.last?.isEmpty == false
            // The last line may be a torn intent or receipt; the next file
            // cannot be proven untouched. All later files are still unattempted.
            if tornTail, !pending, next < ready.count {
                let index = ready[next]
                let previous = reports[index]
                reports[index] = DropRecipeItemReport(id: previous.id, sourceURL: previous.sourceURL,
                    sourceName: previous.sourceName, sourceIdentity: previous.sourceIdentity, status: .unconfirmed)
            }
            return .interrupted(DropRecipeBatchRecord(
                id: header.batch.id, finishedAt: header.batch.finishedAt, recipe: header.batch.recipe,
                reports: reports, wasCancelled: false, completionState: .inProgress,
                destinationIdentity: header.batch.destinationIdentity, inputCount: header.batch.inputCount,
                summarizedSkips: header.batch.summarizedSkips, unapprovedReadyCount: header.batch.unapprovedReadyCount,
                jobID: header.batch.jobID, jobPartIndex: header.batch.jobPartIndex
            ).normalizedForRelaunch(), tornTail: tornTail)
        }
    }

}
