const text = (key) => browser.i18n.getMessage(key);

function say(key) {
    const note = document.querySelector("p");
    note.textContent = text(key);
    note.hidden = false;
}

document.documentElement.lang = browser.i18n.getUILanguage();
document.querySelector("h1").textContent = text("title");

const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
let links;
try {
    links = await browser.tabs.sendMessage(tab.id, "links", { frameId: 0 });
} catch {
    // No answer: Safari doesn't let the extension read this page.
}

if (!links) {
    say("noAccess");
} else if (links.length === 0) {
    say("none");
} else {
    // The names come from the page, so they are only ever set as text.
    document.querySelector("ul").append(...links.map(({ name, address, isMagnet }) => {
        const link = document.createElement("a");
        link.href = address;
        link.textContent = name;
        const kind = document.createElement("small");
        kind.textContent = text(isMagnet ? "magnet" : "file");
        link.append(kind);
        link.addEventListener("click", async (event) => {
            event.preventDefault();
            try {
                await browser.tabs.update(tab.id, { url: address });
            } finally {
                window.close();
            }
        });
        const item = document.createElement("li");
        item.append(link);
        return item;
    }));
}
