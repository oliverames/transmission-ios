// Safari already opens magnet links in the app. A link to a torrent file would only be downloaded, so this hands it over.

// GitHub and GitLab show a file at an address with "/blob/", so that one is a web page.
const isTorrentFile = (link) =>
    /^https?:$/.test(link.protocol) && /\.torrent$/i.test(link.pathname) && !link.pathname.includes("/blob/");
const appAddress = (link) => (isTorrentFile(link) ? `transmission-add:${encodeURIComponent(link.href)}` : link.href);

// The window hears of a tap last, so a page that handles it itself has said so by then.
window.addEventListener("click", (event) => {
    // Only a plain tap by a person. Touching and holding still offers Safari's own download.
    if (!event.isTrusted || event.defaultPrevented || event.button !== 0) return;
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const link = event.composedPath().find((node) => node instanceof HTMLAnchorElement && node.href);
    if (!link || !isTorrentFile(link)) return;
    event.preventDefault();
    // Safari opens another app only while it handles the tap, so nothing may be awaited before this.
    location.href = appAddress(link);
});

function nameOf(link) {
    if (link.protocol === "magnet:") {
        const name = new URLSearchParams(link.search).get("dn");
        if (name) return name;
    }
    const text = link.textContent.trim().replace(/\s+/g, " ");
    if (text) return text;
    const file = link.pathname.split("/").pop();
    try {
        return decodeURIComponent(file) || link.href;
    } catch {
        return file || link.href;
    }
}

browser.runtime.onMessage.addListener((message, sender, respond) => {
    if (message !== "links") return;
    const found = new Map();
    for (const link of document.links) {
        if (link.protocol !== "magnet:" && !isTorrentFile(link)) continue;
        if (!found.has(link.href)) {
            found.set(link.href, { name: nameOf(link).slice(0, 300), address: appAddress(link), isMagnet: link.protocol === "magnet:" });
            if (found.size >= 500) break;
        }
    }
    respond([...found.values()]);
});
