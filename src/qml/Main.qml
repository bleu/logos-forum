pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

// Native QML forum UI, bound directly to the logos_forum backend replica's
// PROPs/SIGNALs/SLOTs — no WebView, no HTML/JS bridge. All forum state
// (topics, replies, accounts) is kept in QML ListModels here.
Item {
    id: root

    function log(msg) { console.log("[logos_forum qml] " + msg); }

    readonly property var backend: logos.module("logos_forum")
    property bool ready: false
    property bool backlogLoaded: false

    property string selectedTopicId: ""
    property var currentTopic: null // explicit copy of the selected topic's data, kept
                                     // in sync in upsertTopic() and the click handler —
                                     // avoids relying on ListModel mutations to retrigger
                                     // a derived property binding automatically.
    property string postMode: "signed" // "signed" | "alias" | "anonymous"
    property string aliasText: ""
    property string lastError: ""
    property string activeModal: "" // "", "private", "invite", "account", "sharekey"
    property string accountModalMode: "create" // "create" | "rename" | "delete"
    property var repliesByTopic: ({})

    ListModel { id: topicsModel }
    ListModel { id: repliesModel }
    ListModel { id: accountsModel }

    // ── Helpers ──────────────────────────────────────────────────────────────
    function currentAlias() { return root.aliasText.trim(); }
    function shortAddr(a) {
        if (!a) return "";
        return a.length > 16 ? (a.substring(0, 8) + "…" + a.substring(a.length - 6)) : a;
    }
    function fmtTime(ns) {
        if (!ns) return "";
        var ms = Number(ns) / 1e6;
        if (!isFinite(ms) || ms <= 0) return "";
        var d = new Date(ms);
        return d.toLocaleDateString() + " " + d.toLocaleTimeString().slice(0, 5);
    }
    function escapeForDisplay(s) { return s || ""; }

    function findTopicIndex(id) {
        for (var i = 0; i < topicsModel.count; i++)
            if (topicsModel.get(i).topicId === id) return i;
        return -1;
    }

    function upsertTopic(id, title, body, author, alias, ts, isPrivate, locked) {
        var entry = { topicId: id, title: title || "", body: body || "", author: author || "",
                       alias: alias || "", ts: ts || 0, isPrivate: !!isPrivate, locked: !!locked };
        var idx = findTopicIndex(id);
        if (idx >= 0) topicsModel.set(idx, entry);
        else topicsModel.insert(0, entry);
        if (id === root.selectedTopicId) {
            root.currentTopic = entry;
            rebuildRepliesModel();
        }
    }

    function upsertReply(id, topicId, body, author, alias, ts) {
        if (!repliesByTopic[topicId]) repliesByTopic[topicId] = [];
        var arr = repliesByTopic[topicId];
        var replaced = false;
        for (var i = 0; i < arr.length; i++) {
            if (arr[i].id === id) {
                arr[i] = { id: id, body: body || "", author: author || "", alias: alias || "", ts: ts || 0 };
                replaced = true;
                break;
            }
        }
        if (!replaced) arr.push({ id: id, body: body || "", author: author || "", alias: alias || "", ts: ts || 0 });
        if (topicId === root.selectedTopicId) rebuildRepliesModel();
    }

    function rebuildRepliesModel() {
        repliesModel.clear();
        var arr = repliesByTopic[root.selectedTopicId] || [];
        for (var i = 0; i < arr.length; i++) repliesModel.append(arr[i]);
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
        implicitWidth: label.implicitWidth + 24
        implicitHeight: 34
        radius: height / 2
        color: !enabled2 ? "#e2e4e8" : (primary ? (ma.pressed ? "#0060a8" : (ma.containsMouse ? "#1484d7" : "#0079d3")) : (ma.containsMouse ? "#edeef0" : "#f6f7f8"))
        border.width: primary ? 0 : 1
        border.color: "#d7dadc"
        Text {
            id: label
            anchors.centerIn: parent
            text: btn.text
            font.pixelSize: 13
            font.bold: btn.primary
            color: !btn.enabled2 ? "#a8aaac" : (btn.primary ? "#ffffff" : "#1a1a1b")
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
        implicitHeight: 38
        radius: 6
        color: "#ffffff"
        border.width: 1
        border.color: input.activeFocus ? "#0079d3" : "#edeff1"
        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            font.pixelSize: 13
            clip: true
            Text {
                visible: input.text.length === 0
                text: field.placeholder
                color: "#898989"
                font.pixelSize: 13
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    component AppArea: Rectangle {
        id: area
        property alias text: input.text
        property string placeholder: ""
        radius: 6
        color: "#ffffff"
        border.width: 1
        border.color: input.activeFocus ? "#0079d3" : "#edeff1"
        Flickable {
            anchors.fill: parent
            anchors.margins: 8
            contentHeight: input.height
            clip: true
            TextEdit {
                id: input
                width: parent.width
                wrapMode: TextEdit.Wrap
                font.pixelSize: 13
                Text {
                    visible: input.text.length === 0
                    text: area.placeholder
                    color: "#898989"
                    font.pixelSize: 13
                }
            }
        }
    }

    component SectionCard: Rectangle {
        radius: 8
        color: "#ffffff"
        border.width: 1
        border.color: "#ccc"
    }

    component ModalScrim: Rectangle {
        id: scrim
        anchors.fill: parent
        color: "#00000080"
        visible: root.activeModal !== ""
        z: 100
        MouseArea { anchors.fill: parent; onClicked: root.activeModal = "" }
    }

    // ── Layout ───────────────────────────────────────────────────────────────
    Rectangle { anchors.fill: parent; color: "#dae0e6" }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Header
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 60
            color: "#ffffff"
            border.width: 0
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#edeff1" }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 20
                anchors.rightMargin: 20
                spacing: 16

                ColumnLayout {
                    spacing: 2
                    RowLayout {
                        spacing: 8
                        Text { text: "👾"; font.pixelSize: 20 }
                        Text { text: "Logos Forum"; font.pixelSize: 19; font.bold: true; color: "#1a1a1b" }
                        Text {
                            text: backend ? backend.appVersion : ""
                            font.pixelSize: 11
                            color: "#878a8c"
                        }
                    }
                    RowLayout {
                        spacing: 6
                        Rectangle {
                            width: 8; height: 8; radius: 4
                            color: backend && backend.nodeReady ? "#46d160" : "#ffb000"
                        }
                        Text {
                            text: (backend ? backend.status : "Starting…") + (backend && backend.topic ? ("  ·  " + backend.topic) : "")
                            font.pixelSize: 11
                            color: "#878a8c"
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Post-as mode
                RowLayout {
                    spacing: 10
                    Text { text: "Post as:"; font.pixelSize: 12; color: "#1a1a1b"; font.bold: true }
                    Repeater {
                        model: ["signed", "alias", "anonymous"]
                        delegate: RowLayout {
                            required property string modelData
                            spacing: 4
                            Rectangle {
                                width: 14; height: 14; radius: 7
                                border.width: 1.5
                                border.color: root.postMode === modelData ? "#0079d3" : "#878a8c"
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 7; height: 7; radius: 3.5
                                    color: "#0079d3"
                                    visible: root.postMode === modelData
                                }
                                MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: root.postMode = modelData }
                            }
                            Text {
                                text: modelData === "signed" ? "Signed account" : (modelData === "alias" ? "Alias" : "Anonymous")
                                font.pixelSize: 12
                                color: "#1a1a1b"
                                MouseArea { anchors.fill: parent; onClicked: root.postMode = modelData }
                            }
                        }
                    }
                    AppField {
                        visible: root.postMode === "alias"
                        Layout.preferredWidth: 130
                        placeholder: "Display name…"
                        text: root.aliasText
                        onTextChanged: root.aliasText = text
                    }
                }

                // Identity
                RowLayout {
                    spacing: 6
                    Text {
                        text: backend && backend.myLabel ? (backend.myLabel + "  (" + root.shortAddr(backend.myAddress) + ")") : "Preparing identity…"
                        font.pixelSize: 12
                        color: "#1a1a1b"
                    }
                    AppButton { text: "Switch"; visible: accountsModel.count > 1; onClicked: root.activeModal = "switch" }
                    AppButton { text: "New"; onClicked: { root.accountModalMode = "create"; root.activeModal = "account" } }
                    AppButton { text: "Rename"; onClicked: { root.accountModalMode = "rename"; root.activeModal = "account" } }
                    AppButton { text: "Delete"; enabled2: accountsModel.count > 1; onClicked: { root.accountModalMode = "delete"; root.activeModal = "account" } }
                    AppButton { text: "Share key"; onClicked: root.activeModal = "sharekey" }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Layout.leftMargin: 20
            visible: root.lastError.length > 0
            text: root.lastError
            color: "#ea0027"
            font.pixelSize: 12
        }

        // Body
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 20
            spacing: 20

            // Feed / thread column
            ColumnLayout {
                Layout.preferredWidth: 640
                Layout.fillHeight: true
                spacing: 12

                // Feed (topic list) — hidden while a thread is open
                SectionCard {
                    visible: root.selectedTopicId === ""
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ListView {
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                        model: topicsModel
                        spacing: 0

                        Text {
                            anchors.centerIn: parent
                            visible: topicsModel.count === 0
                            text: "No topics yet — create one on the right"
                            color: "#878a8c"
                            font.pixelSize: 13
                        }

                        delegate: Rectangle {
                            id: topicDelegate
                            required property string topicId
                            required property string title
                            required property string body
                            required property string author
                            required property string alias
                            required property var ts
                            required property bool isPrivate
                            required property bool locked
                            width: ListView.view.width
                            height: 78
                            color: topicMa.containsMouse ? "#f6f7f8" : "#ffffff"
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#edeff1" }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 4
                                RowLayout {
                                    spacing: 6
                                    Text { text: topicDelegate.isPrivate ? "🔒" : ""; font.pixelSize: 13 }
                                    Text {
                                        text: topicDelegate.isPrivate && topicDelegate.locked ? "Locked private topic" : (topicDelegate.title || "(untitled)")
                                        font.pixelSize: 15
                                        font.bold: true
                                        font.italic: topicDelegate.isPrivate && topicDelegate.locked
                                        color: "#1a1a1b"
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                                Text {
                                    text: topicDelegate.isPrivate && topicDelegate.locked ? "" : topicDelegate.body
                                    font.pixelSize: 12
                                    color: "#787c7e"
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                    Layout.fillWidth: true
                                }
                                Text {
                                    text: "posted by " + (topicDelegate.alias ? topicDelegate.alias : (topicDelegate.author ? root.shortAddr(topicDelegate.author) : "anonymous")) +
                                          (root.fmtTime(topicDelegate.ts) ? ("  ·  " + root.fmtTime(topicDelegate.ts)) : "")
                                    font.pixelSize: 11
                                    color: "#878a8c"
                                }
                            }
                            MouseArea {
                                id: topicMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.selectedTopicId = topicDelegate.topicId;
                                    root.currentTopic = { topicId: topicDelegate.topicId, title: topicDelegate.title, body: topicDelegate.body,
                                        author: topicDelegate.author, alias: topicDelegate.alias, ts: topicDelegate.ts,
                                        isPrivate: topicDelegate.isPrivate, locked: topicDelegate.locked };
                                    root.rebuildRepliesModel();
                                }
                            }
                        }
                    }
                }

                // Thread view
                SectionCard {
                    visible: root.selectedTopicId !== ""
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            AppButton { text: "← All topics"; onClicked: root.selectedTopicId = "" }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: root.currentTopic && root.currentTopic.isPrivate
                                text: "🔒 Private"
                                font.pixelSize: 12
                                color: "#878a8c"
                            }
                            AppButton {
                                text: "Invite…"
                                visible: root.currentTopic && root.currentTopic.isPrivate && !root.currentTopic.locked
                                onClicked: root.activeModal = "invite"
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.currentTopic && root.currentTopic.isPrivate && root.currentTopic.locked

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 8
                                width: 420
                                Text { text: "🔒"; font.pixelSize: 32; Layout.alignment: Qt.AlignHCenter }
                                Text {
                                    text: "You don't have access to this private topic."
                                    font.pixelSize: 14
                                    color: "#1a1a1b"
                                    wrapMode: Text.Wrap
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Text {
                                    text: "Ask a member to invite your encryption key:"
                                    font.pixelSize: 12
                                    color: "#787c7e"
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                AppField {
                                    Layout.fillWidth: true
                                    text: backend ? backend.myEncPublicKey : ""
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: !(root.currentTopic && root.currentTopic.isPrivate && root.currentTopic.locked)
                            spacing: 10

                            Text {
                                text: root.currentTopic ? root.currentTopic.title : ""
                                font.pixelSize: 20
                                font.bold: true
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                            Text {
                                text: {
                                    var t = root.currentTopic;
                                    if (!t) return "";
                                    return "posted by " + (t.alias ? t.alias : (t.author ? root.shortAddr(t.author) : "anonymous")) +
                                           (root.fmtTime(t.ts) ? ("  ·  " + root.fmtTime(t.ts)) : "");
                                }
                                font.pixelSize: 12
                                color: "#878a8c"
                            }
                            Text {
                                text: root.currentTopic ? root.currentTopic.body : ""
                                font.pixelSize: 14
                                color: "#1a1a1b"
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                            Rectangle { Layout.fillWidth: true; height: 1; color: "#edeff1" }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: repliesModel
                                spacing: 10
                                delegate: ColumnLayout {
                                    id: replyDelegate
                                    required property string body
                                    required property string author
                                    required property string alias
                                    required property var ts
                                    width: ListView.view.width
                                    spacing: 2
                                    Text {
                                        text: "↳ " + (replyDelegate.alias ? replyDelegate.alias : (replyDelegate.author ? root.shortAddr(replyDelegate.author) : "anonymous")) +
                                              (root.fmtTime(replyDelegate.ts) ? ("  ·  " + root.fmtTime(replyDelegate.ts)) : "")
                                        font.pixelSize: 11
                                        color: "#878a8c"
                                    }
                                    Text {
                                        text: replyDelegate.body
                                        font.pixelSize: 13
                                        color: "#1a1a1b"
                                        wrapMode: Text.Wrap
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 14
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                AppField {
                                    id: replyField
                                    Layout.fillWidth: true
                                    placeholder: "Write a reply…"
                                }
                                AppButton {
                                    text: "Reply"
                                    primary: true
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

            // Sidebar
            ColumnLayout {
                Layout.preferredWidth: 300
                Layout.fillHeight: true
                spacing: 16

                SectionCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: createCol.implicitHeight + 28

                    ColumnLayout {
                        id: createCol
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 8

                        Text { text: "Create a topic"; font.pixelSize: 14; font.bold: true }
                        AppField { id: newTitle; Layout.fillWidth: true; placeholder: "Title" }
                        AppArea { id: newBody; Layout.fillWidth: true; Layout.preferredHeight: 70; placeholder: "Text (optional)" }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            AppButton {
                                text: "Create topic"
                                primary: true
                                Layout.fillWidth: true
                                onClicked: {
                                    if (newTitle.text.trim().length === 0) { root.lastError = "A topic needs a title"; return; }
                                    root.callBackend(backend.createTopic(newTitle.text, newBody.text,
                                        root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                                    newTitle.text = ""; newBody.text = "";
                                }
                            }
                            AppButton { text: "Private…"; onClicked: root.activeModal = "private" }
                        }
                    }
                }

                SectionCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: aboutCol.implicitHeight + 28
                    ColumnLayout {
                        id: aboutCol
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 6
                        Text { text: "About this node"; font.pixelSize: 14; font.bold: true }
                        Text { text: "Status: " + (backend ? backend.status : ""); font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true }
                        Text { text: "Topic: " + (backend ? backend.topic : ""); font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true }
                        Text { text: "Topics loaded: " + topicsModel.count; font.pixelSize: 12; color: "#787c7e" }
                    }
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
        width: 380
        height: col.implicitHeight + 32
        radius: 10
        color: "#ffffff"
        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8
            Text { text: "New private topic"; font.pixelSize: 15; font.bold: true }
            Text {
                text: "Only the members whose encryption keys you paste below (plus you) will be able to read this topic."
                font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { id: ptTitle; Layout.fillWidth: true; placeholder: "Topic title…" }
            AppArea { id: ptBody; Layout.fillWidth: true; Layout.preferredHeight: 50; placeholder: "Opening message (optional)…" }
            AppArea { id: ptMembers; Layout.fillWidth: true; Layout.preferredHeight: 60; placeholder: "Member encryption keys, one per line…" }
            Text { id: ptError; color: "#ea0027"; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Create"
                    primary: true
                    onClicked: {
                        if (ptTitle.text.trim().length === 0) { ptError.text = "A topic needs a title"; return; }
                        var members = ptMembers.text.split("\n").map(function (s) { return s.trim(); }).filter(function (s) { return s.length > 0; });
                        root.callBackend(backend.createPrivateTopic(ptTitle.text, ptBody.text, members,
                            root.postMode === "alias" ? root.currentAlias() : "", root.postMode === "anonymous"));
                        ptTitle.text = ""; ptBody.text = ""; ptMembers.text = ""; ptError.text = "";
                        root.activeModal = "";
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
        width: 360
        height: inviteCol.implicitHeight + 32
        radius: 10
        color: "#ffffff"
        ColumnLayout {
            id: inviteCol
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8
            Text { text: "Invite to private topic"; font.pixelSize: 15; font.bold: true }
            Text {
                text: "Paste the new member's encryption key (not their signing address)."
                font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { id: inviteKey; Layout.fillWidth: true; placeholder: "Member encryption key…" }
            Text { id: inviteError; color: "#ea0027"; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: "Invite"
                    primary: true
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
        width: 380
        height: shareCol.implicitHeight + 32
        radius: 10
        color: "#ffffff"
        ColumnLayout {
            id: shareCol
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8
            Text { text: "Your encryption key"; font.pixelSize: 15; font.bold: true }
            Text {
                text: "Share this with someone (out of band) to let them invite you to a private topic."
                font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField { Layout.fillWidth: true; text: backend ? backend.myEncPublicKey : "" }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                AppButton { text: "Close"; onClicked: root.activeModal = "" }
            }
        }
    }

    // Account create/rename/delete
    Rectangle {
        visible: root.activeModal === "account"
        anchors.centerIn: parent
        z: 101
        width: 360
        height: accCol.implicitHeight + 32
        radius: 10
        color: "#ffffff"
        ColumnLayout {
            id: accCol
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8
            Text {
                text: root.accountModalMode === "create" ? "New account" :
                      (root.accountModalMode === "rename" ? "Rename account" : "Delete account?")
                font.pixelSize: 15; font.bold: true
            }
            Text {
                visible: root.accountModalMode === "create"
                text: "Mints a new signing key and switches to it."
                font.pixelSize: 12; color: "#787c7e"; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            Text {
                visible: root.accountModalMode === "delete"
                text: "“" + (backend ? backend.myLabel : "") + "” (" + root.shortAddr(backend ? backend.myAddress : "") + ") — its signing key is destroyed permanently."
                font.pixelSize: 12; color: "#c0392b"; wrapMode: Text.Wrap; Layout.fillWidth: true
            }
            AppField {
                id: accInput
                visible: root.accountModalMode !== "delete"
                Layout.fillWidth: true
                placeholder: root.accountModalMode === "create" ? "Name (optional)" : "Account name"
                text: root.accountModalMode === "rename" && root.activeModal === "account" ? (backend ? backend.myLabel : "") : ""
            }
            Text { id: accError; color: "#ea0027"; font.pixelSize: 12; visible: text.length > 0; wrapMode: Text.Wrap; Layout.fillWidth: true }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                AppButton { text: "Cancel"; onClicked: root.activeModal = "" }
                AppButton {
                    text: root.accountModalMode === "create" ? "Create" : (root.accountModalMode === "rename" ? "Rename" : "Delete")
                    primary: true
                    onClicked: {
                        if (root.accountModalMode === "create") {
                            root.callBackend(backend.createAccount(accInput.text.trim()));
                        } else if (root.accountModalMode === "rename") {
                            if (accInput.text.trim().length === 0) { accError.text = "An account needs a name"; return; }
                            root.callBackend(backend.renameAccount(backend.myAddress, accInput.text.trim()));
                        } else {
                            root.callBackend(backend.deleteAccount(backend.myAddress));
                        }
                        accInput.text = ""; accError.text = "";
                        root.activeModal = "";
                    }
                }
            }
        }
    }

    // Switch account
    Rectangle {
        visible: root.activeModal === "switch"
        anchors.centerIn: parent
        z: 101
        width: 320
        height: 280
        radius: 10
        color: "#ffffff"
        ColumnLayout {
            id: switchCol
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8
            Text { text: "Switch account"; font.pixelSize: 15; font.bold: true }
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: accountsModel
                spacing: 4
                delegate: Rectangle {
                    id: accountDelegate
                    required property string keyId
                    required property string label
                    width: ListView.view.width
                    height: 36
                    radius: 6
                    color: accountDelegate.keyId === (backend ? backend.myAddress : "") ? "#edeff1" : (swMa.containsMouse ? "#f6f7f8" : "#ffffff")
                    Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 8; text: accountDelegate.label }
                    MouseArea {
                        id: swMa
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: { root.callBackend(backend.selectAccount(accountDelegate.keyId)); root.activeModal = "" }
                    }
                }
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                AppButton { text: "Close"; onClicked: root.activeModal = "" }
            }
        }
    }
}
