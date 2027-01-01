#pragma once

#include <functional>
#include <memory>
#include <string>
#include <string_view>

struct tr_session;
struct tr_torrent;

/// What already has the name a download is about to get.
enum class TRNameOwner
{
    none,
    files,
    transfer
};

/// Compares files with downloads. It only reads them. Letting go of it ends the check that is running.
struct TRFileChecker;
[[nodiscard]] std::shared_ptr<TRFileChecker> TRMakeFileChecker();
/// From 0 to 1, or -1 when this transfer isn't being compared.
[[nodiscard]] double TRCheckProgress(TRFileChecker const& checker, std::string const& hash);
void TRCancelCheck(TRFileChecker& checker, tr_torrent const* tor);
/// Immediately drops cached comparison state and cancels any active verification on a background thread.
void TRCancelCheckAsync(std::shared_ptr<TRFileChecker> const& checker, tr_torrent const* tor);

// Hold the engine's lock while calling these. Only the last one writes to files that were there before.

/// The top-level file or folder name of `tor`.
[[nodiscard]] std::string_view TRTopName(tr_torrent const* tor);

/// Who has `name` in `folder`, or in the folder for incomplete files. Leaves out `except`.
[[nodiscard]] TRNameOwner TROwnerOfName(tr_session* session, std::string_view name, std::string_view folder, tr_torrent const* except);

/// Who has the name of this transfer's file or folder, not counting the transfer itself.
[[nodiscard]] TRNameOwner TROwnerOfName(tr_torrent const* tor);

/// A folder in `folder` that nothing uses, such as "Album 2" for "Album".
[[nodiscard]] std::string TRNewFolder(tr_session* session, std::string_view name, bool is_file, std::string_view folder);

/// Sends a transfer to a new folder of its own. Call it before the transfer has written anything.
/// While the engine takes in the details of a magnet link, it checks the new place itself, so `checks` is false then.
void TRKeepApart(tr_torrent* tor, bool checks);

/// Writes where a new transfer keeps its files to disk at once. The engine waits up to six minutes, and a transfer
/// without its resume file comes back in the default folder, where another file can have its name.
void TRSaveNewTransfer(tr_torrent* tor);

/// Reported instead of a share when another transfer has taken the files, so this one stays in its own folder.
inline constexpr int TRFilesOfAnotherTransfer = -1;

/// Pauses a transfer and compares what it should download with the files in `folder`. The transfer keeps its own
/// folder until then, so nothing the engine does meanwhile can reach the files.
/// Reports the share that matches from the session thread, from 0 to 100. 100 means every file that is there is
/// complete and has the right size, and that the transfer now uses them. Otherwise nothing has changed.
/// Starts again if the transfer is renamed meanwhile.
/// What it had downloaded is deleted if it is still in `made`, the folder that was made for it.
void TRCheckExistingFiles(
    std::shared_ptr<TRFileChecker> const& checker,
    tr_torrent* tor,
    std::string folder,
    std::string made,
    std::function<void(int, int)> done);

/// Sends a transfer to files that didn't match, keeps the parts that do, and optionally starts it. The rest is overwritten.
/// Reports 100 then. Files that weren't compared are never overwritten. They are compared first, as above.
void TROverwriteExistingFiles(
    std::shared_ptr<TRFileChecker> const& checker,
    tr_torrent* tor,
    std::string folder,
    std::string made,
    bool start,
    std::function<void(int, int)> done);
