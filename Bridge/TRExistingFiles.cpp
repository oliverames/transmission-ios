#include "TRExistingFiles.h"

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <map>
#include <mutex>
#include <optional>
#include <utility>
#include <vector>

// Internal to libtransmission, as in TREngineLock.cpp.
#define __TRANSMISSION__
#include <libtransmission/session.h>
#include <libtransmission/torrent-files.h>
#include <libtransmission/torrent.h>
#include <libtransmission/transmission.h>
#include <libtransmission/verify.h>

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
struct IsDirty
{
};
auto& reach(tr_torrent& tor, IncompleteDir tag);
auto& reach(tr_torrent& tor, IsDirty tag);
template struct Reach<&tr_torrent::incomplete_dir_, IncompleteDir>;
template struct Reach<&tr_torrent::is_dirty_, IsDirty>;

template<auto Function>
struct RecheckCompleteness
{
    friend void recheckCompleteness(tr_torrent& tor)
    {
        (tor.*Function)();
    }
};
void recheckCompleteness(tr_torrent& tor);
template struct RecheckCompleteness<&tr_torrent::recheck_completeness>;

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

/// Gives a transfer files that were there first, and deletes what it had put in the folder made for it.
void moveIn(tr_torrent* tor, std::string const& folder, std::string const& made, std::vector<bool> const& pieces)
{
    if (tor->is_running())
    {
        tr_torrentStop(tor);
    }
    auto const own = std::string{ tor->download_dir().sv() };
    forgetPieces(tor);
    setOnlyFolder(tor, folder, false);
    auto mediator = tr_torrent::VerifyMediator{ tor };
    for (tr_piece_index_t piece = 0; piece < pieces.size(); ++piece)
    {
        if (pieces[piece])
        {
            mediator.on_piece_checked(piece, true);
        }
    }
    recheckCompleteness(*tor);
    TRSaveNewTransfer(tor);

    // Someone may have moved it to a folder of their own in the meantime. Nothing is deleted there.
    if (own == made && own != folder)
    {
        tor->files().remove(own, tor->name(), [](std::string_view path, tr_error* error) { return tr_sys_path_remove(std::string{ path }, error); });
        // Fails, as it should, when the folder has anything else.
        auto error = std::error_code{};
        fs::remove(own, error);
    }
}
} // namespace

struct TRFileChecker
{
    std::mutex mutex;
    std::map<std::string, double> progress;
    // Last, so its thread ends before the rest is gone.
    tr_verify_worker worker;
};

namespace
{
/// Lets the engine's own code compare a transfer with files in another folder, without telling the transfer.
class Comparison final : public tr_verify_worker::Mediator
{
public:
    using Done = std::function<void(int, std::vector<bool>)>;

    Comparison(TRFileChecker& checker, tr_torrent_metainfo metainfo, std::string folder, Done done)
        : checker_{ checker }
        , metainfo_{ std::move(metainfo) }
        , folder_{ std::move(folder) }
        , done_{ std::move(done) }
        , pieces_(metainfo_.piece_count())
    {
    }

    [[nodiscard]] tr_torrent_metainfo const& metainfo() const override
    {
        return metainfo_;
    }

    [[nodiscard]] std::optional<std::string> find_file(tr_file_index_t file) const override
    {
        auto const found = find(file);
        return found ? std::optional{ std::string{ found->filename().sv() } } : std::nullopt;
    }

    void on_verify_queued() override
    {
        setProgress(0.0);
    }

    void on_verify_started() override
    {
    }

    void on_piece_checked(tr_piece_index_t piece, bool has_piece) override
    {
        pieces_[piece] = has_piece;
        setProgress(static_cast<double>(piece + 1) / static_cast<double>(pieces_.size()));
    }

    void on_verify_done(bool aborted) override
    {
        {
            auto const lock = std::lock_guard{ checker_.mutex };
            checker_.progress.erase(std::string{ metainfo_.info_hash_string() });
        }
        if (!aborted)
        {
            done_(share(), pieces_);
        }
    }

private:
    [[nodiscard]] std::optional<tr_torrent_files::FoundFile> find(tr_file_index_t file) const
    {
        auto const folder = std::string_view{ folder_ };
        return metainfo_.files().find(file, &folder, 1);
    }

    void setProgress(double value)
    {
        auto const lock = std::lock_guard{ checker_.mutex };
        checker_.progress.insert_or_assign(std::string{ metainfo_.info_hash_string() }, value);
    }

    [[nodiscard]] int share() const
    {
        auto matches = true;
        auto begin = uint64_t{ 0 };
        auto const piece_size = uint64_t{ metainfo_.piece_size() };
        for (tr_file_index_t file = 0, n = metainfo_.file_count(); file < n && matches; ++file)
        {
            auto const size = metainfo_.file_size(file);
            if (auto const found = find(file); found)
            {
                matches = found->size == size;
                for (auto piece = begin / piece_size; matches && size > 0 && piece <= (begin + size - 1) / piece_size; ++piece)
                {
                    matches = pieces_[piece];
                }
            }
            begin += size;
        }
        if (matches)
        {
            return 100;
        }
        auto const good = std::ranges::count(pieces_, true);
        return std::min(99, static_cast<int>(100 * good / static_cast<int64_t>(pieces_.size())));
    }

    TRFileChecker& checker_;
    tr_torrent_metainfo metainfo_;
    std::string folder_;
    Done done_;
    std::vector<bool> pieces_;
};
} // namespace

std::shared_ptr<TRFileChecker> TRMakeFileChecker()
{
    return std::make_shared<TRFileChecker>();
}

double TRCheckProgress(TRFileChecker const& checker, std::string const& hash)
{
    auto& mutable_checker = const_cast<TRFileChecker&>(checker);
    auto const lock = std::lock_guard{ mutable_checker.mutex };
    auto const iter = checker.progress.find(hash);
    return iter == checker.progress.end() ? -1.0 : iter->second;
}

void TRCancelCheck(TRFileChecker& checker, tr_torrent const* tor)
{
    checker.worker.remove(tor->info_hash());
}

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
        auto const new_name = std::string{ name } + " " + std::to_string(number);
        auto const candidate = (fs::path{ std::string{ folder } } / new_name).string();
        auto const is_used = std::ranges::any_of(
            session->torrents(),
            [&candidate](auto const* other)
            { return other->download_dir().sv() == candidate || other->incomplete_dir().sv() == candidate; });
        // Another transfer can have the name without having written anything yet.
        if (!is_used && TROwnerOfName(session, new_name, folder, nullptr) == TRNameOwner::none)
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

void TRCheckExistingFiles(
    std::shared_ptr<TRFileChecker> const& checker,
    tr_torrent* tor,
    std::string folder,
    std::string made,
    std::function<void(int, int)> done)
{
    // Stops now or, from another thread, before the work below.
    tr_torrentStop(tor);
    tor->session->run_in_session_thread(
        [checker, session = tor->session, id = tor->id(), folder = std::move(folder), made = std::move(made), done = std::move(done)]()
        {
            auto const lock = session->unique_lock();
            auto* const tor = session->torrents().get(id);
            if (tor == nullptr || !tor->has_metainfo())
            {
                return;
            }

            auto finish = [session, id, folder, made, done](int share, std::vector<bool> pieces)
            {
                session->run_in_session_thread(
                    [session, id, folder, made, done, share, pieces = std::move(pieces)]()
                    {
                        auto const lock = session->unique_lock();
                        auto* const tor = session->torrents().get(id);
                        if (tor == nullptr)
                        {
                            return;
                        }
                        if (share == 100)
                        {
                            moveIn(tor, folder, made, pieces);
                        }
                        done(static_cast<int>(id), share);
                    });
            };
            checker->worker.remove(tor->info_hash());
            checker->worker.add(
                std::make_unique<Comparison>(*checker, tr_torrent::VerifyMediator{ tor }.metainfo(), folder, std::move(finish)),
                TR_PRI_NORMAL);
        });
}

void TROverwriteExistingFiles(tr_torrent* tor, std::string folder, std::string made)
{
    tr_torrentStop(tor);
    tor->session->run_in_session_thread(
        [session = tor->session, id = tor->id(), folder = std::move(folder), made = std::move(made)]()
        {
            auto const lock = session->unique_lock();
            if (auto* const tor = session->torrents().get(id); tor != nullptr && tor->has_metainfo())
            {
                moveIn(tor, folder, made, {});
                tr_torrentVerify(tor);
                // Waits for the check.
                tr_torrentStart(tor);
                TRSaveNewTransfer(tor);
            }
        });
}
