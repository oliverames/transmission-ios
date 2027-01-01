import Foundation

extension TRSessionBridge {
    /// Renames a transfer or one of its files, and returns what went wrong, if anything.
    /// The engine doesn't report a file that is in the way. It would go on with that file as the transfer's own.
    @MainActor
    func rename(_ id: Int, oldPath: String, newName: String) async -> String? {
        let transfers = allTorrents()
        guard let item = transfers.first(where: { $0.torrentId == id }) else { return String(localized: "It is no longer in the list.") }
        // The engine names files by what its check found, and would miss a new name.
        guard ![.checkWait, .checking].contains(TorrentItem(snapshot: item).status),
              progress(ofExistingFilesCheck: item.hashString) < 0 else {
            return String(localized: "Transmission is checking the files. Rename them when it is done.")
        }
        let isWholeTransfer = !oldPath.contains("/")
        let itemDirs = Set([item.downloadDir, item.currentDir])
        let isUsed = isWholeTransfer && transfers.contains {
            $0.torrentId != id
                && $0.name.lowercased() == newName.lowercased()
                && !itemDirs.isDisjoint(with: [$0.downloadDir, $0.currentDir])
        }
        do {
            if try isUsed || DownloadFolders.isTaken(newName, renaming: oldPath, in: [item.downloadDir, item.currentDir]) {
                return String(localized: "Its folder already has something named \"\(newName)\".")
            }
        } catch {
            return String(localized: "Its folder can't be read, so nothing was renamed.")
        }
        return await withCheckedContinuation { continuation in
            renameTorrent(id, oldPath: oldPath, newName: newName) { success, message in
                continuation.resume(returning: success ? nil : (message ?? String(localized: "The rename didn't finish.")))
            }
        }
    }
}
