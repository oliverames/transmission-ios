#include "TRExistingFiles.h"

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <utility>
#include <vector>

// Internal to libtransmission, as in TREngineLock.cpp.
#define __TRANSMISSION__
#include <libtransmission/session.h>
#include <libtransmission/torrent-files.h>
#include <libtransmission/torrent.h>
#include <libtransmission/transmission.h>

namespace fs = std::filesystem;

namespace
{
// The engine has no public function for these. Explicit instantiation may name private members.
template<auto Member, typename Tag>
struct Reach
{
    friend auto& reach(tr_torrent& tor, Tag /*tag*/)
    {
        return tor.*Member;
    }
};
struct IncompleteDir
{
};
struct VerifyDone
{
};
struct IsDirty
{
};
auto& reach(tr_torrent& tor, IncompleteDir tag);
auto& reach(tr_torrent& tor, IsDirty tag);
auto& reach(tr_torrent& tor, VerifyDone tag);
template struct Reach<&tr_torrent::incomplete_dir_, IncompleteDir>;
template struct Reach<&tr_torrent::is_dirty_, IsDirty>;
template struct Reach<&tr_torrent::verify_done_callback_, VerifyDone>;

constexpr auto PartSuffix = std::string_view{ ".part" };

[[nodiscard]] std::string lowercased(std::string_view text)
{
    auto result = std::string{ text };
    std::ranges::transform(result, result.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return result;
}

/// The one file or folder that holds everything of a transfer.
[[nodiscard]] std::string_view topName(tr_torrent const* tor)
{
    if (!tor->has_metainfo() || tor->file_count() == 0)
    {
        return tor->name();
    }
    auto const path = std::string_view{ tor->file_subpath(0) };
    return path.substr(0, path.find('/'));
}

[[nodiscard]] bool isSingleFile(tr_torrent const* tor)
{
    return tor->file_count() == 1 && std::string_view{ tor->file_subpath(0) }.find('/') == std::string_view::npos;
}

/// An empty folder has nothing to lose. What can't be read counts as taken.
[[nodiscard]] bool isTaken(fs::path const& path)
{
    auto error = std::error_code{};
    auto const status = fs::symlink_status(path, error);
    if (status.type() == fs::file_type::not_found)
    {
        return false;
    }
    if (error || status.type() != fs::file_type::directory)
    {
        return true;
    }
    auto const is_empty = fs::is_empty(path, error);
    return error || !is_empty;
}

void setOnlyFolder(tr_torrent* tor, std::string const& folder, bool checks)
{
    // A transfer remembers its folder for incomplete files, and falls back to the shared one without it.
    // Files of another transfer can have the same name there.
    if (auto& incomplete = reach(*tor, IncompleteDir{}); !std::empty(incomplete))
    {
        incomplete = std::string_view{ folder };
    }
    tor->set_download_dir(folder, checks);
    TRSaveNewTransfer(tor);
}

/// Stops a check that is running and forgets what it found, because it looked at other files.
void forgetPieces(tr_torrent* tor)
{
    tor->session->verify_remove(tor);
    auto mediator = tr_torrent::VerifyMediator{ tor };
    for (tr_piece_index_t piece = 0, n = tor->piece_count(); piece < n; ++piece)
    {
        mediator.on_piece_checked(piece, false);
    }
}

[[nodiscard]] int matchingShare(tr_torrent const* tor)
{
    auto matches = true;
    for (tr_file_index_t file = 0, n = tor->file_count(); file < n && matches; ++file)
    {
        if (auto const found = tor->find_file(file); found)
        {
            matches = found->size == tor->file_size(file) && tr_torrentFile(tor, file).progress >= 1.0;
        }
    }
    if (matches)
    {
        return 100;
    }
    auto const total = tor->total_size();
    return total == 0 ? 0 : std::min(99, static_cast<int>(100.0 * static_cast<double>(tor->has_total()) / static_cast<double>(total)));
}
} // namespace

TRNameOwner TROwnerOfName(tr_session* session, std::string_view name, std::string_view folder, tr_torrent const* except)
{
    auto folders = std::vector<std::string>{ std::string{ folder } };
    if (session->useIncompleteDir())
    {
        folders.emplace_back(session->incompleteDir());
    }

    auto const wanted = lowercased(name);
    for (auto const* const other : session->torrents())
    {
        // A magnet link without details has no files yet, and looks for another name itself when it gets them.
        if (other == except || !other->has_metainfo() || lowercased(topName(other)) != wanted)
        {
            continue;
        }
        for (auto const& place : folders)
        {
            if (other->download_dir().sv() == place || other->incomplete_dir().sv() == place)
            {
                return TRNameOwner::transfer;
            }
        }
    }

    for (auto const& place : folders)
    {
        auto const path = fs::path{ place } / std::string{ name };
        if (isTaken(path) || isTaken(path.string() + std::string{ PartSuffix }))
        {
            return TRNameOwner::files;
        }
    }
    return TRNameOwner::none;
}

TRNameOwner TROwnerOfName(tr_torrent const* tor)
{
    return TROwnerOfName(tor->session, topName(tor), tor->download_dir().sv(), tor);
}

std::string TRNewFolder(tr_session* session, std::string_view name, bool is_file, std::string_view folder)
{
    if (auto const dot = name.rfind('.'); is_file && dot != std::string_view::npos && dot > 0)
    {
        name = name.substr(0, dot);
    }
    // Room for the number within the 255 bytes a name can have, without cutting a character in half.
    if (constexpr auto Longest = size_t{ 240 }; name.size() > Longest)
    {
        auto end = Longest;
        while (end > 0 && (static_cast<unsigned char>(name[end]) & 0xC0U) == 0x80U)
        {
            --end;
        }
        name = name.substr(0, end);
    }

    for (auto number = 2;; ++number)
    {
        auto const candidate = (fs::path{ std::string{ folder } } / (std::string{ name } + " " + std::to_string(number))).string();
        auto const is_used = std::ranges::any_of(
            session->torrents(),
            [&candidate](auto const* other)
            { return other->download_dir().sv() == candidate || other->incomplete_dir().sv() == candidate; });
        if (!is_used && !isTaken(candidate))
        {
            return candidate;
        }
    }
}

void TRSaveNewTransfer(tr_torrent* tor)
{
    // The engine doesn't count its folder as a change.
    reach(*tor, IsDirty{}) = true;
    tor->save_resume_file();
}

void TRKeepApart(tr_torrent* tor, bool checks)
{
    auto const folder = TRNewFolder(tor->session, topName(tor), isSingleFile(tor), tor->download_dir().sv());
    if (checks)
    {
        forgetPieces(tor);
    }
    setOnlyFolder(tor, folder, checks);
}

void TRCheckExistingFiles(tr_torrent* tor, std::string folder, std::function<void(int, int)> done)
{
    // Stops now or, from another thread, before the work below.
    tr_torrentStop(tor);
    tor->session->run_in_session_thread(
        [session = tor->session, id = tor->id(), folder = std::move(folder), done = std::move(done)]()
        {
            auto const lock = session->unique_lock();
            auto* const tor = session->torrents().get(id);
            if (tor == nullptr || !tor->has_metainfo())
            {
                return;
            }

            forgetPieces(tor);
            if (auto const own = std::string{ tor->download_dir().sv() }; !folder.empty() && folder != own)
            {
                tor->files().remove(own, tor->name(), [](std::string_view path, tr_error* error) { return tr_sys_path_remove(std::string{ path }, error); });
                // Fails, as it should, when the folder has anything else.
                auto error = std::error_code{};
                fs::remove(own, error);
            }

            // The engine adds ".part" to the name of every file that doesn't match.
            auto complete_names = std::vector<std::string>{};
            auto const place = folder.empty() ? std::string{ tor->download_dir().sv() } : folder;
            auto const paths = std::string_view{ place };
            for (tr_file_index_t file = 0, n = tor->file_count(); file < n; ++file)
            {
                if (auto const found = tor->files().find(file, &paths, 1); found && !found->filename().sv().ends_with(PartSuffix))
                {
                    complete_names.emplace_back(found->filename().sv());
                }
            }

            reach(*tor, VerifyDone{}) = [complete_names = std::move(complete_names), done, is_done = false](tr_torrent* checked) mutable
            {
                // The engine calls this after every later check too.
                if (std::exchange(is_done, true))
                {
                    return;
                }
                auto const share = matchingShare(checked);
                for (auto const& name : complete_names)
                {
                    auto error = std::error_code{};
                    if (auto const part = name + std::string{ PartSuffix }; !fs::exists(name, error) && fs::exists(part, error))
                    {
                        fs::rename(part, name, error);
                    }
                }
                done(checked->id(), share);
            };
            setOnlyFolder(tor, place, false);
            tr_torrentVerify(tor);
        });
}
