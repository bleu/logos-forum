import QtQuick
import QtQuick.Layouts
import QtWebView

import "WebResources.js" as Res

// Thin bridge between the logos_forum backend replica and an HTML/JS/CSS
// forum UI running in a QtWebView. All forum state (topics, replies,
// placeholders, formatting) lives in the web page's own JS — this file only
// forwards backend PROPs/SIGNALs to the page and drains page-originated
// actions back into backend SLOT calls. See src/web/app.html for the UI
// itself; WebResources.js wraps it as a loadable string (QtWebView has no
// qrc:/file: loading guarantee across platforms, so the page is embedded
// rather than loaded from a sibling path).
Item {
    id: root

    function log(msg) { console.log("[logos_forum qml] " + msg); }

    readonly property var backend: logos.module("logos_forum")
    property bool ready: false
    property bool pageLoaded: false
    property bool backlogLoaded: false
    property bool drainInFlight: false

    // ── Backend -> page ──────────────────────────────────────────────────────
    function postToPage(evt) {
        if (!root.pageLoaded) return;
        webView.runJavaScript(
            "window.__onBackendEvent && window.__onBackendEvent(" + JSON.stringify(evt) + ");");
    }

    function pushProps() {
        if (!root.backend) return;
        postToPage({
            type: "props",
            status: root.backend.status,
            nodeReady: root.backend.nodeReady,
            topic: root.backend.topic,
            appVersion: root.backend.appVersion,
            myAddress: root.backend.myAddress,
            myLabel: root.backend.myLabel,
            myEncPublicKey: root.backend.myEncPublicKey,
            accounts: JSON.parse(root.backend.accountsJson || "[]"),
            ready: root.ready
        });
    }

    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName !== "logos_forum") return;
            root.ready = isReady && root.backend !== null;
            root.pushProps();
            root.maybeLoadBacklog();
        }
    }

    Connections {
        target: root.backend
        ignoreUnknownSignals: true
        function onStatusChanged() { root.pushProps(); }
        function onNodeReadyChanged() { root.pushProps(); }
        function onTopicChanged() { root.pushProps(); }
        function onAppVersionChanged() { root.pushProps(); }
        function onMyAddressChanged() { root.pushProps(); }
        function onMyLabelChanged() { root.pushProps(); }
        function onMyEncPublicKeyChanged() { root.pushProps(); }
        function onAccountsJsonChanged() { root.pushProps(); }
        function onTopicReceived(id, title, body, author, alias, isPrivate, locked, timestamp) {
            root.log("topicReceived -> " + id + (isPrivate ? (locked ? " (private, locked)" : " (private, unlocked)") : ""));
            root.postToPage({ type: "topicReceived", id: id, title: title, body: body,
                              author: author, alias: alias, isPrivate: !!isPrivate,
                              locked: !!locked, ts: String(timestamp) });
        }
        function onReplyReceived(id, topicId, body, author, alias, timestamp) {
            root.log("replyReceived -> " + id + " on " + topicId);
            root.postToPage({ type: "replyReceived", id: id, topicId: topicId, body: body,
                              author: author, alias: alias, ts: String(timestamp) });
        }
        function onMessageStateChanged(id, state, detail) {
            root.postToPage({ type: "messageStateChanged", id: id, state: state, detail: detail });
        }
    }

    // Posts already in the local store, pulled once the replica is up (see
    // logos_forum.rep's loadBacklog doc comment for why this can't just be a
    // startup signal).
    function maybeLoadBacklog() {
        if (root.backlogLoaded || !root.ready || !root.backend || !root.pageLoaded) return;
        root.backlogLoaded = true;
        logos.watch(backend.loadBacklog(), function (json) {
            var list = [];
            try { list = JSON.parse(json); } catch (e) {
                root.log("could not parse backlog: " + e);
                return;
            }
            root.postToPage({ type: "backlog", posts: list });
            root.log("backlog restored: " + list.length + " post(s)");
        }, function (err) {
            root.log("backlog load failed: " + err);
            root.backlogLoaded = false; // let a later readiness change try again
        });
    }

    // ── Page -> backend ──────────────────────────────────────────────────────
    // QtWebView has no QWebChannel, so actions travel through a JS-side
    // outbox array that this timer drains by calling back into the page.
    Timer {
        interval: 80
        running: root.pageLoaded
        repeat: true
        onTriggered: {
            if (root.drainInFlight) return;
            root.drainInFlight = true;
            webView.runJavaScript(
                "(window.__drainOutbox ? window.__drainOutbox() : [])",
                function (result) {
                    root.drainInFlight = false;
                    if (!result || !result.length) return;
                    for (var i = 0; i < result.length; ++i)
                        root.dispatchAction(result[i]);
                });
        }
    }

    function dispatchAction(entry) {
        var action = entry.action, p = entry.payload || {};
        root.log("action -> " + action + " " + JSON.stringify(p));

        function onErr(err) {
            if (err) root.postToPage({ type: "actionError", action: action, error: err });
        }

        switch (action) {
        case "createTopic":
            logos.watch(backend.createTopic(p.title || "", p.body || "",
                                             p.alias || "", !!p.anonymous),
                        onErr, onErr);
            break;
        case "replyToTopic":
            logos.watch(backend.replyToTopic(p.topicId || "", p.body || "",
                                              p.alias || "", !!p.anonymous),
                        onErr, onErr);
            break;
        case "reconstructTopic":
            logos.watch(backend.reconstructTopic(p.topicId || "", p.title || ""),
                        onErr, onErr);
            break;
        case "createPrivateTopic":
            logos.watch(backend.createPrivateTopic(p.title || "", p.body || "",
                                                    p.memberEncPublicKeys || [],
                                                    p.alias || "", !!p.anonymous),
                        onErr, onErr);
            break;
        case "inviteToPrivateTopic":
            logos.watch(backend.inviteToPrivateTopic(p.topicId || "", p.memberEncPublicKey || ""),
                        onErr, onErr);
            break;
        case "createAccount":
            logos.watch(backend.createAccount(p.label || ""), onErr, onErr);
            break;
        case "selectAccount":
            logos.watch(backend.selectAccount(p.keyId || ""), onErr, onErr);
            break;
        case "renameAccount":
            logos.watch(backend.renameAccount(p.keyId || "", p.label || ""), onErr, onErr);
            break;
        case "deleteAccount":
            logos.watch(backend.deleteAccount(p.keyId || ""), onErr, onErr);
            break;
        default:
            root.log("unknown action: " + action);
        }
    }

    Component.onCompleted: {
        log("Component.onCompleted — view created");
        root.ready = root.backend !== null && logos.isViewModuleReady("logos_forum");
    }
    Component.onDestruction: log("Component.onDestruction — view torn down")

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        WebView {
            id: webView
            Layout.fillWidth: true
            Layout.fillHeight: true

            onLoadingChanged: function (loadRequest) {
                if (loadRequest.status === WebView.LoadSucceededStatus) {
                    root.pageLoaded = true;
                    root.pushProps();
                    root.maybeLoadBacklog();
                } else if (loadRequest.status === WebView.LoadFailedStatus) {
                    root.log("page load failed: " + loadRequest.errorString);
                }
            }

            Component.onCompleted: webView.loadHtml(Res.html)
        }
    }
}
