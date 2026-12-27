#include "TREngineLock.h"

#include <chrono>
#include <future>
#include <memory>
#include <utility>

// session.h is internal to libtransmission, which has no public way to hold this lock across several calls.
// The header comes from the same build as the library, so both sides agree on the layout of tr_session.
#define __TRANSMISSION__
#include <libtransmission/session.h>
#include <libtransmission/torrent.h>
#include <libtransmission/transmission.h>

std::unique_lock<std::recursive_mutex> TRLockEngine(tr_session const* session)
{
    return session != nullptr ? session->unique_lock() : std::unique_lock<std::recursive_mutex>{};
}

void TRWaitForEngine(tr_session* session)
{
    if (session == nullptr || session->am_in_session_thread())
    {
        return;
    }

    auto done = std::make_shared<std::promise<void>>();
    auto finished = done->get_future();
    session->run_in_session_thread([done]() { done->set_value(); });
    finished.wait_for(std::chrono::seconds{ 2 });
}

void TRSaveTransfers(tr_session* session)
{
    auto const lock = TRLockEngine(session);
    if (session == nullptr)
    {
        return;
    }

    for (auto* const torrent : session->torrents())
    {
        torrent->save_resume_file();
    }
    session->torrent_queue().to_file();
    session->stats().save_if_dirty();
}

void TRClearStats(tr_session* session)
{
    auto const lock = TRLockEngine(session);
    session->stats().clear();
    session->stats().save_if_dirty();
}

bool TRIsSequential(tr_torrent const* torrent)
{
    return torrent->is_sequential_download();
}

void TRSaveTransfersAfterQueuedWork(tr_session* session)
{
    if (session != nullptr)
    {
        session->run_in_session_thread([session]() { TRSaveTransfers(session); });
    }
}

void TRSaveTransferListAfterQueuedWork(tr_session* session)
{
    if (session != nullptr)
    {
        session->run_in_session_thread(
            [session]()
            {
                auto const lock = TRLockEngine(session);
                session->torrent_queue().to_file();
            });
    }
}

void TRMoveTransfer(tr_session* session, int torrent_id, std::string folder, std::function<void(bool, std::string)> done)
{
    session->run_in_session_thread(
        [session, torrent_id, folder = std::move(folder), done = std::move(done)]()
        {
            auto const lock = TRLockEngine(session);
            auto* const tor = tr_torrentFindFromId(session, static_cast<tr_torrent_id_t>(torrent_id));
            if (tor == nullptr)
            {
                done(false, {});
                return;
            }
            // Already on the session thread, so this returns when the files have moved.
            auto volatile state = int{ TR_LOC_MOVING };
            tr_torrentSetLocation(tor, folder.c_str(), true, &state);
            auto const moved = state == TR_LOC_DONE;
            auto message = moved ? std::string{} : std::string{ tr_torrentStat(tor).error_string };
            TRSaveTransfers(session);
            done(moved, std::move(message));
        });
}

std::string TRTorrentFolder(tr_session const* session)
{
    return std::string{ session->torrentDir() };
}
