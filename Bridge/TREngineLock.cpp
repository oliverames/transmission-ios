#include "TREngineLock.h"

// session.h is internal to libtransmission, which has no public way to hold this lock across several calls.
// The header comes from the same build as the library, so both sides agree on the layout of tr_session.
#define __TRANSMISSION__
#include <libtransmission/session.h>

std::unique_lock<std::recursive_mutex> TRLockEngine(tr_session const* session)
{
    return session != nullptr ? session->unique_lock() : std::unique_lock<std::recursive_mutex>{};
}
