#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <vector>

struct tr_session;
struct tr_torrent;

/// Holds the engine's own session lock. The engine frees removed torrents on its session thread while holding
/// this lock, so a `tr_torrent*` is only safe to use while we hold it too. Returns an empty lock without a session.
[[nodiscard]] std::unique_lock<std::recursive_mutex> TRLockEngine(tr_session const* session);

/// Waits, for at most two seconds, until the engine has carried out the work already queued on its session thread.
/// Never call this while holding the engine's lock.
void TRWaitForEngine(tr_session* session);

/// Writes the progress of every transfer to its resume file, the list of transfers and the statistics. The engine itself does this
/// only every six minutes and when it closes, and iOS can end a suspended app without closing anything.
void TRSaveTransfers(tr_session* session);

/// Saves as above, once the engine has carried out the work already queued on its session thread.
void TRSaveTransfersAfterQueuedWork(tr_session* session);

/// Writes the peers known from DHT, once the queued work is done, if there are enough good ones to replace the saved ones.
void TRSaveDHTAfterQueuedWork(tr_session* session);

/// Writes only the list of transfers, once the queued work is done.
void TRSaveTransferListAfterQueuedWork(tr_session* session);

/// Clears the totals of all sessions, also on disk, so they don't come back when iOS ends the app.
void TRClearStats(tr_session* session);

/// The public API can set this but not read it. Hold the engine's lock.
[[nodiscard]] bool TRIsSequential(tr_torrent const* torrent);
void TRSetSequentialDownload(tr_torrent* torrent, bool enabled);

/// Whether the torrent has been marked for deletion and is waiting for the session thread to remove it. Hold the engine's lock.
[[nodiscard]] bool TRIsDeleting(tr_torrent const* torrent);

/// Whether the engine starts the torrent by itself once its files are checked, whoever asked for that. Hold the engine's lock.
[[nodiscard]] bool TRStartsWhenChecked(tr_torrent const* torrent);

/// Only the remote API can read and set these. Hold the engine's lock.
[[nodiscard]] std::vector<std::string> TRLabels(tr_torrent const* torrent);
void TRSetLabels(tr_torrent* torrent, std::vector<std::string> const& labels);

/// Whether TCP is tried before µTP. False when only one of them is on. Hold the engine's lock.
[[nodiscard]] bool TRPrefersTCP(tr_session const* session);
void TRSetPrefersTCP(tr_session* session, bool prefers_tcp);

/// Refuses RPC requests that would start a transfer or fetch a torrent URL, and forces RPC adds to stay paused.
void TRSetBlocksRPCStart(tr_session* session, bool blocked);

/// Moves a transfer and its files on the session thread, saves the result, and reports it from that thread.
/// The engine refuses if the folder has files with the same names, so check for them first to offer a choice.
void TRMoveTransfer(tr_session* session, int torrent_id, std::string folder, std::function<void(bool, std::string)> done);

/// Reports, from the session thread, how many bytes of a file are there without a gap from `offset` on, at most `limit`, or -1 if
/// the transfer or file is gone. Only checked pieces count. With `asks_first`, what is missing at `offset` is downloaded next.
void TRReadyBytes(
    tr_session* session,
    int torrent_id,
    size_t file,
    uint64_t offset,
    uint64_t limit,
    bool asks_first,
    std::function<void(int64_t)> done);

/// Where the engine keeps the .torrent and .magnet file of every transfer.
[[nodiscard]] std::string TRTorrentFolder(tr_session const* session);
