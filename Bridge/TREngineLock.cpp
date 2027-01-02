#include "TREngineLock.h"
#include "TRExistingFiles.h"

#include <sys/socket.h>
#include <netinet/in.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <ctime>
#include <future>
#include <memory>
#include <string_view>
#include <utility>

#include <dht/dht.h>

// session.h is internal to libtransmission, which has no public way to hold this lock across several calls.
// The header comes from the same build as the library, so both sides agree on the layout of tr_session.
#define __TRANSMISSION__
#include <libtransmission/crypto-utils.h>
#include <libtransmission/quark.h>
#include <libtransmission/session.h>
#include <libtransmission/string-utils.h>
#include <libtransmission/torrent.h>
#include <libtransmission/transmission.h>
#include <libtransmission/variant.h>

namespace
{
template<auto Member, typename Tag>
struct ReachTorrent
{
    friend auto const& reachTorrent(tr_torrent const& tor, Tag /*tag*/)
    {
        return tor.*Member;
    }
};
struct IsDeletingTag
{
};
auto const& reachTorrent(tr_torrent const& tor, IsDeletingTag tag);
template struct ReachTorrent<&tr_torrent::is_deleting_, IsDeletingTag>;
struct StartWhenStableTag
{
};
auto const& reachTorrent(tr_torrent const& tor, StartWhenStableTag tag);
template struct ReachTorrent<&tr_torrent::start_when_stable_, StartWhenStableTag>;
} // namespace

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

void TRSetSequentialDownload(tr_torrent* torrent, bool enabled)
{
    torrent->set_sequential_download_from_piece(0);
    torrent->set_sequential_download(enabled);
}

bool TRIsDeleting(tr_torrent const* torrent)
{
    return torrent != nullptr && reachTorrent(*torrent, IsDeletingTag{});
}

bool TRStartsWhenChecked(tr_torrent const* torrent)
{
    return torrent != nullptr && reachTorrent(*torrent, StartWhenStableTag{});
}

std::vector<std::string> TRLabels(tr_torrent const* torrent)
{
    auto labels = std::vector<std::string>{};
    for (auto const& label : torrent->labels())
    {
        labels.emplace_back(label.sv());
    }
    return labels;
}

void TRSetLabels(tr_torrent* torrent, std::vector<std::string> const& labels)
{
    auto parsed = tr_torrent::labels_t{};
    parsed.reserve(labels.size());
    for (auto const& raw : labels)
    {
        auto const trimmed = tr_strv_strip(raw);
        if (trimmed.empty() || trimmed.find(',') != std::string_view::npos)
        {
            return;
        }
        parsed.emplace_back(tr_quark_new(trimmed));
    }
    torrent->set_labels(parsed);
}

bool TRPrefersTCP(tr_session const* session)
{
    auto const& transports = session->preferred_transports();
    return std::size(transports) > 1U && *std::begin(transports) == tr_preferred_transport::TCP;
}

void TRSetPrefersTCP(tr_session* session, bool prefers_tcp)
{
    auto list = tr_variant::Vector{};
    list.reserve(2U);
    if (prefers_tcp)
    {
        list.emplace_back("tcp");
        list.emplace_back("utp");
    }
    else
    {
        list.emplace_back("utp");
        list.emplace_back("tcp");
    }
    session->load_preferred_transports(tr_variant{ std::move(list) });
}

void TRSetBlocksRPCStart(tr_session* session, bool blocked)
{
    if (session == nullptr)
    {
        return;
    }
    session->set_rpc_start_blocked(blocked);
}

void TRSaveTransfersAfterQueuedWork(tr_session* session)
{
    if (session != nullptr)
    {
        session->run_in_session_thread([session]() { TRSaveTransfers(session); });
    }
}

// The same file as tr_dht_impl::save_state(), which the engine only calls when it closes.
static void saveDHT(tr_session* session)
{
    auto const good_nodes = [](int family)
    {
        auto good = 0;
        auto dubious = 0;
        auto cached = 0;
        auto incoming = 0;
        dht_nodes(family, &good, &dubious, &cached, &incoming);
        return good;
    };
    // The engine's own limit for a table worth saving.
    if (!session->allowsDHT() || std::max(good_nodes(AF_INET), good_nodes(AF_INET6)) < 40)
    {
        return;
    }

    auto constexpr MaxNodes = 300;
    auto nodes4 = std::array<sockaddr_in, MaxNodes>{};
    auto nodes6 = std::array<sockaddr_in6, MaxNodes>{};
    auto count4 = int{ MaxNodes };
    auto count6 = int{ MaxNodes };
    dht_get_nodes(nodes4.data(), &count4, nodes6.data(), &count6);

    auto const append = [](std::string& to, auto const& address, in_port_t port)
    {
        // Both are in network byte order already.
        to.append(reinterpret_cast<char const*>(&address), sizeof(address));
        to.append(reinterpret_cast<char const*>(&port), sizeof(port));
    };
    auto compact4 = std::string{};
    auto compact6 = std::string{};
    std::for_each_n(nodes4.begin(), count4, [&](auto const& node) { append(compact4, node.sin_addr, node.sin_port); });
    std::for_each_n(nodes6.begin(), count6, [&](auto const& node) { append(compact6, node.sin6_addr, node.sin6_port); });

    // The engine picks a new id when the saved one is missing or 30 days old, so keep a saved one with its date.
    auto const filename = std::string{ session->configDir() } + "/dht.dat";
    auto id = tr_rand_obj<std::array<char, 20>>();
    auto id_timestamp = int64_t{ std::time(nullptr) };
    if (auto saved = tr_variant_serde::benc().parse_file(filename))
    {
        if (auto const* const map = saved->get_if<tr_variant::Map>())
        {
            auto const saved_id = map->value_if<std::string_view>(TR_KEY_id);
            auto const saved_timestamp = map->value_if<int64_t>(TR_KEY_id_timestamp);
            if (saved_id && saved_timestamp && saved_id->size() == id.size())
            {
                std::copy(saved_id->begin(), saved_id->end(), id.begin());
                id_timestamp = *saved_timestamp;
            }
        }
    }

    auto map = tr_variant::Map{ 4U };
    map[TR_KEY_id] = tr_variant::make_raw(id.data(), id.size());
    map[TR_KEY_id_timestamp] = id_timestamp;
    if (!compact4.empty())
    {
        map[TR_KEY_nodes] = tr_variant::make_raw(compact4.data(), compact4.size());
    }
    if (!compact6.empty())
    {
        map[TR_KEY_nodes6] = tr_variant::make_raw(compact6.data(), compact6.size());
    }
    tr_variant_serde::benc().to_file(tr_variant{ std::move(map) }, filename);
}

void TRSaveDHTAfterQueuedWork(tr_session* session)
{
    if (session != nullptr)
    {
        // The engine only uses the table on this thread.
        session->run_in_session_thread([session]() { saveDHT(session); });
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
            if (tor->has_metainfo() && tor->download_dir().sv() != folder &&
                TROwnerOfName(session, TRTopName(tor), folder, tor) == TRNameOwner::transfer)
            {
                done(false, "Another transfer already uses this name in the destination folder.");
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

void TRReadyBytes(
    tr_session* session,
    int torrent_id,
    size_t file,
    uint64_t offset,
    uint64_t limit,
    bool asks_first,
    std::function<void(int64_t)> done)
{
    // A piece that has just arrived is checked on this thread, so none is seen before its check.
    session->run_in_session_thread(
        [session, torrent_id, file, offset, limit, asks_first, done = std::move(done)]()
        {
            auto const lock = TRLockEngine(session);
            auto* const tor = tr_torrentFindFromId(session, static_cast<tr_torrent_id_t>(torrent_id));
            if (tor == nullptr || file >= tor->file_count())
            {
                done(-1);
                return;
            }

            // The files of a torrent follow each other without gaps.
            auto file_begin = uint64_t{};
            for (auto i = tr_file_index_t{}; i < file; ++i)
            {
                file_begin += tor->file_size(i);
            }
            auto const size = tor->file_size(static_cast<tr_file_index_t>(file));
            auto const skipped = std::min(offset, size);
            auto const begin = file_begin + skipped;
            auto const end = begin + std::min(limit, size - skipped);
            auto position = begin;
            while (position < end)
            {
                auto const piece = tor->byte_loc(position).piece;
                if (!tor->has_piece(piece))
                {
                    if (position == begin && asks_first)
                    {
                        tor->set_sequential_download_from_piece(piece);
                    }
                    break;
                }
                position = tor->piece_loc(piece).byte + tor->piece_size(piece);
            }
            done(static_cast<int64_t>(std::min(position, end) - begin));
        });
}

std::string TRTorrentFolder(tr_session const* session)
{
    return std::string{ session->torrentDir() };
}
