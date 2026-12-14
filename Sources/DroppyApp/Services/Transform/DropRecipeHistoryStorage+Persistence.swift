import Darwin
import Foundation

extension DropRecipeHistoryStorage {
    func readArchive() -> Archive {
        if let archive { return archive }
        let result: Archive
        switch read(fileURL, limit: Self.archiveByteLimit) {
        case .absent:
            result = Archive(batches: [], warningKey: nil)
        case .unreadable:
            result = Archive(batches: [], warningKey: "Recent batch history couldn’t be read.")
        case .data(let data):
            observeIO?(.archiveRead(data.count))
            if let decoded = try? makeDecoder().decode(LossyEnvelope.self, from: data),
               decoded.schemaVersion == DropRecipeHistoryStore.currentSchemaVersion {
                let valid = decoded.batches.compactMap(\.value).filter(isValid)
                var ids = Set<UUID>()
                let bounded = valid.sorted { $0.finishedAt > $1.finishedAt }
                    .filter { ids.insert($0.id).inserted }
                    .prefix(DropRecipeHistoryStore.maxBatches)
                    .map { $0.normalizedForRelaunch() }
                result = Archive(
                    batches: bounded,
                    warningKey: valid.count != decoded.batches.count ? "Some malformed batch history entries were skipped." : nil
                )
            } else {
                result = Archive(batches: [], warningKey: "Recent batch history couldn’t be read. New batches will start fresh.")
            }
        }
        archive = result
        return result
    }

    func saveArchive(_ batches: [DropRecipeBatchRecord]) throws {
        let envelope = Envelope(schemaVersion: DropRecipeHistoryStore.currentSchemaVersion, batches: batches)
        guard let data = try? makeEncoder().encode(envelope) else { throw Failure.encode }
        guard data.count <= Self.archiveByteLimit else { throw Failure.storageLimit }
        try writeAtomically(data, to: fileURL)
        archive = Archive(batches: batches, warningKey: nil)
        observeIO?(.archiveWrite(data.count))
    }

    func inserting(_ batch: DropRecipeBatchRecord, into batches: [DropRecipeBatchRecord]) -> [DropRecipeBatchRecord] {
        Array(([batch] + batches.filter { $0.id != batch.id }).prefix(DropRecipeHistoryStore.maxBatches))
    }

    func isValid(_ record: DropRecipeBatchRecord) -> Bool {
        !record.recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && DropRecipe.maxEdgeRange.contains(record.recipe.maxEdge)
            && DropRecipe.qualityRange.contains(record.recipe.quality)
            && DropRecipe.isSafeSuffix(record.recipe.suffix)
            && record.reports.count <= DropRecipeHistoryStore.maxReportsPerBatch
            && record.hasValidCoverage
            && record.jobID != record.id
    }

    func read(_ url: URL, limit: Int) -> MetadataRead {
        var st = stat()
        let parent = url.deletingLastPathComponent()
        guard lstat(parent.path, &st) == 0 else { return errno == ENOENT ? .absent : .unreadable }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return .unreadable }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return errno == ENOENT ? .absent : .unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0, st.st_size <= limit else { return .unreadable }
        let size = Int(st.st_size)
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { return .unreadable }
        return .data(data)
    }

    func writeAtomically(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw Failure(key: "Batch history couldn’t be saved because its folder is a symbolic link.")
            }
            guard (st.st_mode & S_IFMT) == S_IFDIR, access(dir.path, W_OK | X_OK) == 0 else { throw Failure.write }
        } else {
            guard errno == ENOENT else { throw Failure.write }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        if lstat(url.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK { throw Failure.symbolicLink }
            guard (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.write }
        } else if errno != ENOENT {
            throw Failure.write
        }
        let temp = dir.appendingPathComponent(".drop-recipe-history-\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.write }
        defer { _ = unlink(temp.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temp.path, url.path) == 0 else { throw Failure.write }
        try syncDirectory(dir, failure: Failure.write)
    }

    func syncDirectory(_ dir: URL, failure: Failure) throws {
        let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure }
        defer { _ = close(fd) }
        guard fsync(fd) == 0 else { throw failure }
    }

    func line<T: Encodable>(_ value: T) throws -> Data {
        guard var data = try? makeEncoder().encode(value) else { throw Failure.encode }
        data.append(10)
        return data
    }

    func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
