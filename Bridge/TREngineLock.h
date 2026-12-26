#pragma once

#include <mutex>

struct tr_session;

/// Holds the engine's own session lock. The engine frees removed torrents on its session thread while holding
/// this lock, so a `tr_torrent*` is only safe to use while we hold it too. Returns an empty lock without a session.
[[nodiscard]] std::unique_lock<std::recursive_mutex> TRLockEngine(tr_session const* session);
