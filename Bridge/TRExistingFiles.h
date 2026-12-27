#pragma once

#include <functional>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_set>

struct tr_session;
struct tr_torrent;

/// What already has the name a download is about to get.
enum class TRNameOwner
{
    none,
    files,
    transfer
};

/// The transfers that may not start, because someone has yet to decide what happens to the files that were there first.
class TRHeldTransfers
{
public:
    void hold(std::string const& hash)
    {
        auto const lock = std::lock_guard{ mutex_ };
        hashes_.insert(hash);
    }

    void release(std::string const& hash)
    {
        auto const lock = std::lock_guard{ mutex_ };
        hashes_.erase(hash);
    }

    [[nodiscard]] bool contains(std::string const& hash) const
    {
        auto const lock = std::lock_guard{ mutex_ };
        return hashes_.contains(hash);
    }

private:
    mutable std::mutex mutex_;
    std::unordered_set<std::string> hashes_;
};

// Hold the engine's lock while calling these. None of them writes to a file that was there before.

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

/// Pauses a transfer and compares it with the files in `folder`, or in its own folder when that is empty.
/// Reports the share that matches from the session thread, from 0 to 100. 100 means every file that is there is
/// complete and has the right size. Files keep their names whatever the result is.
/// A transfer that leaves its own folder first deletes what it downloaded there.
void TRCheckExistingFiles(tr_torrent* tor, std::string folder, std::function<void(int, int)> done);
