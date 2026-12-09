pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes

// Native QML forum UI ("Commons"), bound directly to the logos_forum backend
// replica's PROPs/SIGNALs/SLOTs — no WebView, no HTML/JS bridge. Visual
// design follows a Claude Design mockup (dark theme, sidebar nav, serif/mono
// type system, pixel-art identicons); see AGENTS.md for the handoff notes on
// what was adapted vs. simplified against real backend data.
Item {
    id: root

    // ── Theme ────────────────────────────────────────────────────────────────
    QtObject {
        id: theme
        readonly property color pageBg: "#0D0E10"
        readonly property color surface: "#111317"
        readonly property color surfaceRaised: "#14161A"
        readonly property color iconBg: "#1E2227"
        readonly property color navActiveBg: "#1A1D22"
        readonly property color border: "#22262C"
        readonly property color borderStrong: "#2A2F37"
        readonly property color borderStronger: "#2F343C"
        readonly property color hover: "#171A1F"
        readonly property color text: "#ECEAE4"
        readonly property color textBody: "#D9D6CE"
        readonly property color textSecondary: "#C4C8CE"
        readonly property color textTertiary: "#A3A8B0"
        readonly property color textFaint: "#8B9099"
        readonly property color textPlaceholder: "#7C828C"
        readonly property color accent: "#E8B84B"
        readonly property color accentInk: "#1A1405"
        readonly property color success: "#5CCFAE"
        readonly property color info: "#86A8FF"
        readonly property color infoBg: "#B9CCFF"
        readonly property color warn: "#E8B84B"
        readonly property color warnText: "#F1D58C"
        readonly property color danger: "#FFB4A5"
        readonly property string fontSerif: "Georgia"
        readonly property string fontMono: "Menlo"
        readonly property int radiusSm: 10
        readonly property int radiusMd: 14
        readonly property int radiusLg: 18
        // Deterministic small palette for identicon glyphs — cycling a fixed
        // set (matching the design) reads as more "branded" than arbitrary hues.
        readonly property var glyphColors: [accent, info, success, "#F29BB7"]
    }

    function log(msg) { console.log("[logos_forum qml] " + msg); }

    readonly property var backend: logos.module("logos_forum")
    property bool ready: false
    property bool backlogLoaded: false

    property string currentView: "forum" // "forum" | "compose" | "identities"
    property string feedFilter: "topics" // "topics" | "mine" | "outbox"
    property string selectedTopicId: ""
    property var currentTopic: null // explicit copy of the selected topic's data, kept
                                     // in sync in upsertTopic() and the click handler —
                                     // avoids relying on ListModel mutations to retrigger
                                     // a derived property binding automatically.
    property string postMode: "signed" // "signed" | "alias" | "anonymous"
    property bool privateMode: false // composer's "Private topic" checkbox
    property string aliasText: ""
    property string lastError: ""
    property string activeModal: "" // "", "invite", "sharekey", "newaccount", "renameaccount"
    property var repliesByTopic: ({})
    property var deliveryStates: ({}) // messageId -> {state, detail}; messageId is the
                                       // same id used as topicsModel's topicId / a reply's
                                       // id (backend emits onMessageStateChanged keyed by
                                       // the same msg.id as topicReceived/replyReceived).
                                       // Only ever populated for posts *this install* made
                                       // (the backend never emits it for others' posts) —
                                       // which doubles as the "My posts" filter below.

    function deliveryLabel(state) {
        switch (state) {
        case "pending": return "Sending";
        case "propagated": return "Sent to network";
        case "sent": return "Delivered";
        case "failed": return "Failed to send";
        default: return "";
        }
    }
    function deliveryColor(state) {
        return state === "failed" ? theme.danger : (state === "sent" || state === "propagated" ? theme.success : theme.info);
    }
    function isMine(id, author) {
        return !!root.deliveryStates[id] || (!!author && !!root.backend && author === root.backend.myAddress);
    }
    function isOutboxState(state) { return state === "pending" || state === "failed"; }

    // deliveryStates is populated live by onMessageStateChanged, which only
    // fires for events that happen *during this session*. A post restored
    // from backlog on startup has no such event, so its deliveryState would
    // default to "" even if it is genuinely still pending/failed in the
    // backend's durable store — making the Outbox filter/badge look empty
    // right after a restart regardless of the real state. Backfill it from
    // the same per-message history loadHistory() already exposes.
    function refreshOutboxStateFromHistory(id) {
        if (!root.backend || root.deliveryStates[id]) return;
        logos.watch(root.backend.loadHistory(id), function (json) {
            var list = [];
            try { list = JSON.parse(json); } catch (e) { return; }
            for (var i = list.length - 1; i >= 0; i--) {
                var ev = list[i].event;
                if (ev === "pending" || ev === "propagated" || ev === "sent" || ev === "failed") {
                    root.applyDeliveryState(id, ev, list[i].detail || "");
                    return;
                }
            }
        }, function () {});
    }

    function applyDeliveryState(id, state, detail) {
        root.deliveryStates[id] = { state: state, detail: detail || "" };
        var tIdx = findTopicIndex(id);
        if (tIdx >= 0) topicsModel.setProperty(tIdx, "deliveryState", state);
        for (var topicId in repliesByTopic) {
            var arr = repliesByTopic[topicId];
            for (var i = 0; i < arr.length; i++) {
                if (arr[i].id === id) {
                    arr[i].deliveryState = state;
                    if (topicId === root.selectedTopicId) {
                        for (var j = 0; j < repliesModel.count; j++) {
                            if (repliesModel.get(j).id === id) {
                                repliesModel.setProperty(j, "deliveryState", state);
                                break;
                            }
                        }
                    }
                    break;
                }
            }
        }
    }

    ListModel { id: topicsModel }
    ListModel { id: repliesModel }
    ListModel { id: accountsModel }

    // ── Helpers ──────────────────────────────────────────────────────────────
    function currentAlias() { return root.aliasText.trim(); }
    // Deterministic small hash — not cryptographic, just needs to be stable
    // and reasonably spread out, for identicon pattern/color picking.
    function hashString(s) {
        var h = 0;
        for (var i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0;
        return Math.abs(h);
    }
    // A 5x5 identicon pattern (GitHub-style): the left half is random, the
    // right half mirrors it, so every glyph is left-right symmetric.
    function identiconCells(seed) {
        var h = root.hashString(seed || "?");
        var cells = [];
        for (var row = 0; row < 5; row++) {
            var bits = [];
            for (var col = 0; col < 3; col++) {
                var bitIndex = (row * 3 + col) % 31;
                bits.push(((h >> bitIndex) & 1) === 1);
            }
            cells.push(bits[0], bits[1], bits[2], bits[1], bits[0]);
        }
        return cells;
    }
    function identiconColor(seed) {
        var palette = theme.glyphColors;
        return palette[root.hashString(seed || "?") % palette.length];
    }
    function shortAddr(a) {
        if (!a) return "";
        return a.length > 16 ? (a.substring(0, 6) + "…" + a.substring(a.length - 4)) : a;
    }
    function copyToClipboard(text) {
        clipboardHelper.text = text;
        clipboardHelper.selectAll();
        clipboardHelper.copy();
    }
    function fmtTime(ns) {
        if (!ns) return "";
        var ms = Number(ns) / 1e6;
        if (!isFinite(ms) || ms <= 0) return "";
        var d = new Date(ms);
        return d.toLocaleDateString() + " " + d.toLocaleTimeString().slice(0, 5);
    }

    function findTopicIndex(id) {
        for (var i = 0; i < topicsModel.count; i++)
            if (topicsModel.get(i).topicId === id) return i;
        return -1;
    }

    function upsertTopic(id, title, body, author, alias, ts, isPrivate, locked) {
        var ds = root.deliveryStates[id];
        var entry = { topicId: id, title: title || "", body: body || "", author: author || "",
                       alias: alias || "", ts: ts || 0, isPrivate: !!isPrivate, locked: !!locked,
                       placeholder: false, deliveryState: ds ? ds.state : "" };
        var idx = findTopicIndex(id);
        if (idx >= 0) topicsModel.set(idx, entry);
        else topicsModel.insert(0, entry);
        if (id === root.selectedTopicId) {
            root.currentTopic = entry;
            rebuildRepliesModel();
        }
        if (!ds && author && root.backend && author === root.backend.myAddress)
            root.refreshOutboxStateFromHistory(id);
    }

    // A reply that outruns its topic (out-of-order network delivery) needs
    // somewhere to live in the feed, or it's silently invisible — insert a
    // placeholder row the user can click into and restore (by pasting the
    // topic's title, hashed client-side to confirm it matches) rather than
    // losing the reply until the real topic document happens to arrive.
    function ensurePlaceholderTopic(topicId, ts) {
        if (findTopicIndex(topicId) >= 0) return;
        topicsModel.insert(0, { topicId: topicId, title: "", body: "", author: "", alias: "",
            ts: ts || 0, isPrivate: false, locked: false, placeholder: true, deliveryState: "" });
    }

    function upsertReply(id, topicId, body, author, alias, ts) {
        root.ensurePlaceholderTopic(topicId, ts);
        var ds = root.deliveryStates[id];
        if (!repliesByTopic[topicId]) repliesByTopic[topicId] = [];
        var arr = repliesByTopic[topicId];
        var replaced = false;
        var entry = { id: id, body: body || "", author: author || "", alias: alias || "", ts: ts || 0,
                      deliveryState: ds ? ds.state : "" };
        for (var i = 0; i < arr.length; i++) {
            if (arr[i].id === id) { arr[i] = entry; replaced = true; break; }
        }
        if (!replaced) arr.push(entry);
        if (topicId === root.selectedTopicId) rebuildRepliesModel();
        if (!ds && author && root.backend && author === root.backend.myAddress)
            root.refreshOutboxStateFromHistory(id);
    }

    function rebuildRepliesModel() {
        repliesModel.clear();
        var arr = repliesByTopic[root.selectedTopicId] || [];
        for (var i = 0; i < arr.length; i++) repliesModel.append(arr[i]);
    }

    function replyCountFor(topicId) {
        return (repliesByTopic[topicId] || []).length;
    }

    // The Outbox badge counts pending/failed replies alongside topics (see
    // its badge binding), but the feed list is one row per topic — without
    // this, a topic whose only stuck item is a reply would be counted but
    // never actually shown, so clicking into "Outbox" could say "Nothing
    // waiting to send" while the badge still read 1.
    function topicHasOutboxReply(topicId) {
        var arr = repliesByTopic[topicId] || [];
        for (var i = 0; i < arr.length; i++)
            if (root.isOutboxState(arr[i].deliveryState)) return true;
        return false;
    }

    function rebuildAccountsModel() {
        accountsModel.clear();
        if (!root.backend) return;
        var list = [];
        try { list = JSON.parse(root.backend.accountsJson || "[]"); } catch (e) { root.log("accountsJson parse error: " + e); }
        for (var i = 0; i < list.length; i++) accountsModel.append(list[i]);
    }

    function callBackend(promise) {
        function handle(err) { root.lastError = err || ""; }
        logos.watch(promise, handle, handle);
    }

    function goToFeed(filter) {
        root.selectedTopicId = "";
        root.feedFilter = filter;
        root.currentView = "forum";
    }
    function goToThread(topicId, topicData) {
        root.selectedTopicId = topicId;
        root.currentTopic = topicData;
        root.rebuildRepliesModel();
        root.currentView = "forum";
    }

    // ── Backend wiring ───────────────────────────────────────────────────────
    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName !== "logos_forum") return;
            root.ready = isReady && root.backend !== null;
            if (root.ready) root.maybeLoadBacklog();
        }
    }

    function applyBacklogJson(json) {
        var list = [];
        try { list = JSON.parse(json); } catch (e) { root.log("backlog parse error: " + e); return; }
        for (var i = 0; i < list.length; i++) {
            var p = list[i];
            // loadBacklog()'s JSON names this field "private" (see
            // logos_forum_backend.cpp), unlike the topicReceived SIGNAL's
            // positional isPrivate arg — reading "isPrivate" here was always
            // undefined, silently losing private/locked status (and the
            // already-cleared title/body) on every restart or manual refresh.
            if (p.kind === "topic") root.upsertTopic(p.id, p.title, p.body, p.author, p.alias, p.ts, !!p.private, !!p.locked);
            else root.upsertReply(p.id, p.topicId, p.body, p.author, p.alias, p.ts);
        }
        root.log("backlog restored: " + list.length + " item(s)");
    }

    function maybeLoadBacklog() {
        if (root.backlogLoaded || !root.ready || !root.backend) return;
        root.backlogLoaded = true;
        logos.watch(backend.loadBacklog(), root.applyBacklogJson, function (err) {
            root.log("backlog load failed: " + err);
            root.backlogLoaded = false;
        });
    }

    // Re-pulls everything already in this install's own local store and
    // reconciles it into the feed, without a restart. upsertTopic/upsertReply
    // are update-in-place (by id), so calling this repeatedly is harmless.
    // Mainly useful against the dev/standalone harness's known gap — several
    // of its instances can share one on-disk store (see README "What's
    // missing"), so a sibling instance's write never signals this one — but
    // it's a reasonable "did I miss anything" affordance in general too.
    property bool refreshingBacklog: false
    function refreshBacklog() {
        if (root.refreshingBacklog || !root.ready || !root.backend) return;
        root.refreshingBacklog = true;
        logos.watch(backend.loadBacklog(), function (json) {
            root.refreshingBacklog = false;
            root.applyBacklogJson(json);
        }, function (err) {
            root.refreshingBacklog = false;
            root.log("backlog refresh failed: " + err);
        });
    }

    Connections {
        target: root.backend
        ignoreUnknownSignals: true
        function onAccountsJsonChanged() { root.rebuildAccountsModel(); }
        function onTopicReceived(id, title, body, author, alias, isPrivate, locked, timestamp) {
            root.log("topicReceived -> " + id);
            root.upsertTopic(id, title, body, author, alias, timestamp, isPrivate, locked);
        }
        function onReplyReceived(id, topicId, body, author, alias, timestamp) {
            root.log("replyReceived -> " + id + " on " + topicId);
            root.upsertReply(id, topicId, body, author, alias, timestamp);
        }
        function onMessageStateChanged(id, state, detail) {
            root.log("message " + id + " -> " + state + (detail ? (" (" + detail + ")") : ""));
            root.applyDeliveryState(id, state, detail);
        }
    }

    Component.onCompleted: {
        log("Component.onCompleted — view created");
        root.ready = root.backend !== null && logos.isViewModuleReady("logos_forum");
        root.rebuildAccountsModel();
        if (root.ready) root.maybeLoadBacklog();
    }
    Component.onDestruction: log("Component.onDestruction — view torn down")

    // ── Reusable bits ────────────────────────────────────────────────────────
    component AppButton: Rectangle {
        id: btn
        property string text: ""
        property string iconPath: ""
        property bool iconHasRect: false
        property bool primary: false
        property bool enabled2: true
        signal clicked()
        implicitWidth: row.implicitWidth + 28
        implicitHeight: 44
        radius: theme.radiusSm
        color: !enabled2 ? theme.surface : (primary ? theme.accent : (ma.containsMouse ? theme.hover : "transparent"))
        Behavior on color { ColorAnimation { duration: 100 } }
        border.width: primary ? 0 : 1
        border.color: theme.borderStronger
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
            Icon {
                visible: btn.iconPath.length > 0
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: 16; implicitHeight: 16
                d: btn.iconPath
                sw: 2.2
                hasRect: btn.iconHasRect
                rx: 3; ry: 11; rw: 18; rh: 11; rrad: 2
                stroke: !btn.enabled2 ? theme.textFaint : (btn.primary ? theme.accentInk : theme.textSecondary)
            }
            Text {
                id: label
                anchors.verticalCenter: parent.verticalCenter
                text: btn.text
                font.pixelSize: 14
                font.weight: btn.primary ? Font.DemiBold : Font.Normal
                color: !btn.enabled2 ? theme.textFaint : (btn.primary ? theme.accentInk : theme.textSecondary)
            }
        }
        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: btn.enabled2 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (btn.enabled2) btn.clicked()
        }
    }

    component AppField: Rectangle {
        id: field
        property alias text: input.text
        property string placeholder: ""
        property bool big: false
        // For pasting key/address-like values: without this, the default
        // font's proportional digit spacing makes a long base64 string look
        // broken up (e.g. a run of digits rendering with odd gaps), since
        // nothing here sets a fixed-width font otherwise.
        property bool mono: false
        implicitHeight: big ? 56 : 44
        radius: theme.radiusSm
        color: theme.surface
        border.width: 1
        border.color: input.activeFocus ? theme.info : theme.borderStronger
        Behavior on border.color { ColorAnimation { duration: 100 } }
        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            verticalAlignment: TextInput.AlignVCenter
            font.pixelSize: field.big ? 20 : 14
            font.family: field.mono ? theme.fontMono : (field.big ? theme.fontSerif : "")
            color: theme.text
            selectionColor: theme.info
            selectByMouse: true
            clip: true
            Text {
                visible: input.text.length === 0
                text: field.placeholder
                color: theme.textPlaceholder
                font: input.font
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    component AppArea: Rectangle {
        id: area
        property alias text: input.text
        property string placeholder: ""
        radius: theme.radiusSm
        color: theme.surface
        border.width: 1
        border.color: input.activeFocus ? theme.info : theme.borderStronger
        Behavior on border.color { ColorAnimation { duration: 100 } }
        Flickable {
            anchors.fill: parent
            anchors.margins: 14
            contentHeight: input.height
            clip: true
            TextEdit {
                id: input
                width: parent.width
                wrapMode: TextEdit.Wrap
                font.pixelSize: 14
                color: theme.text
                selectionColor: theme.info
                selectByMouse: true
                Text {
                    visible: input.text.length === 0
                    text: area.placeholder
                    color: theme.textPlaceholder
                    font.pixelSize: 14
                }
            }
        }
    }

    component Card: Rectangle {
        radius: theme.radiusLg
        color: theme.surfaceRaised
        border.width: 1
        border.color: theme.borderStrong
    }

    // ── Vector line icons ───────────────────────────────────────────────────
    // Icon24 renders child shapes authored directly in a 24x24 SVG viewBox
    // (the same coordinate space the mockup's inline SVGs use), scaled to fit
    // whatever size is requested — so `d` strings below are pasted verbatim
    // from the design's <path d="...">.
    component Icon24: Item {
        id: icon24
        default property alias content: vb.children
        implicitWidth: 20
        implicitHeight: 20
        width: implicitWidth
        height: implicitHeight
        Item {
            id: vb
            width: 24
            height: 24
            transform: Scale { origin.x: 0; origin.y: 0; xScale: icon24.width / 24; yScale: icon24.height / 24 }
        }
    }

    component IconPath: Shape {
        id: pathRoot
        property string d: ""
        property color stroke: theme.textTertiary
        property real sw: 2
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: pathRoot.sw
            strokeColor: pathRoot.stroke
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: pathRoot.d }
        }
    }

    component IconCircle: Rectangle {
        id: circRoot
        property real cx: 12
        property real cy: 12
        property real r: 10
        property color stroke: theme.textTertiary
        property real sw: 2
        x: cx - r; y: cy - r; width: r * 2; height: r * 2; radius: r
        color: "transparent"
        border.width: sw
        border.color: stroke
    }

    // A single-color line icon: a stroked path (`d`), optionally with an
    // extra circle or rounded rect (several mockup icons, e.g. the people
    // icon or the offline/draft "lock", combine a path with a <circle> or
    // <rect> the SVG mini-language can't express as one path).
    component Icon: Icon24 {
        id: iconRoot
        property string d: ""
        property color stroke: theme.textTertiary
        property real sw: 2
        property bool hasCircle: false
        property real ccx: 12
        property real ccy: 12
        property real cr: 10
        property bool hasRect: false
        property real rx: 3
        property real ry: 11
        property real rw: 18
        property real rh: 11
        property real rrad: 2
        IconPath { visible: iconRoot.d.length > 0; width: 24; height: 24; d: iconRoot.d; stroke: iconRoot.stroke; sw: iconRoot.sw }
        IconCircle { visible: iconRoot.hasCircle; cx: iconRoot.ccx; cy: iconRoot.ccy; r: iconRoot.cr; stroke: iconRoot.stroke; sw: iconRoot.sw }
        Rectangle {
            visible: iconRoot.hasRect
            x: iconRoot.rx; y: iconRoot.ry; width: iconRoot.rw; height: iconRoot.rh; radius: iconRoot.rrad
            color: "transparent"; border.width: iconRoot.sw; border.color: iconRoot.stroke
        }
    }

    component DeliveryBadge: Rectangle {
        id: badgeRoot
        property string state: ""
        visible: root.deliveryLabel(state).length > 0
        implicitWidth: badgeRow.implicitWidth + 20
        implicitHeight: 24
        radius: 12
        color: Qt.rgba(root.deliveryColor(state).r, root.deliveryColor(state).g, root.deliveryColor(state).b, 0.14)
        RowLayout {
            id: badgeRow
            anchors.centerIn: parent
            spacing: 6
            Rectangle { width: 6; height: 6; radius: 3; color: root.deliveryColor(badgeRoot.state); visible: badgeRoot.state === "pending" }
            Text {
                text: root.deliveryLabel(badgeRoot.state)
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: root.deliveryColor(badgeRoot.state)
            }
        }
    }

    // Compact per-message corner mark: the confirmed delivery time once a
    // post is actually stored on the network, else a watch icon. Replaces
    // the old History link/modal — just the fact at a glance, no click-in.
    component DeliveryTimeMark: Item {
        id: dtm
        property string messageId: ""
        property string authorAddr: "" // empty for anonymous/alias — see root.isMine()
        // Watch-icon-forever bug: a post we never authored (someone else's,
        // or our own from before this feature existed) has no delivery
        // milestones to show by design, not because it's stuck — showing a
        // watch for it looked identical to "still sending" and was
        // misleading. Only render anything at all for a post that's
        // actually ours to report on.
        readonly property bool applicable: root.isMine(dtm.messageId, dtm.authorAddr)
        // Authoritative once known: 0 means "not confirmed yet", resolved by
        // actually asking the backend's durable history (survives a
        // restart), not an in-memory map that starts empty every launch —
        // that was the bug: everything looked unsent again after reopening
        // the app, even though delivery_module had confirmed it long ago.
        property real deliveredAtMs: 0
        readonly property bool delivered: deliveredAtMs > 0
        visible: dtm.applicable
        implicitWidth: !dtm.applicable ? 0 : (delivered ? timeText.implicitWidth : 14)
        implicitHeight: 14

        function refresh() {
            dtm.deliveredAtMs = 0;
            if (!dtm.messageId || !root.backend) return;
            var forId = dtm.messageId;
            logos.watch(root.backend.loadHistory(forId), function (json) {
                if (dtm.messageId !== forId) return; // delegate recycled onto another row
                var list = [];
                try { list = JSON.parse(json); } catch (e) { return; }
                for (var i = list.length - 1; i >= 0; i--) {
                    if (list[i].event === "sent") {
                        var ms = Number(list[i].ts) / 1e6;
                        if (isFinite(ms) && ms > 0) dtm.deliveredAtMs = ms;
                        return;
                    }
                }
            }, function () {});
        }
        onMessageIdChanged: dtm.refresh()
        Component.onCompleted: dtm.refresh()

        // Live update for a post sent during this session: instant, no need
        // to wait on a fresh loadHistory() round trip to see it flip.
        Connections {
            target: root.backend
            ignoreUnknownSignals: true
            function onMessageStateChanged(id, state, detail) {
                if (id === dtm.messageId && state === "sent") dtm.deliveredAtMs = Date.now();
            }
        }

        Text {
            id: timeText
            visible: dtm.delivered
            anchors.verticalCenter: parent.verticalCenter
            text: {
                if (!dtm.delivered) return "";
                var d = new Date(dtm.deliveredAtMs);
                return d.toLocaleDateString() + " " + d.toLocaleTimeString().slice(0, 5);
            }
            font.pixelSize: 11
            color: theme.textFaint
        }
        Icon {
            visible: !dtm.delivered
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: 14; implicitHeight: 14
            stroke: theme.textFaint
            hasCircle: true; ccx: 12; ccy: 12; cr: 10
            d: "M12 6v6l4 2"
        }
    }

    // A small inline "copy to clipboard" affordance — flips to a checkmark
    // briefly after a click, so the user has real feedback it worked.
    component CopyIconButton: Item {
        id: copyBtn
        property string value: ""
        implicitWidth: 15; implicitHeight: 15
        property bool justCopied: false
        Icon {
            anchors.fill: parent
            stroke: copyBtn.justCopied ? theme.success : (copyMa.containsMouse ? theme.textSecondary : theme.textFaint)
            sw: 1.6
            hasRect: !copyBtn.justCopied
            rx: 9; ry: 9; rw: 13; rh: 13; rrad: 2
            d: copyBtn.justCopied ? "M20 6 9 17l-5-5" : "M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"
        }
        MouseArea {
            id: copyMa
            anchors.fill: parent
            anchors.margins: -5
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (!copyBtn.value) return;
                root.copyToClipboard(copyBtn.value);
                copyBtn.justCopied = true;
                copiedResetTimer.restart();
            }
        }
        Timer { id: copiedResetTimer; interval: 1200; onTriggered: copyBtn.justCopied = false }
    }

    // A labeled checkbox — the app has no built-in one, just radio-styled
    // mode cards elsewhere, so this is its own small component.
    component AppCheckbox: RowLayout {
        id: checkRoot
        property bool checked: false
        property string label: ""
        spacing: 8
        Rectangle {
            width: 18; height: 18; radius: 4
            color: checkRoot.checked ? theme.accent : "transparent"
            border.width: 1.5
            border.color: checkRoot.checked ? theme.accent : theme.borderStrong
            Behavior on color { ColorAnimation { duration: 100 } }
            Icon {
                anchors.centerIn: parent
                implicitWidth: 12; implicitHeight: 12
                visible: checkRoot.checked
                stroke: theme.accentInk
                sw: 2.6
                d: "M20 6 9 17l-5-5"
            }
        }
        Text { text: checkRoot.label; font.pixelSize: 14; font.weight: Font.Medium; color: theme.text }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: checkRoot.checked = !checkRoot.checked }
    }

    // A read-only key value with a copy button — for displaying the user's
    // own key so they can share it, never for typing one in (that's an
    // AppField). Looks like a field so it reads as "this is a value", but
    // isn't an editable TextInput, so it never shows a text cursor.
    component KeyDisplay: Rectangle {
        id: keyDisp
        property string value: ""
        implicitHeight: 44
        radius: theme.radiusSm
        color: theme.surface
        border.width: 1
        border.color: theme.borderStronger
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 12
            spacing: 10
            Text {
                Layout.fillWidth: true
                text: keyDisp.value
                font.family: theme.fontMono
                font.pixelSize: 13
                color: theme.text
                elide: Text.ElideMiddle
            }
            CopyIconButton { value: keyDisp.value }
        }
    }

    // A removable badge for one member's encryption key in the private-topic
    // composer — shortened for display, never truncated in the value actually
    // sent to createPrivateTopic().
    component KeyChip: Rectangle {
        id: chip
        property string value: ""
        signal removeRequested()
        implicitWidth: chipRow.implicitWidth + 20
        implicitHeight: chipRow.implicitHeight + 14
        radius: theme.radiusMd
        color: theme.surface
        border.width: 1
        border.color: theme.borderStrong
        RowLayout {
            id: chipRow
            anchors.centerIn: parent
            spacing: 8
            Text { text: root.shortAddr(chip.value); font.family: theme.fontMono; font.pixelSize: 12; color: theme.textSecondary }
            Item {
                implicitWidth: 14; implicitHeight: 14
                Icon {
                    anchors.fill: parent
                    d: "M18 6 6 18M6 6l12 12"
                    stroke: chipCloseMa.containsMouse ? theme.danger : theme.textFaint
                    sw: 1.8
                }
                MouseArea {
                    id: chipCloseMa
                    anchors.fill: parent
                    anchors.margins: -5
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: chip.removeRequested()
                }
            }
        }
    }

    // 5x5 pixel-art identicon, or a simple "anonymous" glyph when isAnon.
    component IdentityGlyph: Rectangle {
        id: glyphRoot
        property string seed: ""
        property bool isAnon: false
        property int size: 44
        width: size
        height: size
        radius: size * 0.27
        color: theme.iconBg
        border.width: isAnon ? 1 : 0
        border.color: theme.borderStronger
        Grid {
            anchors.centerIn: parent
            visible: !glyphRoot.isAnon
            columns: 5
            spacing: 1
            Repeater {
                model: root.identiconCells(glyphRoot.seed)
                delegate: Rectangle {
                    required property bool modelData
                    width: glyphRoot.size * 0.14
                    height: glyphRoot.size * 0.14
                    color: modelData ? root.identiconColor(glyphRoot.seed) : "transparent"
                }
            }
        }
        Icon {
            visible: glyphRoot.isAnon
            anchors.centerIn: parent
            implicitWidth: glyphRoot.size * 0.5; implicitHeight: glyphRoot.size * 0.5
            stroke: theme.textFaint
            sw: 1.8
            d: "M9 10h.01M15 10h.01M12 2a8 8 0 0 0-8 8v12l3-3 2.5 2.5L12 19l2.5 2.5L17 19l3 3V10a8 8 0 0 0-8-8z"
        }
    }

    component NavItem: Rectangle {
        id: navItem
        property string label: ""
        property string iconPath: ""
        property bool iconHasCircle: false
        property bool active: false
        property int badge: 0
        signal activated()
        Layout.fillWidth: true
        Layout.preferredHeight: 44
        radius: theme.radiusSm
        color: active ? theme.navActiveBg : (navMa.containsMouse ? theme.hover : "transparent")
        Behavior on color { ColorAnimation { duration: 80 } }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 12
            Icon {
                implicitWidth: 20; implicitHeight: 20
                d: navItem.iconPath
                hasCircle: navItem.iconHasCircle
                ccx: 12; ccy: 7; cr: 4
                stroke: navItem.active ? theme.accent : theme.textTertiary
            }
            Text {
                text: navItem.label
                font.pixelSize: 14
                font.weight: navItem.active ? Font.DemiBold : Font.Normal
                color: navItem.active ? theme.text : theme.textTertiary
                Layout.fillWidth: true
            }
            Rectangle {
                visible: navItem.badge > 0
                implicitWidth: Math.max(22, badgeText.implicitWidth + 14)
                implicitHeight: 22
                radius: 11
                color: Qt.rgba(theme.info.r, theme.info.g, theme.info.b, 0.16)
                Text {
                    id: badgeText
                    anchors.centerIn: parent
                    text: navItem.badge
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: theme.infoBg
                }
            }
        }
        MouseArea {
            id: navMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: navItem.activated()
        }
    }

    component ModalScrim: Rectangle {
        anchors.fill: parent
        color: "#00000090"
        visible: root.activeModal !== ""
        z: 100
        MouseArea { anchors.fill: parent; onClicked: root.activeModal = "" }
    }

    // Invisible — TextEdit.copy() is the portable way to reach the system
    // clipboard from plain QtQuick, no Qt.labs.platform/C++ bridge needed.
    TextEdit { id: clipboardHelper; visible: false; text: "" }

    // ── Root background + layout ─────────────────────────────────────────────
    Rectangle { anchors.fill: parent; color: theme.pageBg }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ── Sidebar ──────────────────────────────────────────────────────────
        ColumnLayout {
            // A nested Layout type defaults Layout.fillWidth to true (unlike a
            // plain Item), so without this override it grows to consume all
            // leftover space from the StackLayout next to it, which starts at
            // implicitWidth 0 (its Flickable pages don't report one) and has
            // nothing to claim space with.
            Layout.fillWidth: false
            Layout.preferredWidth: 248
            Layout.fillHeight: true
            spacing: 24

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                border.width: 0

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    anchors.topMargin: 24
                    spacing: 24

                    // Logo
                    RowLayout {
                        spacing: 10
                        Item {
                            Layout.preferredWidth: 28; Layout.preferredHeight: 26
                            Rectangle { x: 0; width: 18; height: 18; radius: 9; color: "transparent"; border.width: 1.6; border.color: theme.text; anchors.verticalCenter: parent.verticalCenter }
                            Rectangle { x: 10; width: 18; height: 18; radius: 9; color: "transparent"; border.width: 1.6; border.color: theme.accent; anchors.verticalCenter: parent.verticalCenter }
                        }
                        Text { text: "Commons"; font.family: theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: theme.text }
                    }

                    // Identity card
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 64
                        radius: theme.radiusMd
                        color: theme.surfaceRaised
                        border.width: 1
                        border.color: theme.border
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12
                            IdentityGlyph { seed: backend ? backend.myAddress : ""; size: 40 }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text {
                                    text: backend && backend.myLabel ? backend.myLabel : "Preparing…"
                                    font.pixelSize: 14; font.weight: Font.Medium; color: theme.text
                                    elide: Text.ElideRight; Layout.fillWidth: true
                                }
                                RowLayout {
                                    spacing: 6
                                    Text {
                                        text: "uid·" + root.shortAddr(backend ? backend.myAddress : "")
                                        font.family: theme.fontMono; font.pixelSize: 12; color: theme.textFaint
                                    }
                                    CopyIconButton { z: 1; value: backend ? backend.myAddress : "" }
                                }
                            }
                            Icon { implicitWidth: 16; implicitHeight: 16; d: "m6 9 6 6 6-6"; stroke: theme.textFaint }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.currentView = "identities" }
                    }

                    // Primary nav
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        NavItem {
                            label: "Topics"; iconPath: "M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"
                            active: root.currentView === "forum" && root.feedFilter === "topics"
                            onActivated: root.goToFeed("topics")
                        }
                        NavItem {
                            label: "My posts"; iconPath: "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z M14 2v6h6 M16 13H8 M16 17H8"
                            active: root.currentView === "forum" && root.feedFilter === "mine"
                            onActivated: root.goToFeed("mine")
                        }
                        NavItem {
                            label: "Outbox"; iconPath: "m22 2-7 20-4-9-9-4z M22 2 11 13"
                            active: root.currentView === "forum" && root.feedFilter === "outbox"
                            badge: {
                                var n = 0;
                                for (var i = 0; i < topicsModel.count; i++)
                                    if (root.isOutboxState(topicsModel.get(i).deliveryState)) n++;
                                for (var t in repliesByTopic) {
                                    var arr = repliesByTopic[t];
                                    for (var j = 0; j < arr.length; j++)
                                        if (root.isOutboxState(arr[j].deliveryState)) n++;
                                }
                                return n;
                            }
                            onActivated: root.goToFeed("outbox")
                        }
                        NavItem {
                            label: "Identities"; iconPath: "M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2"; iconHasCircle: true
                            active: root.currentView === "identities"
                            onActivated: root.currentView = "identities"
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Network status
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: statusCol.implicitHeight + 28
                        radius: theme.radiusMd
                        color: theme.surface
                        border.width: 1
                        border.color: theme.border
                        ColumnLayout {
                            id: statusCol
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 10
                            RowLayout {
                                spacing: 8
                                Rectangle { width: 8; height: 8; radius: 4; color: backend && backend.nodeReady ? theme.success : theme.warn }
                                Text {
                                    text: backend ? backend.status : "Starting…"
                                    font.pixelSize: 12; font.weight: Font.Medium
                                    color: backend && backend.nodeReady ? theme.text : theme.warnText
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Delivery"; font.pixelSize: 11; color: theme.textFaint; Layout.fillWidth: true }
                                Text { text: backend && backend.nodeReady ? "live" : "connecting"; font.family: theme.fontMono; font.pixelSize: 11; color: theme.textTertiary }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Topic"; font.pixelSize: 11; color: theme.textFaint; Layout.fillWidth: true; elide: Text.ElideRight }
                                Text { text: backend ? backend.topic : ""; font.family: theme.fontMono; font.pixelSize: 11; color: theme.textTertiary; elide: Text.ElideLeft; Layout.preferredWidth: 90; horizontalAlignment: Text.AlignRight }
                            }
                        }
                    }
                }
            }
        }

        // ── Main content ─────────────────────────────────────────────────────
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: root.currentView === "forum" ? 0 : (root.currentView === "compose" ? 1 : 2)

            // === Forum (feed + thread) ===
            Flickable {
                contentWidth: width
                contentHeight: forumContent.implicitHeight
                clip: true
                ColumnLayout {
                    id: forumContent
                    width: parent.width
                    spacing: 0

                    Item { Layout.preferredHeight: 1; Layout.fillWidth: true }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 1000
                        Layout.alignment: Qt.AlignHCenter
                        Layout.margins: 40
                        Layout.topMargin: 40
                        spacing: 28
                        visible: root.selectedTopicId === ""

                        RowLayout {
                            Layout.fillWidth: true
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Text {
                                    text: root.feedFilter === "mine" ? "My posts" : (root.feedFilter === "outbox" ? "Outbox" : "Topics")
                                    font.family: theme.fontSerif; font.pixelSize: 42; font.weight: Font.Normal; color: theme.text
                                }
                                Text {
                                    text: root.feedFilter === "mine" ? "Everything you've posted, under any identity." :
                                          (root.feedFilter === "outbox" ? "Posts still sending or waiting for a reachable peer." :
                                          "Open, educational discussion with no server in the middle and no profile that follows you around.")
                                    color: theme.textTertiary
                                    wrapMode: Text.Wrap
                                    Layout.maximumWidth: 480
                                }
                            }
                            AppButton {
                                id: refreshBtn
                                text: ""
                                iconPath: "M21 12a9 9 0 0 0-9-9 9.75 9.75 0 0 0-6.74 2.74L3 8M3 3v5h5M3 12a9 9 0 0 0 9 9 9.75 9.75 0 0 0 6.74-2.74L21 16m0 5v-5h-5"
                                enabled2: !root.refreshingBacklog
                                onClicked: root.refreshBacklog()
                                RotationAnimator on rotation {
                                    running: root.refreshingBacklog
                                    loops: Animation.Infinite
                                    from: 0; to: 360; duration: 900
                                    onRunningChanged: if (!running) refreshBtn.rotation = 0
                                }
                            }
                            AppButton {
                                text: "New topic"
                                iconPath: "M12 5v14M5 12h14"
                                primary: true
                                onClicked: root.currentView = "compose"
                            }
                        }

                        Card {
                            Layout.fillWidth: true
                            // feedList.implicitHeight, not feedRepeater.count * 94 — the
                            // repeater's count is every topic regardless of the active
                            // filter, so under "My posts"/"Outbox" (mostly hidden rows)
                            // that card was forced to the *unfiltered* total's height,
                            // floating the one visible row inside a mostly-empty box.
                            // implicitHeight reflects only what's actually visible, since
                            // a hidden row's own Layout.preferredHeight is already 0.
                            Layout.preferredHeight: feedRepeater.count === 0 ? 160 : Math.max(94, feedList.implicitHeight)
                            radius: theme.radiusLg

                            Text {
                                anchors.centerIn: parent
                                visible: feedRepeater.count === 0
                                text: root.feedFilter === "outbox" ? "Nothing waiting to send" :
                                      (root.feedFilter === "mine" ? "You haven't posted yet" : "No topics yet — start one above")
                                color: theme.textFaint
                            }

                            ColumnLayout {
                                id: feedList
                                anchors.fill: parent
                                spacing: 0
                                Repeater {
                                    id: feedRepeater
                                    model: topicsModel
                                    delegate: Rectangle {
                                        id: feedRow
                                        required property string topicId
                                        required property string title
                                        required property string body
                                        required property string author
                                        required property string alias
                                        required property var ts
                                        required property bool isPrivate
                                        required property bool locked
                                        required property bool placeholder
                                        required property string deliveryState
                                        visible: root.feedFilter === "topics" ||
                                                 (root.feedFilter === "mine" && root.isMine(topicId, author)) ||
                                                 (root.feedFilter === "outbox" && (root.isOutboxState(deliveryState) || root.topicHasOutboxReply(topicId)))
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: visible ? 94 : 0
                                        color: rowMa.containsMouse ? theme.hover : "transparent"
                                        Behavior on color { ColorAnimation { duration: 80 } }
                                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: theme.border; visible: feedRow.visible }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.margins: 18
                                            spacing: 16
                                            visible: feedRow.visible

                                            IdentityGlyph {
                                                seed: feedRow.alias || feedRow.author || "?"
                                                isAnon: !feedRow.alias && !feedRow.author
                                                visible: !feedRow.placeholder
                                                Layout.alignment: Qt.AlignTop
                                            }
                                            Text { text: "🧩"; font.pixelSize: 24; visible: feedRow.placeholder; Layout.alignment: Qt.AlignTop }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 6
                                                RowLayout {
                                                    spacing: 10
                                                    Icon {
                                                        visible: feedRow.isPrivate
                                                        implicitWidth: 14; implicitHeight: 14
                                                        stroke: theme.textFaint
                                                        hasRect: true; rx: 3; ry: 11; rw: 18; rh: 11; rrad: 2
                                                        d: "M7 11V7a5 5 0 0 1 10 0v4"
                                                    }
                                                    Text {
                                                        text: feedRow.placeholder ? "New topic — click to restore" :
                                                              (feedRow.isPrivate && feedRow.locked ? "Locked private topic" : (feedRow.title || "(untitled)"))
                                                        font.family: theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium
                                                        font.italic: feedRow.placeholder || (feedRow.isPrivate && feedRow.locked)
                                                        color: feedRow.placeholder ? theme.textFaint : theme.text
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                    DeliveryBadge { state: feedRow.deliveryState }
                                                }
                                                Text {
                                                    text: feedRow.placeholder ? "A reply arrived before this topic — restore it to read the thread" :
                                                          (feedRow.isPrivate && feedRow.locked ? "" : feedRow.body)
                                                    color: theme.textTertiary
                                                    font.pixelSize: 13
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    Layout.fillWidth: true
                                                }
                                                RowLayout {
                                                    visible: !feedRow.placeholder
                                                    spacing: 10
                                                    Text { text: feedRow.alias ? feedRow.alias : (feedRow.author ? "uid" : "Anonymous"); color: theme.textSecondary; font.pixelSize: 13 }
                                                    Text { text: feedRow.author ? ("·" + root.shortAddr(feedRow.author)) : ""; font.family: theme.fontMono; font.pixelSize: 12; color: theme.textFaint }
                                                }
                                            }
                                            ColumnLayout {
                                                visible: !feedRow.placeholder
                                                Layout.alignment: Qt.AlignTop
                                                spacing: 2
                                                RowLayout {
                                                    Layout.alignment: Qt.AlignRight
                                                    spacing: 6
                                                    Icon { implicitWidth: 15; implicitHeight: 15; stroke: theme.textSecondary; d: "M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" }
                                                    Text { text: root.replyCountFor(feedRow.topicId); color: theme.textSecondary; font.pixelSize: 13 }
                                                }
                                                Text { text: root.fmtTime(feedRow.ts); color: theme.textFaint; font.pixelSize: 12; Layout.alignment: Qt.AlignRight }
                                            }
                                        }
                                        MouseArea {
                                            id: rowMa
                                            anchors.fill: parent
                                            visible: feedRow.visible
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.goToThread(feedRow.topicId, {
                                                topicId: feedRow.topicId, title: feedRow.title, body: feedRow.body,
                                                author: feedRow.author, alias: feedRow.alias, ts: feedRow.ts,
                                                isPrivate: feedRow.isPrivate, locked: feedRow.locked, placeholder: feedRow.placeholder,
                                                deliveryState: feedRow.deliveryState })
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Thread sub-view
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 820
                        Layout.alignment: Qt.AlignHCenter
                        Layout.margins: 40
                        Layout.topMargin: 40
                        spacing: 20
                        visible: root.selectedTopicId !== ""

                        AppButton { text: "All topics"; iconPath: "M19 12H5M12 19l-7-7 7-7"; onClicked: root.goToFeed(root.feedFilter) }

                        Rectangle {
                            visible: root.currentTopic && !root.currentTopic.placeholder && (!backend || !backend.nodeReady)
                            Layout.fillWidth: true
                            Layout.preferredHeight: offlineText.implicitHeight + 28
                            color: Qt.rgba(theme.warn.r, theme.warn.g, theme.warn.b, 0.08)
                            radius: theme.radiusSm
                            border.width: 1
                            border.color: Qt.rgba(theme.warn.r, theme.warn.g, theme.warn.b, 0.32)
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 12
                                Icon {
                                    Layout.alignment: Qt.AlignTop
                                    implicitWidth: 18; implicitHeight: 18
                                    stroke: theme.warnText
                                    hasCircle: true; ccx: 12; ccy: 12; cr: 10
                                    d: "M12 8v4M12 16h.01"
                                }
                                Text {
                                    id: offlineText
                                    Layout.fillWidth: true
                                    text: "You're offline. Replies are saved on this device and will send once a peer is reachable."
                                    color: theme.warnText
                                    wrapMode: Text.Wrap
                                }
                            }
                        }

                        // Orphaned topic restore
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 40
                            spacing: 10
                            visible: root.currentTopic && root.currentTopic.placeholder
                            Text { text: "🧩"; font.pixelSize: 32; Layout.alignment: Qt.AlignHCenter }
                            Text {
                                text: "This topic hasn't arrived yet — only a reply to it has."
                                color: theme.text; wrapMode: Text.Wrap; Layout.alignment: Qt.AlignHCenter
                            }
                            Text {
                                text: "Paste its title (shared out of band) to restore it:"
                                color: theme.textTertiary; font.pixelSize: 13; Layout.alignment: Qt.AlignHCenter
                            }
                            AppField { id: restoreTitle; Layout.fillWidth: true; Layout.maximumWidth: 420; Layout.alignment: Qt.AlignHCenter; placeholder: "Topic title…" }
                            Text { id: restoreError; color: theme.danger; font.pixelSize: 12; visible: text.length > 0; Layout.alignment: Qt.AlignHCenter }
                            AppButton {
                                text: "Restore"; primary: true; Layout.alignment: Qt.AlignHCenter
                                onClicked: {
                                    if (restoreTitle.text.trim().length === 0) { restoreError.text = "Paste the topic's title first"; return; }
                                    logos.watch(backend.reconstructTopic(root.selectedTopicId, restoreTitle.text.trim()),
                                        function (err) { if (err) restoreError.text = err; else restoreTitle.text = ""; },
                                        function (err) { restoreError.text = err; });
                                }
                            }
                        }

                        // Locked private topic
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 40
                            spacing: 10
                            visible: root.currentTopic && !root.currentTopic.placeholder && root.currentTopic.isPrivate && root.currentTopic.locked
                            Icon {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: 32; implicitHeight: 32
                                stroke: theme.textFaint
                                hasRect: true; rx: 3; ry: 11; rw: 18; rh: 11; rrad: 2
                                d: "M7 11V7a5 5 0 0 1 10 0v4"
                            }
                            Text { text: "You don't have access to this private topic."; color: theme.text; wrapMode: Text.Wrap; Layout.alignment: Qt.AlignHCenter }
                            Text { text: "Ask a member to invite your encryption key:"; color: theme.textTertiary; font.pixelSize: 13; Layout.alignment: Qt.AlignHCenter }
                            KeyDisplay { Layout.fillWidth: true; Layout.maximumWidth: 420; Layout.alignment: Qt.AlignHCenter; value: backend ? backend.myEncPublicKey : "" }
                        }

                        // Normal thread
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 20
                            visible: root.currentTopic && !root.currentTopic.placeholder && !(root.currentTopic.isPrivate && root.currentTopic.locked)

                            ColumnLayout {
                                spacing: 10
                                Text {
                                    text: root.currentTopic ? root.currentTopic.title : ""
                                    font.family: theme.fontSerif; font.pixelSize: 38; font.weight: Font.Normal
                                    color: theme.text; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                RowLayout {
                                    spacing: 10
                                    RowLayout {
                                        visible: !!root.currentTopic && root.currentTopic.isPrivate
                                        spacing: 5
                                        Icon { implicitWidth: 12; implicitHeight: 12; stroke: theme.textFaint; hasRect: true; rx: 3; ry: 11; rw: 18; rh: 11; rrad: 2; d: "M7 11V7a5 5 0 0 1 10 0v4" }
                                        Text { text: "Private"; color: theme.textFaint; font.pixelSize: 12 }
                                    }
                                    Text { text: root.replyCountFor(root.selectedTopicId) + " replies"; color: theme.textFaint; font.pixelSize: 12 }
                                    Text { text: root.currentTopic ? root.fmtTime(root.currentTopic.ts) : ""; color: theme.textFaint; font.pixelSize: 12 }
                                    Item { Layout.fillWidth: true }
                                    AppButton {
                                        text: "Invite…"
                                        visible: root.currentTopic && root.currentTopic.isPrivate && !root.currentTopic.locked
                                        onClicked: root.activeModal = "invite"
                                    }
                                }
                            }

                            Card {
                                Layout.fillWidth: true
                                Layout.preferredHeight: opCol.implicitHeight + 56
                                radius: theme.radiusLg
                                ColumnLayout {
                                    id: opCol
                                    anchors.fill: parent
                                    anchors.margins: 28
                                    spacing: 16
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 12
                                        IdentityGlyph {
                                            seed: root.currentTopic ? (root.currentTopic.alias || root.currentTopic.author || "?") : "?"
                                            isAnon: root.currentTopic ? (!root.currentTopic.alias && !root.currentTopic.author) : false
                                        }
                                        ColumnLayout {
                                            spacing: 1
                                            RowLayout {
                                                spacing: 6
                                                Text {
                                                    text: root.currentTopic ? (root.currentTopic.alias ? root.currentTopic.alias : (root.currentTopic.author ? ("uid·" + root.shortAddr(root.currentTopic.author)) : "Anonymous")) : ""
                                                    font.family: root.currentTopic && !root.currentTopic.alias && root.currentTopic.author ? theme.fontMono : ""
                                                    font.weight: Font.Medium; font.pixelSize: 15; color: theme.text
                                                }
                                                CopyIconButton {
                                                    visible: !!root.currentTopic && !root.currentTopic.alias && !!root.currentTopic.author
                                                    value: root.currentTopic ? root.currentTopic.author : ""
                                                }
                                            }
                                            Text {
                                                text: root.currentTopic ? (root.currentTopic.alias ? "Alias" : (root.currentTopic.author ? "Unique ID" : "Anonymous")) : ""
                                                font.pixelSize: 12; color: theme.textFaint
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                        DeliveryTimeMark {
                                            Layout.alignment: Qt.AlignTop
                                            messageId: root.selectedTopicId
                                            authorAddr: root.currentTopic ? root.currentTopic.author : ""
                                        }
                                    }
                                    Text {
                                        text: root.currentTopic ? root.currentTopic.body : ""
                                        color: theme.textBody; font.pixelSize: 15; wrapMode: Text.Wrap; Layout.fillWidth: true
                                    }
                                }
                            }

                            Text { text: "Replies"; font.family: theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: theme.text }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 14
                                Text { text: "No replies yet"; color: theme.textFaint; font.pixelSize: 13; visible: repliesModel.count === 0 }
                                Repeater {
                                    model: repliesModel
                                    delegate: Card {
                                        id: replyCard
                                        required property string id
                                        required property string body
                                        required property string author
                                        required property string alias
                                        required property var ts
                                        required property string deliveryState
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: replyCol.implicitHeight + 44
                                        radius: theme.radiusMd
                                        color: replyCard.deliveryState === "failed" ? Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.05) :
                                               (replyCard.deliveryState === "pending" ? Qt.rgba(theme.info.r, theme.info.g, theme.info.b, 0.05) : theme.surface)
                                        border.color: replyCard.deliveryState === "failed" ? Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.45) :
                                               (replyCard.deliveryState === "pending" ? Qt.rgba(theme.info.r, theme.info.g, theme.info.b, 0.35) : theme.borderStrong)
                                        Rectangle {
                                            visible: replyCard.deliveryState === "pending"
                                            anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                                            height: 2
                                            gradient: Gradient {
                                                orientation: Gradient.Horizontal
                                                GradientStop { position: 0.0; color: Qt.rgba(theme.info.r, theme.info.g, theme.info.b, 0) }
                                                GradientStop { position: 0.45; color: theme.info }
                                                GradientStop { position: 1.0; color: Qt.rgba(theme.info.r, theme.info.g, theme.info.b, 0) }
                                            }
                                        }
                                        ColumnLayout {
                                            id: replyCol
                                            anchors.fill: parent
                                            anchors.margins: 22
                                            spacing: 12
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 10
                                                IdentityGlyph {
                                                    seed: replyCard.alias || replyCard.author || "?"
                                                    isAnon: !replyCard.alias && !replyCard.author
                                                    size: 36
                                                }
                                                Text {
                                                    text: replyCard.alias ? replyCard.alias : (replyCard.author ? ("uid·" + root.shortAddr(replyCard.author)) : "Anonymous")
                                                    font.weight: Font.Medium; font.pixelSize: 14; color: theme.text
                                                }
                                                CopyIconButton {
                                                    visible: !replyCard.alias && !!replyCard.author
                                                    value: replyCard.author
                                                }
                                                Rectangle {
                                                    visible: !!root.backend && replyCard.author === root.backend.myAddress
                                                    implicitWidth: youText.implicitWidth + 16; implicitHeight: 22; radius: 11
                                                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                                                    Text { id: youText; anchors.centerIn: parent; text: "You"; font.pixelSize: 11; font.weight: Font.DemiBold; color: theme.warnText }
                                                }
                                                Item { Layout.fillWidth: true }
                                                DeliveryTimeMark { messageId: replyCard.id; authorAddr: replyCard.author }
                                            }
                                            Text { text: replyCard.body; color: theme.textBody; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                        }
                                    }
                                }
                            }

                            Card {
                                Layout.fillWidth: true
                                Layout.preferredHeight: composerCol.implicitHeight + 36
                                radius: theme.radiusLg
                                ColumnLayout {
                                    id: composerCol
                                    anchors.fill: parent
                                    anchors.margins: 18
                                    spacing: 12
                                    RowLayout {
                                        Text { text: "Reply as:"; color: theme.textFaint; font.pixelSize: 13 }
                                        AppButton {
                                            text: root.postMode === "signed" ? ("Signed — " + (backend ? backend.myLabel : "")) :
                                                  (root.postMode === "alias" ? ("Alias — " + (root.aliasText || "(set a name below)")) : "Anonymous")
                                            onClicked: root.postMode = root.postMode === "signed" ? "alias" : (root.postMode === "alias" ? "anonymous" : "signed")
                                        }
                                        AppField {
                                            visible: root.postMode === "alias"
                                            Layout.preferredWidth: 160
                                            placeholder: "Display name…"
                                            text: root.aliasText
                                            onTextChanged: root.aliasText = text
                                        }
                                    }
                                    AppArea { id: replyField; Layout.fillWidth: true; Layout.preferredHeight: 70; placeholder: "Add to the discussion" }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text { text: "Draft stays on this device until it's sent"; color: theme.textFaint; font.pixelSize: 12; Layout.fillWidth: true }
                                        AppButton {
                                            text: "Post reply"; primary: true
                                            onClicked: {
                                                if (replyField.text.trim().length === 0 || !root.selectedTopicId) return;
                                                root.callBackend(backend.replyToTopic(root.selectedTopicId, replyField.text,
                                                    root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                                                replyField.text = "";
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 40 }
                }
            }

            // === Compose ===
            Flickable {
                contentWidth: width
                contentHeight: composeContent.implicitHeight
                clip: true
                ColumnLayout {
                    id: composeContent
                    width: parent.width
                    spacing: 0
                    Item { Layout.preferredHeight: 40 }
                    ColumnLayout {
                        Layout.maximumWidth: 1040
                        Layout.alignment: Qt.AlignHCenter
                        Layout.margins: 40
                        spacing: 24

                        AppButton { text: "All topics"; iconPath: "M19 12H5M12 19l-7-7 7-7"; onClicked: root.goToFeed("topics") }
                        Text { text: "New topic"; font.family: theme.fontSerif; font.pixelSize: 42; color: theme.text }

                        RowLayout {
                            spacing: 40
                            Layout.alignment: Qt.AlignTop

                            ColumnLayout {
                                Layout.preferredWidth: 560
                                spacing: 24

                                ColumnLayout {
                                    spacing: 6
                                    Text { text: "Title"; font.pixelSize: 13; font.weight: Font.Medium; color: theme.textSecondary }
                                    AppField { id: newTitle; big: true; Layout.fillWidth: true; placeholder: "What do you want to talk about?" }
                                }
                                ColumnLayout {
                                    spacing: 6
                                    Text { text: "Body"; font.pixelSize: 13; font.weight: Font.Medium; color: theme.textSecondary }
                                    AppArea { id: newBody; Layout.fillWidth: true; Layout.preferredHeight: 160; placeholder: "Give people enough context to reply well." }
                                }

                                ColumnLayout {
                                    spacing: 12
                                    Text { text: "Post as"; font.family: theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: theme.text }
                                    RowLayout {
                                        spacing: 12
                                        Repeater {
                                            model: [
                                                { id: "signed", title: "Unique ID", desc: "A stable pseudonymous ID. Readers can tell your posts apart and build trust over time." },
                                                { id: "alias", title: "Alias", desc: "A name you choose. Not tied to any signing key." },
                                                { id: "anonymous", title: "Anonymous", desc: "No name and no ID. Nothing ties this post to your other posts." }
                                            ]
                                            delegate: Rectangle {
                                                id: modeCard
                                                required property var modelData
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: modeCol.implicitHeight + 36
                                                radius: theme.radiusMd
                                                property bool selected: root.postMode === modelData.id
                                                color: selected ? theme.navActiveBg : theme.surface
                                                border.width: selected ? 1.5 : 1
                                                border.color: selected ? theme.accent : theme.borderStrong
                                                ColumnLayout {
                                                    id: modeCol
                                                    anchors.fill: parent
                                                    anchors.margins: 18
                                                    spacing: 10
                                                    RowLayout {
                                                        Layout.fillWidth: true
                                                        IdentityGlyph {
                                                            seed: backend ? backend.myAddress : "?"
                                                            isAnon: modeCard.modelData.id === "anonymous"
                                                            size: 36
                                                        }
                                                        Item { Layout.fillWidth: true }
                                                        Rectangle {
                                                            width: 18; height: 18; radius: 9
                                                            border.width: 1.5; border.color: modeCard.selected ? theme.accent : theme.textFaint
                                                            Rectangle { anchors.centerIn: parent; width: 9; height: 9; radius: 4.5; color: theme.accent; visible: modeCard.selected }
                                                        }
                                                    }
                                                    Text { text: modeCard.modelData.title; font.weight: Font.DemiBold; font.pixelSize: 14; color: theme.text }
                                                    Text { text: modeCard.modelData.desc; font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                                }
                                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.postMode = modeCard.modelData.id }
                                            }
                                        }
                                    }
                                    AppField {
                                        visible: root.postMode === "alias"
                                        Layout.fillWidth: true
                                        placeholder: "Display name…"
                                        text: root.aliasText
                                        onTextChanged: root.aliasText = text
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 6
                                    spacing: 12
                                    ListModel { id: privateMembersModel }
                                    AppCheckbox {
                                        id: privateCheckbox
                                        label: "Private topic"
                                        checked: root.privateMode
                                        onCheckedChanged: root.privateMode = checked
                                    }
                                    ColumnLayout {
                                        visible: root.privateMode
                                        Layout.fillWidth: true
                                        spacing: 10
                                        Text {
                                            text: "Only the members whose encryption keys you add below (plus you) will be able to read this topic."
                                            font.pixelSize: 12; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            AppField {
                                                id: memberKeyInput
                                                Layout.fillWidth: true
                                                mono: true
                                                placeholder: "Member's encryption key…"
                                            }
                                            AppButton {
                                                text: "+"
                                                onClicked: {
                                                    var v = memberKeyInput.text.trim();
                                                    if (v.length === 0) return;
                                                    privateMembersModel.append({ key: v });
                                                    memberKeyInput.text = "";
                                                }
                                            }
                                        }
                                        Flow {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            Repeater {
                                                model: privateMembersModel
                                                delegate: KeyChip {
                                                    required property string key
                                                    required property int index
                                                    value: key
                                                    onRemoveRequested: privateMembersModel.remove(index)
                                                }
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 10
                                    AppButton { text: "Cancel"; onClicked: root.goToFeed("topics") }
                                    Item { Layout.fillWidth: true }
                                    AppButton {
                                        text: "Post topic"; primary: true
                                        onClicked: {
                                            if (newTitle.text.trim().length === 0) { root.lastError = "A topic needs a title"; return; }
                                            if (root.privateMode) {
                                                var members = [];
                                                for (var i = 0; i < privateMembersModel.count; i++)
                                                    members.push(privateMembersModel.get(i).key);
                                                root.callBackend(backend.createPrivateTopic(newTitle.text, newBody.text, members,
                                                    root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                                                privateMembersModel.clear();
                                                root.privateMode = false;
                                            } else {
                                                root.callBackend(backend.createTopic(newTitle.text, newBody.text,
                                                    root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                                            }
                                            newTitle.text = ""; newBody.text = "";
                                            root.goToFeed("topics");
                                        }
                                    }
                                }
                            }

                            // Live preview
                            ColumnLayout {
                                Layout.preferredWidth: 320
                                Layout.alignment: Qt.AlignTop
                                spacing: 14
                                Text { text: "HOW IT WILL APPEAR"; font.pixelSize: 11; font.weight: Font.DemiBold; color: theme.textFaint }
                                Card {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: previewCol.implicitHeight + 44
                                    radius: theme.radiusMd
                                    ColumnLayout {
                                        id: previewCol
                                        anchors.fill: parent
                                        anchors.margins: 22
                                        spacing: 12
                                        RowLayout {
                                            spacing: 12
                                            IdentityGlyph {
                                                seed: root.postMode === "alias" ? (root.aliasText || "?") : (backend ? backend.myAddress : "?")
                                                isAnon: root.postMode === "anonymous"
                                            }
                                            ColumnLayout {
                                                spacing: 1
                                                Text {
                                                    text: root.postMode === "signed" ? (backend ? backend.myLabel : "") :
                                                          (root.postMode === "alias" ? (root.aliasText || "(unnamed)") : "Anonymous")
                                                    font.weight: Font.DemiBold; font.pixelSize: 14; color: theme.text
                                                }
                                                Text {
                                                    text: (root.postMode === "signed" ? "Unique ID" : (root.postMode === "alias" ? "Alias" : "No identity")) + " · just now"
                                                    font.pixelSize: 12; color: theme.textFaint
                                                }
                                            }
                                        }
                                        Text {
                                            text: newTitle.text.length > 0 ? newTitle.text : "Your title appears here"
                                            font.family: theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium; color: theme.text
                                            wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                        Text {
                                            text: "Your first lines show in the topic list, next to this identity."
                                            font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: linkCol.implicitHeight + 28
                                    radius: theme.radiusMd
                                    color: theme.surface
                                    border.width: 1; border.color: theme.border
                                    ColumnLayout {
                                        id: linkCol
                                        anchors.fill: parent
                                        anchors.margins: 16
                                        spacing: 4
                                        Text { text: "Who can link this post"; font.pixelSize: 13; font.weight: Font.DemiBold; color: theme.textSecondary }
                                        Text {
                                            text: root.postMode === "anonymous" ? "Nobody. This post carries no identity, so it can't be linked to your other posts or to you." :
                                                  (root.postMode === "alias" ? "Anyone who recognizes this alias. It's not cryptographically tied to your signed account." :
                                                  "Anyone — this is your persistent signed identity, stable across every topic.")
                                            font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Item { Layout.preferredHeight: 40 }
                }
            }

            // === Identities ===
            Flickable {
                contentWidth: width
                contentHeight: idContent.implicitHeight
                clip: true
                ColumnLayout {
                    id: idContent
                    width: parent.width
                    spacing: 0
                    Item { Layout.preferredHeight: 40 }
                    ColumnLayout {
                        Layout.maximumWidth: 1000
                        Layout.alignment: Qt.AlignHCenter
                        Layout.margins: 40
                        spacing: 32

                        ColumnLayout {
                            spacing: 8
                            Text { text: "Identities"; font.family: theme.fontSerif; font.pixelSize: 42; color: theme.text }
                            Text {
                                text: "Accounts you can post from. Each one is separate, and nothing connects them unless you choose to."
                                color: theme.textTertiary; wrapMode: Text.Wrap; Layout.maximumWidth: 560
                            }
                        }

                        Text { visible: root.lastError.length > 0; text: root.lastError; color: theme.danger; font.pixelSize: 13 }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 3
                            columnSpacing: 16
                            rowSpacing: 16

                            Repeater {
                                model: accountsModel
                                delegate: Rectangle {
                                    id: accCard
                                    required property string keyId
                                    required property string label
                                    property bool active: !!root.backend && keyId === root.backend.myAddress
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: accCol.implicitHeight + 48
                                    radius: theme.radiusLg
                                    color: active ? theme.surfaceRaised : theme.surface
                                    border.width: active ? 1.5 : 1
                                    border.color: active ? theme.accent : theme.borderStrong
                                    ColumnLayout {
                                        id: accCol
                                        anchors.fill: parent
                                        anchors.margins: 24
                                        spacing: 18
                                        RowLayout {
                                            spacing: 14
                                            IdentityGlyph { seed: accCard.keyId; size: 56 }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1
                                                Text { text: accCard.label; font.family: theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium; color: theme.text; elide: Text.ElideRight }
                                                RowLayout {
                                                    spacing: 6
                                                    Text { text: "uid·" + root.shortAddr(accCard.keyId); font.family: theme.fontMono; font.pixelSize: 12; color: theme.textFaint }
                                                    CopyIconButton { value: accCard.keyId }
                                                }
                                            }
                                        }
                                        Rectangle {
                                            visible: accCard.active
                                            implicitWidth: activeText.implicitWidth + 20; implicitHeight: 24; radius: 12
                                            color: Qt.rgba(theme.success.r, theme.success.g, theme.success.b, 0.14)
                                            Text { id: activeText; anchors.centerIn: parent; text: "Active"; font.pixelSize: 12; font.weight: Font.DemiBold; color: theme.success }
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            AppButton {
                                                visible: accCard.active
                                                text: "Edit alias"
                                                onClicked: { root.activeModal = "renameaccount" }
                                            }
                                            AppButton {
                                                visible: !accCard.active
                                                text: "Switch to this account"
                                                onClicked: root.callBackend(backend.selectAccount(accCard.keyId))
                                            }
                                            AppButton {
                                                visible: accCard.active
                                                text: "Delete"
                                                enabled2: accountsModel.count > 1
                                                onClicked: root.callBackend(backend.deleteAccount(accCard.keyId))
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                id: addAccountTile
                                Layout.fillWidth: true
                                Layout.preferredHeight: 180
                                Shape {
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    ShapePath {
                                        strokeWidth: 1.5
                                        strokeColor: theme.borderStronger
                                        strokeStyle: ShapePath.DashLine
                                        dashPattern: [3, 3]
                                        fillColor: "transparent"
                                        capStyle: ShapePath.RoundCap
                                        PathSvg {
                                            property real r: theme.radiusLg
                                            property real w: addAccountTile.width
                                            property real h: addAccountTile.height
                                            path: "M " + r + ",0 H " + (w - r) + " A " + r + " " + r + " 0 0 1 " + w + "," + r +
                                                  " V " + (h - r) + " A " + r + " " + r + " 0 0 1 " + (w - r) + "," + h +
                                                  " H " + r + " A " + r + " " + r + " 0 0 1 0," + (h - r) +
                                                  " V " + r + " A " + r + " " + r + " 0 0 1 " + r + ",0 Z"
                                        }
                                    }
                                }
                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 10
                                    Icon { Layout.alignment: Qt.AlignHCenter; implicitWidth: 20; implicitHeight: 20; stroke: theme.textSecondary; d: "M12 5v14M5 12h14" }
                                    Text { text: "Add account"; font.weight: Font.Medium; color: theme.textSecondary; Layout.alignment: Qt.AlignHCenter }
                                    Text {
                                        text: "A separate account with its own ID"
                                        font.pixelSize: 12; color: theme.textFaint
                                        wrapMode: Text.Wrap; Layout.maximumWidth: 180
                                        horizontalAlignment: Text.AlignHCenter
                                        Layout.alignment: Qt.AlignHCenter
                                    }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.activeModal = "newaccount" }
                            }
                        }

                        AppButton {
                            text: "Share my encryption key"
                            onClicked: root.activeModal = "sharekey"
                            iconPath: "M7 11V7a5 5 0 0 1 10 0v4"
                            iconHasRect: true
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 14
                            Text { text: "Used in topics"; font.family: theme.fontSerif; font.pixelSize: 24; font.weight: Font.Medium; color: theme.text }
                            Card {
                                Layout.fillWidth: true
                                // Same fix as the feed list above: implicitHeight (only
                                // what's actually visible), not the unfiltered total count.
                                Layout.preferredHeight: usedRepeater.count === 0 ? 70 : Math.max(58, usedList.implicitHeight)
                                radius: theme.radiusMd
                                Text {
                                    anchors.centerIn: parent
                                    visible: usedRepeater.count === 0
                                    text: "Nothing yet"
                                    color: theme.textFaint
                                }
                                ColumnLayout {
                                    id: usedList
                                    anchors.fill: parent
                                    spacing: 0
                                    Repeater {
                                        id: usedRepeater
                                        model: topicsModel
                                        delegate: Rectangle {
                                            id: usedRow
                                            required property string topicId
                                            required property string title
                                            required property string author
                                            required property string alias
                                            required property var ts
                                            required property bool placeholder
                                            visible: !placeholder && root.isMine(topicId, author)
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: visible ? 58 : 0
                                            color: usedMa.containsMouse ? theme.hover : "transparent"
                                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: theme.border; visible: usedRow.visible }
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: 14
                                                spacing: 14
                                                visible: usedRow.visible
                                                IdentityGlyph { seed: usedRow.alias || usedRow.author || "?"; size: 32 }
                                                Text { text: usedRow.title || "(untitled)"; font.family: theme.fontSerif; font.pixelSize: 15; color: theme.text; elide: Text.ElideRight; Layout.fillWidth: true }
                                                Text { text: root.fmtTime(usedRow.ts); font.pixelSize: 12; color: theme.textFaint }
                                            }
                                            MouseArea {
                                                id: usedMa
                                                anchors.fill: parent
                                                visible: usedRow.visible
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.goToThread(usedRow.topicId, { topicId: usedRow.topicId, title: usedRow.title, body: "",
                                                    author: usedRow.author, alias: usedRow.alias, ts: usedRow.ts, isPrivate: false, locked: false, placeholder: false, deliveryState: "" })
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Item { Layout.preferredHeight: 40 }
                }
            }
        }
    }

    // ── Modals ───────────────────────────────────────────────────────────────
    ModalScrim {}

    // Invite
    Rectangle {
        visible: root.activeModal === "invite"
        anchors.centerIn: parent
        z: 101
        width: 380
        height: inviteCol.implicitHeight + 32
        radius: theme.radiusLg
        color: theme.surfaceRaised
        border.width: 1; border.color: theme.borderStrong
        ColumnLayout {
            id: inviteCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            RowLayout {
                spacing: 8
                Icon { implicitWidth: 18; implicitHeight: 18; stroke: theme.text; d: "M4 4h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M22 6l-10 7L2 6" }
                Text { text: "Invite to private topic"; font.pixelSize: 16; font.weight: Font.DemiBold; color: theme.text }
            }
            Text {
                text: "Paste the new member's encryption key (not their signing address)."
                font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { id: inviteKey; Layout.fillWidth: true; mono: true; placeholder: "Member encryption key…" }
            Text { id: inviteError; color: theme.danger; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Invite"; primary: true
                    onClicked: {
                        if (inviteKey.text.trim().length === 0) { inviteError.text = "Paste a key first"; return; }
                        root.callBackend(backend.inviteToPrivateTopic(root.selectedTopicId, inviteKey.text.trim()));
                        inviteKey.text = ""; inviteError.text = "";
                        root.activeModal = "";
                    }
                }
            }
        }
    }

    // Share my key
    Rectangle {
        visible: root.activeModal === "sharekey"
        anchors.centerIn: parent
        z: 101
        width: 400
        height: shareCol.implicitHeight + 32
        radius: theme.radiusLg
        color: theme.surfaceRaised
        border.width: 1; border.color: theme.borderStrong
        ColumnLayout {
            id: shareCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            RowLayout {
                spacing: 8
                Icon { implicitWidth: 18; implicitHeight: 18; stroke: theme.text; hasRect: true; rx: 3; ry: 11; rw: 18; rh: 11; rrad: 2; d: "M7 11V7a5 5 0 0 1 10 0v4" }
                Text { text: "Your encryption key"; font.pixelSize: 16; font.weight: Font.DemiBold; color: theme.text }
            }
            Text {
                text: "Share this with someone (out of band) to let them invite you to a private topic."
                font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            KeyDisplay { Layout.fillWidth: true; value: backend ? backend.myEncPublicKey : "" }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                AppButton { text: "Close"; onClicked: root.activeModal = "" }
            }
        }
    }

    // New account
    Rectangle {
        visible: root.activeModal === "newaccount"
        anchors.centerIn: parent
        z: 101
        width: 360
        height: newAccCol.implicitHeight + 32
        radius: theme.radiusLg
        color: theme.surfaceRaised
        border.width: 1; border.color: theme.borderStrong
        ColumnLayout {
            id: newAccCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "New account"; font.pixelSize: 16; font.weight: Font.DemiBold; color: theme.text }
            Text { text: "Mints a new signing key and switches to it."; font.pixelSize: 13; color: theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true }
            AppField { id: newAccName; Layout.fillWidth: true; placeholder: "Name (optional)" }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Create"; primary: true
                    onClicked: {
                        root.callBackend(backend.createAccount(newAccName.text.trim()));
                        newAccName.text = "";
                        root.activeModal = "";
                    }
                }
            }
        }
    }

    // Rename account
    Rectangle {
        visible: root.activeModal === "renameaccount"
        anchors.centerIn: parent
        z: 101
        width: 360
        height: renameCol.implicitHeight + 32
        radius: theme.radiusLg
        color: theme.surfaceRaised
        border.width: 1; border.color: theme.borderStrong
        ColumnLayout {
            id: renameCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "Rename account"; font.pixelSize: 16; font.weight: Font.DemiBold; color: theme.text }
            AppField {
                id: renameInput
                Layout.fillWidth: true
                placeholder: "Account name"
                text: root.activeModal === "renameaccount" ? (backend ? backend.myLabel : "") : ""
            }
            Text { id: renameError; color: theme.danger; font.pixelSize: 12; visible: text.length > 0 }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Rename"; primary: true
                    onClicked: {
                        if (renameInput.text.trim().length === 0) { renameError.text = "An account needs a name"; return; }
                        root.callBackend(backend.renameAccount(backend.myAddress, renameInput.text.trim()));
                        renameError.text = "";
                        root.activeModal = "";
                    }
                }
            }
        }
    }

}
