pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

// Native QML forum UI ("Commons"), bound directly to the logos_forum backend
// replica's PROPs/SIGNALs/SLOTs — no WebView, no HTML/JS bridge. Visual
// design follows a Claude Design mockup (dark theme, sidebar nav, serif/mono
// type system, pixel-art identicons); see AGENTS.md for the handoff notes on
// what was adapted vs. simplified against real backend data.
Item {
    id: root

    // ── Theme ────────────────────────────────────────────────────────────────
    QtObject {
        id: Theme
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
    property string aliasText: ""
    property string lastError: ""
    property string activeModal: "" // "", "private", "invite", "sharekey", "newaccount", "renameaccount"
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
        return state === "failed" ? Theme.danger : (state === "sent" || state === "propagated" ? Theme.success : Theme.info);
    }
    function isMine(id, author) {
        return !!root.deliveryStates[id] || (!!author && !!root.backend && author === root.backend.myAddress);
    }
    function isOutboxState(state) { return state === "pending" || state === "failed"; }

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
        var palette = Theme.glyphColors;
        return palette[root.hashString(seed || "?") % palette.length];
    }
    function shortAddr(a) {
        if (!a) return "";
        return a.length > 10 ? (a.substring(0, 4) + "…" + a.substring(a.length - 2)) : a;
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
    }

    function rebuildRepliesModel() {
        repliesModel.clear();
        var arr = repliesByTopic[root.selectedTopicId] || [];
        for (var i = 0; i < arr.length; i++) repliesModel.append(arr[i]);
    }

    function replyCountFor(topicId) {
        return (repliesByTopic[topicId] || []).length;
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

    function maybeLoadBacklog() {
        if (root.backlogLoaded || !root.ready || !root.backend) return;
        root.backlogLoaded = true;
        logos.watch(backend.loadBacklog(), function (json) {
            var list = [];
            try { list = JSON.parse(json); } catch (e) { root.log("backlog parse error: " + e); return; }
            for (var i = 0; i < list.length; i++) {
                var p = list[i];
                if (p.kind === "topic") root.upsertTopic(p.id, p.title, p.body, p.author, p.alias, p.ts, !!p.isPrivate, !!p.locked);
                else root.upsertReply(p.id, p.topicId, p.body, p.author, p.alias, p.ts);
            }
            root.log("backlog restored: " + list.length + " item(s)");
        }, function (err) {
            root.log("backlog load failed: " + err);
            root.backlogLoaded = false;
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
        property bool primary: false
        property bool enabled2: true
        signal clicked()
        implicitWidth: label.implicitWidth + 28
        implicitHeight: 44
        radius: Theme.radiusSm
        color: !enabled2 ? Theme.surface : (primary ? Theme.accent : (ma.containsMouse ? Theme.hover : "transparent"))
        Behavior on color { ColorAnimation { duration: 100 } }
        border.width: primary ? 0 : 1
        border.color: Theme.borderStronger
        Text {
            id: label
            anchors.centerIn: parent
            text: btn.text
            font.pixelSize: 14
            font.weight: btn.primary ? Font.DemiBold : Font.Normal
            color: !btn.enabled2 ? Theme.textFaint : (btn.primary ? Theme.accentInk : Theme.textSecondary)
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
        implicitHeight: big ? 56 : 44
        radius: Theme.radiusSm
        color: Theme.surface
        border.width: 1
        border.color: input.activeFocus ? Theme.info : Theme.borderStronger
        Behavior on border.color { ColorAnimation { duration: 100 } }
        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            verticalAlignment: TextInput.AlignVCenter
            font.pixelSize: field.big ? 20 : 14
            font.family: field.big ? Theme.fontSerif : ""
            color: Theme.text
            selectionColor: Theme.info
            clip: true
            Text {
                visible: input.text.length === 0
                text: field.placeholder
                color: Theme.textPlaceholder
                font: input.font
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    component AppArea: Rectangle {
        id: area
        property alias text: input.text
        property string placeholder: ""
        radius: Theme.radiusSm
        color: Theme.surface
        border.width: 1
        border.color: input.activeFocus ? Theme.info : Theme.borderStronger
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
                color: Theme.text
                selectionColor: Theme.info
                Text {
                    visible: input.text.length === 0
                    text: area.placeholder
                    color: Theme.textPlaceholder
                    font.pixelSize: 14
                }
            }
        }
    }

    component Card: Rectangle {
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1
        border.color: Theme.borderStrong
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

    // 5x5 pixel-art identicon, or a simple "anonymous" glyph when isAnon.
    component IdentityGlyph: Rectangle {
        id: glyphRoot
        property string seed: ""
        property bool isAnon: false
        property int size: 44
        width: size
        height: size
        radius: size * 0.27
        color: Theme.iconBg
        border.width: isAnon ? 1 : 0
        border.color: Theme.borderStronger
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
        Text {
            visible: glyphRoot.isAnon
            anchors.centerIn: parent
            text: "?"
            font.pixelSize: glyphRoot.size * 0.4
            color: Theme.textFaint
        }
    }

    component NavItem: Rectangle {
        id: navItem
        property string label: ""
        property string icon: ""
        property bool active: false
        property int badge: 0
        signal activated()
        Layout.fillWidth: true
        Layout.preferredHeight: 44
        radius: Theme.radiusSm
        color: active ? Theme.navActiveBg : (navMa.containsMouse ? Theme.hover : "transparent")
        Behavior on color { ColorAnimation { duration: 80 } }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 12
            Text { text: navItem.icon; font.pixelSize: 16 }
            Text {
                text: navItem.label
                font.pixelSize: 14
                font.weight: navItem.active ? Font.DemiBold : Font.Normal
                color: navItem.active ? Theme.text : Theme.textTertiary
                Layout.fillWidth: true
            }
            Rectangle {
                visible: navItem.badge > 0
                implicitWidth: Math.max(22, badgeText.implicitWidth + 14)
                implicitHeight: 22
                radius: 11
                color: Qt.rgba(Theme.info.r, Theme.info.g, Theme.info.b, 0.16)
                Text {
                    id: badgeText
                    anchors.centerIn: parent
                    text: navItem.badge
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: Theme.infoBg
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

    // ── Root background + layout ─────────────────────────────────────────────
    Rectangle { anchors.fill: parent; color: Theme.pageBg }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ── Sidebar ──────────────────────────────────────────────────────────
        ColumnLayout {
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
                            Rectangle { x: 0; width: 18; height: 18; radius: 9; color: "transparent"; border.width: 1.6; border.color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
                            Rectangle { x: 10; width: 18; height: 18; radius: 9; color: "transparent"; border.width: 1.6; border.color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                        }
                        Text { text: "Commons"; font.family: Theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: Theme.text }
                    }

                    // Identity card
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 64
                        radius: Theme.radiusMd
                        color: Theme.surfaceRaised
                        border.width: 1
                        border.color: Theme.border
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
                                    font.pixelSize: 14; font.weight: Font.Medium; color: Theme.text
                                    elide: Text.ElideRight; Layout.fillWidth: true
                                }
                                Text {
                                    text: "uid·" + root.shortAddr(backend ? backend.myAddress : "")
                                    font.family: Theme.fontMono; font.pixelSize: 12; color: Theme.textFaint
                                }
                            }
                            Text { text: "⌄"; font.pixelSize: 16; color: Theme.textFaint }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.currentView = "identities" }
                    }

                    // Primary nav
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        NavItem {
                            label: "Topics"; icon: "☰"
                            active: root.currentView === "forum" && root.feedFilter === "topics"
                            onActivated: root.goToFeed("topics")
                        }
                        NavItem {
                            label: "My posts"; icon: "📝"
                            active: root.currentView === "forum" && root.feedFilter === "mine"
                            onActivated: root.goToFeed("mine")
                        }
                        NavItem {
                            label: "Outbox"; icon: "📤"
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
                            label: "Identities"; icon: "👤"
                            active: root.currentView === "identities"
                            onActivated: root.currentView = "identities"
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Network status
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: statusCol.implicitHeight + 28
                        radius: Theme.radiusMd
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.border
                        ColumnLayout {
                            id: statusCol
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 10
                            RowLayout {
                                spacing: 8
                                Rectangle { width: 8; height: 8; radius: 4; color: backend && backend.nodeReady ? Theme.success : Theme.warn }
                                Text {
                                    text: backend ? backend.status : "Starting…"
                                    font.pixelSize: 12; font.weight: Font.Medium
                                    color: backend && backend.nodeReady ? Theme.text : Theme.warnText
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Delivery"; font.pixelSize: 11; color: Theme.textFaint; Layout.fillWidth: true }
                                Text { text: backend && backend.nodeReady ? "live" : "connecting"; font.family: Theme.fontMono; font.pixelSize: 11; color: Theme.textTertiary }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Topic"; font.pixelSize: 11; color: Theme.textFaint; Layout.fillWidth: true; elide: Text.ElideRight }
                                Text { text: backend ? backend.topic : ""; font.family: Theme.fontMono; font.pixelSize: 11; color: Theme.textTertiary; elide: Text.ElideLeft; Layout.preferredWidth: 90; horizontalAlignment: Text.AlignRight }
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
                                    font.family: Theme.fontSerif; font.pixelSize: 42; font.weight: Font.Normal; color: Theme.text
                                }
                                Text {
                                    text: root.feedFilter === "mine" ? "Everything you've posted, under any identity." :
                                          (root.feedFilter === "outbox" ? "Posts still sending or waiting for a reachable peer." :
                                          "Open, educational discussion with no server in the middle and no profile that follows you around.")
                                    color: Theme.textTertiary
                                    wrapMode: Text.Wrap
                                    Layout.maximumWidth: 480
                                }
                            }
                            AppButton {
                                text: "+  New topic"
                                primary: true
                                onClicked: root.currentView = "compose"
                            }
                        }

                        Card {
                            Layout.fillWidth: true
                            Layout.preferredHeight: feedList.count === 0 ? 160 : (feedList.count * 94)
                            radius: Theme.radiusLg

                            Text {
                                anchors.centerIn: parent
                                visible: feedRepeater.count === 0
                                text: root.feedFilter === "outbox" ? "Nothing waiting to send" :
                                      (root.feedFilter === "mine" ? "You haven't posted yet" : "No topics yet — start one above")
                                color: Theme.textFaint
                            }

                            ColumnLayout {
                                id: feedList
                                property int count: feedRepeater.count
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
                                                 (root.feedFilter === "outbox" && root.isOutboxState(deliveryState))
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: visible ? 94 : 0
                                        color: rowMa.containsMouse ? Theme.hover : "transparent"
                                        Behavior on color { ColorAnimation { duration: 80 } }
                                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.border; visible: feedRow.visible }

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
                                                    Text { text: feedRow.isPrivate ? "🔒" : ""; font.pixelSize: 13 }
                                                    Text {
                                                        text: feedRow.placeholder ? "New topic — click to restore" :
                                                              (feedRow.isPrivate && feedRow.locked ? "Locked private topic" : (feedRow.title || "(untitled)"))
                                                        font.family: Theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium
                                                        font.italic: feedRow.placeholder || (feedRow.isPrivate && feedRow.locked)
                                                        color: feedRow.placeholder ? Theme.textFaint : Theme.text
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                    DeliveryBadge { state: feedRow.deliveryState }
                                                }
                                                Text {
                                                    text: feedRow.placeholder ? "A reply arrived before this topic — restore it to read the thread" :
                                                          (feedRow.isPrivate && feedRow.locked ? "" : feedRow.body)
                                                    color: Theme.textTertiary
                                                    font.pixelSize: 13
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    Layout.fillWidth: true
                                                }
                                                RowLayout {
                                                    visible: !feedRow.placeholder
                                                    spacing: 10
                                                    Text { text: feedRow.alias ? feedRow.alias : (feedRow.author ? "uid" : "Anonymous"); color: Theme.textSecondary; font.pixelSize: 13 }
                                                    Text { text: feedRow.author ? ("·" + root.shortAddr(feedRow.author)) : ""; font.family: Theme.fontMono; font.pixelSize: 12; color: Theme.textFaint }
                                                }
                                            }
                                            ColumnLayout {
                                                visible: !feedRow.placeholder
                                                Layout.alignment: Qt.AlignTop
                                                spacing: 2
                                                Text { text: "💬 " + root.replyCountFor(feedRow.topicId); color: Theme.textSecondary; font.pixelSize: 13; Layout.alignment: Qt.AlignRight }
                                                Text { text: root.fmtTime(feedRow.ts); color: Theme.textFaint; font.pixelSize: 12; Layout.alignment: Qt.AlignRight }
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

                        AppButton { text: "←  All topics"; onClicked: root.goToFeed(root.feedFilter) }

                        Rectangle {
                            visible: root.currentTopic && !root.currentTopic.placeholder && (!backend || !backend.nodeReady)
                            Layout.fillWidth: true
                            Layout.preferredHeight: offlineText.implicitHeight + 28
                            color: Qt.rgba(Theme.warn.r, Theme.warn.g, Theme.warn.b, 0.08)
                            radius: Theme.radiusSm
                            border.width: 1
                            border.color: Qt.rgba(Theme.warn.r, Theme.warn.g, Theme.warn.b, 0.32)
                            Text {
                                id: offlineText
                                anchors.fill: parent
                                anchors.margins: 14
                                text: "⚠️  You're offline. Replies are saved on this device and will send once a peer is reachable."
                                color: Theme.warnText
                                wrapMode: Text.Wrap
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
                                color: Theme.text; wrapMode: Text.Wrap; Layout.alignment: Qt.AlignHCenter
                            }
                            Text {
                                text: "Paste its title (shared out of band) to restore it:"
                                color: Theme.textTertiary; font.pixelSize: 13; Layout.alignment: Qt.AlignHCenter
                            }
                            AppField { id: restoreTitle; Layout.fillWidth: true; Layout.maximumWidth: 420; Layout.alignment: Qt.AlignHCenter; placeholder: "Topic title…" }
                            Text { id: restoreError; color: Theme.danger; font.pixelSize: 12; visible: text.length > 0; Layout.alignment: Qt.AlignHCenter }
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
                            Text { text: "🔒"; font.pixelSize: 32; Layout.alignment: Qt.AlignHCenter }
                            Text { text: "You don't have access to this private topic."; color: Theme.text; wrapMode: Text.Wrap; Layout.alignment: Qt.AlignHCenter }
                            Text { text: "Ask a member to invite your encryption key:"; color: Theme.textTertiary; font.pixelSize: 13; Layout.alignment: Qt.AlignHCenter }
                            AppField { Layout.fillWidth: true; Layout.maximumWidth: 420; Layout.alignment: Qt.AlignHCenter; text: backend ? backend.myEncPublicKey : "" }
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
                                    font.family: Theme.fontSerif; font.pixelSize: 38; font.weight: Font.Normal
                                    color: Theme.text; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                RowLayout {
                                    spacing: 10
                                    Text { text: root.currentTopic && root.currentTopic.isPrivate ? "🔒 Private" : ""; color: Theme.textFaint; font.pixelSize: 12 }
                                    Text { text: root.replyCountFor(root.selectedTopicId) + " replies"; color: Theme.textFaint; font.pixelSize: 12 }
                                    Text { text: root.currentTopic ? root.fmtTime(root.currentTopic.ts) : ""; color: Theme.textFaint; font.pixelSize: 12 }
                                    DeliveryBadge { state: root.currentTopic ? root.currentTopic.deliveryState : "" }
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
                                radius: Theme.radiusLg
                                ColumnLayout {
                                    id: opCol
                                    anchors.fill: parent
                                    anchors.margins: 28
                                    spacing: 16
                                    RowLayout {
                                        spacing: 12
                                        IdentityGlyph {
                                            seed: root.currentTopic ? (root.currentTopic.alias || root.currentTopic.author || "?") : "?"
                                            isAnon: root.currentTopic ? (!root.currentTopic.alias && !root.currentTopic.author) : false
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Text {
                                                text: root.currentTopic ? (root.currentTopic.alias ? root.currentTopic.alias : (root.currentTopic.author ? ("uid·" + root.shortAddr(root.currentTopic.author)) : "Anonymous")) : ""
                                                font.family: root.currentTopic && !root.currentTopic.alias && root.currentTopic.author ? Theme.fontMono : ""
                                                font.weight: Font.Medium; font.pixelSize: 15; color: Theme.text
                                            }
                                            Text {
                                                text: (root.currentTopic ? (root.currentTopic.alias ? "Alias" : (root.currentTopic.author ? "Unique ID" : "Anonymous")) : "") +
                                                      (root.currentTopic && root.fmtTime(root.currentTopic.ts) ? ("  ·  " + root.fmtTime(root.currentTopic.ts)) : "")
                                                font.pixelSize: 12; color: Theme.textFaint
                                            }
                                        }
                                    }
                                    Text {
                                        text: root.currentTopic ? root.currentTopic.body : ""
                                        color: Theme.textBody; font.pixelSize: 15; wrapMode: Text.Wrap; Layout.fillWidth: true
                                    }
                                }
                            }

                            Text { text: "Replies"; font.family: Theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: Theme.text }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 14
                                Text { text: "No replies yet"; color: Theme.textFaint; font.pixelSize: 13; visible: repliesModel.count === 0 }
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
                                        radius: Theme.radiusMd
                                        color: root.isMine(replyCard.id, replyCard.author) && replyCard.deliveryState ? Qt.rgba(Theme.info.r, Theme.info.g, Theme.info.b, 0.05) : Theme.surface
                                        ColumnLayout {
                                            id: replyCol
                                            anchors.fill: parent
                                            anchors.margins: 22
                                            spacing: 12
                                            RowLayout {
                                                spacing: 10
                                                IdentityGlyph {
                                                    seed: replyCard.alias || replyCard.author || "?"
                                                    isAnon: !replyCard.alias && !replyCard.author
                                                    size: 36
                                                }
                                                Text {
                                                    text: replyCard.alias ? replyCard.alias : (replyCard.author ? ("uid·" + root.shortAddr(replyCard.author)) : "Anonymous")
                                                    font.weight: Font.Medium; font.pixelSize: 14; color: Theme.text
                                                }
                                                Rectangle {
                                                    visible: !!root.backend && replyCard.author === root.backend.myAddress
                                                    implicitWidth: youText.implicitWidth + 16; implicitHeight: 22; radius: 11
                                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                                    Text { id: youText; anchors.centerIn: parent; text: "You"; font.pixelSize: 11; font.weight: Font.DemiBold; color: Theme.warnText }
                                                }
                                                Item { Layout.fillWidth: true }
                                                DeliveryBadge { state: replyCard.deliveryState }
                                                Text { text: root.fmtTime(replyCard.ts); font.pixelSize: 12; color: Theme.textFaint; visible: !replyCard.deliveryState }
                                            }
                                            Text { text: replyCard.body; color: Theme.textBody; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                        }
                                    }
                                }
                            }

                            Card {
                                Layout.fillWidth: true
                                Layout.preferredHeight: composerCol.implicitHeight + 36
                                radius: Theme.radiusLg
                                ColumnLayout {
                                    id: composerCol
                                    anchors.fill: parent
                                    anchors.margins: 18
                                    spacing: 12
                                    RowLayout {
                                        Text { text: "Reply as:"; color: Theme.textFaint; font.pixelSize: 13 }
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
                                        Text { text: "Draft stays on this device until it's sent"; color: Theme.textFaint; font.pixelSize: 12; Layout.fillWidth: true }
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

                        AppButton { text: "←  All topics"; onClicked: root.goToFeed("topics") }
                        Text { text: "New topic"; font.family: Theme.fontSerif; font.pixelSize: 42; color: Theme.text }

                        RowLayout {
                            spacing: 40
                            Layout.alignment: Qt.AlignTop

                            ColumnLayout {
                                Layout.preferredWidth: 560
                                spacing: 24

                                ColumnLayout {
                                    spacing: 6
                                    Text { text: "Title"; font.pixelSize: 13; font.weight: Font.Medium; color: Theme.textSecondary }
                                    AppField { id: newTitle; big: true; Layout.fillWidth: true; placeholder: "What do you want to talk about?" }
                                }
                                ColumnLayout {
                                    spacing: 6
                                    Text { text: "Body"; font.pixelSize: 13; font.weight: Font.Medium; color: Theme.textSecondary }
                                    AppArea { id: newBody; Layout.fillWidth: true; Layout.preferredHeight: 160; placeholder: "Give people enough context to reply well." }
                                }

                                ColumnLayout {
                                    spacing: 12
                                    Text { text: "Post as"; font.family: Theme.fontSerif; font.pixelSize: 22; font.weight: Font.Medium; color: Theme.text }
                                    RowLayout {
                                        spacing: 12
                                        Repeater {
                                            model: [
                                                { id: "signed", title: "Unique ID", desc: "A stable pseudonymous ID. Readers can tell your posts apart and build trust over time.", icon: "" },
                                                { id: "alias", title: "Alias", desc: "A name you choose. Not tied to any signing key.", icon: "👤" },
                                                { id: "anonymous", title: "Anonymous", desc: "No name and no ID. Nothing ties this post to your other posts.", icon: "" }
                                            ]
                                            delegate: Rectangle {
                                                id: modeCard
                                                required property var modelData
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: modeCol.implicitHeight + 36
                                                radius: Theme.radiusMd
                                                property bool selected: root.postMode === modelData.id
                                                color: selected ? Theme.navActiveBg : Theme.surface
                                                border.width: selected ? 1.5 : 1
                                                border.color: selected ? Theme.accent : Theme.borderStrong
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
                                                            border.width: 1.5; border.color: modeCard.selected ? Theme.accent : Theme.textFaint
                                                            Rectangle { anchors.centerIn: parent; width: 9; height: 9; radius: 4.5; color: Theme.accent; visible: modeCard.selected }
                                                        }
                                                    }
                                                    Text { text: modeCard.modelData.title; font.weight: Font.DemiBold; font.pixelSize: 14; color: Theme.text }
                                                    Text { text: modeCard.modelData.desc; font.pixelSize: 12.5; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true }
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

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 10
                                    AppButton { text: "Cancel"; onClicked: root.goToFeed("topics") }
                                    Item { Layout.fillWidth: true }
                                    AppButton {
                                        text: "Private…"
                                        onClicked: root.activeModal = "private"
                                    }
                                    AppButton {
                                        text: "Post topic"; primary: true
                                        onClicked: {
                                            if (newTitle.text.trim().length === 0) { root.lastError = "A topic needs a title"; return; }
                                            root.callBackend(backend.createTopic(newTitle.text, newBody.text,
                                                root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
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
                                Text { text: "HOW IT WILL APPEAR"; font.pixelSize: 11; font.weight: Font.DemiBold; color: Theme.textFaint }
                                Card {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: previewCol.implicitHeight + 44
                                    radius: Theme.radiusMd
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
                                                    font.weight: Font.DemiBold; font.pixelSize: 14; color: Theme.text
                                                }
                                                Text {
                                                    text: (root.postMode === "signed" ? "Unique ID" : (root.postMode === "alias" ? "Alias" : "No identity")) + " · just now"
                                                    font.pixelSize: 12; color: Theme.textFaint
                                                }
                                            }
                                        }
                                        Text {
                                            text: newTitle.text.length > 0 ? newTitle.text : "Your title appears here"
                                            font.family: Theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium; color: Theme.text
                                            wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                        Text {
                                            text: "Your first lines show in the topic list, next to this identity."
                                            font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: linkCol.implicitHeight + 28
                                    radius: Theme.radiusMd
                                    color: Theme.surface
                                    border.width: 1; border.color: Theme.border
                                    ColumnLayout {
                                        id: linkCol
                                        anchors.fill: parent
                                        anchors.margins: 16
                                        spacing: 4
                                        Text { text: "Who can link this post"; font.pixelSize: 13; font.weight: Font.DemiBold; color: Theme.textSecondary }
                                        Text {
                                            text: root.postMode === "anonymous" ? "Nobody. This post carries no identity, so it can't be linked to your other posts or to you." :
                                                  (root.postMode === "alias" ? "Anyone who recognizes this alias. It's not cryptographically tied to your signed account." :
                                                  "Anyone — this is your persistent signed identity, stable across every topic.")
                                            font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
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
                            Text { text: "Identities"; font.family: Theme.fontSerif; font.pixelSize: 42; color: Theme.text }
                            Text {
                                text: "Accounts you can post from. Each one is separate, and nothing connects them unless you choose to."
                                color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.maximumWidth: 560
                            }
                        }

                        Text { visible: root.lastError.length > 0; text: root.lastError; color: Theme.danger; font.pixelSize: 13 }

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
                                    radius: Theme.radiusLg
                                    color: active ? Theme.surfaceRaised : Theme.surface
                                    border.width: active ? 1.5 : 1
                                    border.color: active ? Theme.accent : Theme.borderStrong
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
                                                Text { text: accCard.label; font.family: Theme.fontSerif; font.pixelSize: 20; font.weight: Font.Medium; color: Theme.text; elide: Text.ElideRight }
                                                Text { text: "uid·" + root.shortAddr(accCard.keyId); font.family: Theme.fontMono; font.pixelSize: 12; color: Theme.textFaint }
                                            }
                                        }
                                        Rectangle {
                                            visible: accCard.active
                                            implicitWidth: activeText.implicitWidth + 20; implicitHeight: 24; radius: 12
                                            color: Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.14)
                                            Text { id: activeText; anchors.centerIn: parent; text: "Active"; font.pixelSize: 12; font.weight: Font.DemiBold; color: Theme.success }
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

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 180
                                radius: Theme.radiusLg
                                color: "transparent"
                                border.width: 1.5
                                border.color: Theme.borderStronger
                                Component.onCompleted: {} // dashed look not natively supported; solid is close enough
                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 10
                                    Text { text: "➕"; font.pixelSize: 22; Layout.alignment: Qt.AlignHCenter }
                                    Text { text: "Add account"; font.weight: Font.Medium; color: Theme.textSecondary; Layout.alignment: Qt.AlignHCenter }
                                    Text {
                                        text: "A separate account with its own ID"
                                        font.pixelSize: 12; color: Theme.textFaint
                                        wrapMode: Text.Wrap; Layout.maximumWidth: 180
                                        horizontalAlignment: Text.AlignHCenter
                                        Layout.alignment: Qt.AlignHCenter
                                    }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.activeModal = "newaccount" }
                            }
                        }

                        AppButton { text: "🔑  Share my encryption key"; onClicked: root.activeModal = "sharekey" }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 14
                            Text { text: "Used in topics"; font.family: Theme.fontSerif; font.pixelSize: 24; font.weight: Font.Medium; color: Theme.text }
                            Card {
                                Layout.fillWidth: true
                                Layout.preferredHeight: usedList.count === 0 ? 70 : (usedList.count * 58)
                                radius: Theme.radiusMd
                                Text {
                                    anchors.centerIn: parent
                                    visible: usedRepeater.count === 0
                                    text: "Nothing yet"
                                    color: Theme.textFaint
                                }
                                ColumnLayout {
                                    id: usedList
                                    property int count: usedRepeater.count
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
                                            color: usedMa.containsMouse ? Theme.hover : "transparent"
                                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.border; visible: usedRow.visible }
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: 14
                                                spacing: 14
                                                visible: usedRow.visible
                                                IdentityGlyph { seed: usedRow.alias || usedRow.author || "?"; size: 32 }
                                                Text { text: usedRow.title || "(untitled)"; font.family: Theme.fontSerif; font.pixelSize: 15; color: Theme.text; elide: Text.ElideRight; Layout.fillWidth: true }
                                                Text { text: root.fmtTime(usedRow.ts); font.pixelSize: 12; color: Theme.textFaint }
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

    // Private topic
    Rectangle {
        visible: root.activeModal === "private"
        anchors.centerIn: parent
        z: 101
        width: 400
        height: col.implicitHeight + 32
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1; border.color: Theme.borderStrong
        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "🔒  New private topic"; font.pixelSize: 16; font.weight: Font.DemiBold; color: Theme.text }
            Text {
                text: "Only the members whose encryption keys you paste below (plus you) will be able to read this topic."
                font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { id: ptTitle; Layout.fillWidth: true; placeholder: "Topic title…" }
            AppArea { id: ptBody; Layout.fillWidth: true; Layout.preferredHeight: 56; placeholder: "Opening message (optional)…" }
            AppArea { id: ptMembers; Layout.fillWidth: true; Layout.preferredHeight: 64; placeholder: "Member encryption keys, one per line…" }
            Text { id: ptError; color: Theme.danger; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Create"; primary: true
                    onClicked: {
                        if (ptTitle.text.trim().length === 0) { ptError.text = "A topic needs a title"; return; }
                        var members = ptMembers.text.split("\n").map(function (s) { return s.trim(); }).filter(function (s) { return s.length > 0; });
                        root.callBackend(backend.createPrivateTopic(ptTitle.text, ptBody.text, members,
                            root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                        ptTitle.text = ""; ptBody.text = ""; ptMembers.text = ""; ptError.text = "";
                        root.activeModal = "";
                        root.goToFeed("topics");
                    }
                }
            }
        }
    }

    // Invite
    Rectangle {
        visible: root.activeModal === "invite"
        anchors.centerIn: parent
        z: 101
        width: 380
        height: inviteCol.implicitHeight + 32
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1; border.color: Theme.borderStrong
        ColumnLayout {
            id: inviteCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "✉️  Invite to private topic"; font.pixelSize: 16; font.weight: Font.DemiBold; color: Theme.text }
            Text {
                text: "Paste the new member's encryption key (not their signing address)."
                font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { id: inviteKey; Layout.fillWidth: true; placeholder: "Member encryption key…" }
            Text { id: inviteError; color: Theme.danger; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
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
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1; border.color: Theme.borderStrong
        ColumnLayout {
            id: shareCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "🔑  Your encryption key"; font.pixelSize: 16; font.weight: Font.DemiBold; color: Theme.text }
            Text {
                text: "Share this with someone (out of band) to let them invite you to a private topic."
                font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { Layout.fillWidth: true; text: backend ? backend.myEncPublicKey : "" }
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
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1; border.color: Theme.borderStrong
        ColumnLayout {
            id: newAccCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "New account"; font.pixelSize: 16; font.weight: Font.DemiBold; color: Theme.text }
            Text { text: "Mints a new signing key and switches to it."; font.pixelSize: 13; color: Theme.textTertiary; wrapMode: Text.Wrap; Layout.fillWidth: true }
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
        radius: Theme.radiusLg
        color: Theme.surfaceRaised
        border.width: 1; border.color: Theme.borderStrong
        ColumnLayout {
            id: renameCol
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10
            Text { text: "Rename account"; font.pixelSize: 16; font.weight: Font.DemiBold; color: Theme.text }
            AppField {
                id: renameInput
                Layout.fillWidth: true
                placeholder: "Account name"
                text: root.activeModal === "renameaccount" ? (backend ? backend.myLabel : "") : ""
            }
            Text { id: renameError; color: Theme.danger; font.pixelSize: 12; visible: text.length > 0 }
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
