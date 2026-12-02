.pragma library

// The whole forum UI as one self-contained HTML document (inline CSS + JS),
// loaded via WebView.loadHtml() in Main.qml. QtWebView has no reliable
// cross-platform qrc:/file: loading story, so the page is embedded as a
// string rather than shipped as a sibling resource (same approach as
// logos-co/logos-webview-app's Resources.js).
//
// Kept backtick- and "${"-free on purpose: this file is itself a JS template
// literal, so any literal backtick or "${" inside the HTML/CSS/JS below would
// be parsed as *this* literal's syntax instead of surviving as page text.
var html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Logos Forum</title>
<style>
  :root {
    color-scheme: dark;
    --bg: #15171c;
    --bg-inset: #1b1e25;
    --bg-secondary: #20232b;
    --border: #2d3139;
    --text: #e8e9ec;
    --text-secondary: #a8acb5;
    --text-tertiary: #767b86;
    --primary: #e8793c;
    --primary-overlay: rgba(232, 121, 60, 0.16);
    --success: #4caf7d;
    --warning: #e0b23c;
    --error: #e5614f;
    --radius: 10px;
  }
  * { box-sizing: border-box; }
  html, body { height: 100%; margin: 0; }
  body {
    background: var(--bg);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    font-size: 14px;
    display: flex;
    flex-direction: column;
    height: 100vh;
    overflow: hidden;
  }
  .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
  button {
    font-family: inherit;
    font-size: 13px;
    border: 1px solid var(--border);
    background: var(--bg-secondary);
    color: var(--text);
    border-radius: 8px;
    padding: 8px 14px;
    cursor: pointer;
  }
  button:hover:not(:disabled) { border-color: var(--primary); }
  button:disabled { opacity: 0.45; cursor: not-allowed; }
  button.primary { background: var(--primary); border-color: var(--primary); color: #1a1208; font-weight: 600; }
  button.primary:disabled { background: var(--bg-secondary); color: var(--text-tertiary); border-color: var(--border); }
  button.ghost { background: transparent; }
  input[type="text"], textarea, select {
    font-family: inherit;
    font-size: 13px;
    background: var(--bg-inset);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 8px 10px;
    width: 100%;
  }
  input[type="text"]:focus, textarea:focus, select:focus {
    outline: none;
    border-color: var(--primary);
  }
  textarea { resize: vertical; min-height: 56px; }
  .hidden { display: none !important; }

  header {
    padding: 14px 18px 10px;
    border-bottom: 1px solid var(--border);
    flex-shrink: 0;
  }
  header h1 { margin: 0; font-size: 17px; font-weight: 700; }
  header h1 .ver { color: var(--text-tertiary); font-weight: 400; font-size: 13px; }
  .topic-line { color: var(--text-secondary); font-size: 12px; margin-top: 2px; }
  .status-line { font-size: 12px; margin-top: 4px; }
  .status-line .dot.on { color: var(--success); }
  .status-line .dot.off { color: var(--warning); }

  .identity-row { display: flex; align-items: center; gap: 8px; margin-top: 10px; flex-wrap: wrap; }
  .identity-row .label { color: var(--text-tertiary); font-size: 12px; }
  .identity-row select { width: auto; max-width: 220px; }
  .mode-row { display: flex; align-items: center; gap: 10px; margin-top: 8px; flex-wrap: wrap; }
  .mode-row label { display: flex; align-items: center; gap: 4px; font-size: 12px; color: var(--text-secondary); cursor: pointer; }
  .mode-row input[type="text"] { width: 180px; display: inline-block; }

  .error-banner {
    margin-top: 8px;
    color: var(--error);
    font-size: 12px;
  }

  main { flex: 1; display: flex; overflow: hidden; min-height: 0; }
  .pane-left {
    width: 300px;
    min-width: 220px;
    border-right: 1px solid var(--border);
    display: flex;
    flex-direction: column;
    padding: 14px;
    gap: 8px;
    overflow: hidden;
  }
  .pane-left h2, .pane-right h2 { font-size: 13px; margin: 0 0 4px; font-weight: 700; }
  .topic-list {
    flex: 1;
    overflow-y: auto;
    background: var(--bg-inset);
    border: 1px solid var(--border);
    border-radius: var(--radius);
    padding: 6px;
  }
  .topic-item {
    padding: 8px 10px;
    border-radius: 8px;
    margin-bottom: 4px;
    cursor: pointer;
    border: 1px solid transparent;
  }
  .topic-item:hover { background: var(--bg-secondary); }
  .topic-item.selected { background: var(--primary-overlay); border-color: var(--primary); }
  .topic-item .t-title { font-weight: 600; font-size: 13px; }
  .topic-item .t-title.placeholder { font-style: italic; color: var(--text-secondary); }
  .topic-item .t-meta { font-size: 11px; color: var(--text-tertiary); margin-top: 2px; }
  .empty-list { color: var(--text-tertiary); font-size: 12px; padding: 10px; }

  .pane-right { flex: 1; display: flex; flex-direction: column; padding: 14px; overflow: hidden; }
  .pane-right.empty { align-items: center; justify-content: center; color: var(--text-tertiary); }
  .thread-title { font-size: 16px; font-weight: 700; margin: 0 0 4px; }
  .thread-body { color: var(--text-secondary); font-size: 13px; margin: 0 0 10px; white-space: pre-wrap; }
  .restore-box {
    background: var(--bg-inset);
    border: 1px solid var(--border);
    border-radius: var(--radius);
    padding: 10px;
    margin-bottom: 10px;
  }
  .restore-box p { margin: 0 0 6px; font-size: 12px; color: var(--text-secondary); }
  .restore-box .row { display: flex; gap: 8px; }
  .thread-list {
    flex: 1;
    overflow-y: auto;
    background: var(--bg-inset);
    border: 1px solid var(--border);
    border-radius: var(--radius);
    padding: 10px;
    margin-bottom: 10px;
  }
  .reply-item { margin-bottom: 12px; }
  .reply-item .r-meta { font-size: 11px; color: var(--text-tertiary); margin-bottom: 2px; }
  .reply-item .r-body { font-size: 13px; white-space: pre-wrap; }
  .delivery-mark { font-style: italic; }
  .delivery-mark.failed { color: var(--error); }

  .composer { display: flex; flex-direction: column; gap: 8px; }
  .composer .row { display: flex; gap: 8px; }
  .composer .row > * { flex: 1; }
  .composer button { align-self: flex-end; }

  .modal-overlay {
    position: fixed; inset: 0; background: rgba(0,0,0,0.55);
    display: flex; align-items: center; justify-content: center;
    z-index: 50;
  }
  .modal {
    background: var(--bg-secondary);
    border: 1px solid var(--border);
    border-radius: var(--radius);
    padding: 18px;
    width: 320px;
  }
  .modal h3 { margin: 0 0 10px; font-size: 14px; }
  .modal p { font-size: 12px; color: var(--text-secondary); margin: 0 0 10px; }
  .modal p.warn { color: var(--warning); }
  .modal .actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 12px; }
  .modal .modal-error { color: var(--error); font-size: 12px; margin-top: 8px; }
  .modal input[type="text"], .modal textarea { margin-bottom: 8px; }
  .modal { width: 360px; }
</style>
</head>
<body>

<header>
  <h1 id="appTitle">Logos Forum</h1>
  <div class="topic-line" id="topicLine">Topics: —</div>
  <div class="status-line" id="statusLine"><span class="dot off">○</span> Connecting to backend…</div>

  <div class="identity-row" id="identityRow">
    <span class="label" id="identityLabel">Preparing identity…</span>
    <select id="accountSelect" class="hidden"></select>
    <button id="newAccountBtn" class="hidden">New</button>
    <button id="renameAccountBtn" class="hidden">Rename</button>
    <button id="deleteAccountBtn" class="hidden">Delete</button>
    <button id="shareKeyBtn" class="hidden" title="Your encryption public key, for others to invite you to a private topic">Share my key</button>
  </div>

  <div class="mode-row">
    <span class="label">Post as:</span>
    <label><input type="radio" name="postMode" value="signed" checked> Signed account</label>
    <label><input type="radio" name="postMode" value="alias"> Alias</label>
    <label><input type="radio" name="postMode" value="anonymous"> Anonymous</label>
    <input type="text" id="aliasInput" class="hidden" placeholder="Display name…" maxlength="40">
  </div>

  <div class="error-banner hidden" id="errorBanner"></div>
  <div id="debugLine" style="font-size:11px;color:#888;margin-top:4px;">debug: script loaded, 0 backend events received</div>
</header>

<main>
  <section class="pane-left">
    <h2>Topics</h2>
    <div class="composer">
      <input type="text" id="newTitle" placeholder="New topic title…">
      <textarea id="newBody" placeholder="Opening message (optional)…" rows="2"></textarea>
      <div class="row">
        <button class="primary" id="createTopicBtn">Create topic</button>
        <button id="createPrivateTopicBtn">Private topic…</button>
      </div>
    </div>
    <div class="topic-list" id="topicList">
      <div class="empty-list">No topics yet — create one</div>
    </div>
  </section>

  <section class="pane-right empty" id="rightPane">
    <div id="noTopicMsg">Select a topic to open it</div>
  </section>
</main>

<div class="modal-overlay hidden" id="accountModalOverlay">
  <div class="modal">
    <h3 id="accountModalTitle">New account</h3>
    <div id="accountModalBody"></div>
    <div class="modal-error hidden" id="accountModalError"></div>
    <div class="actions">
      <button id="accountModalCancel">Cancel</button>
      <button class="primary" id="accountModalConfirm">OK</button>
    </div>
  </div>
</div>

<div class="modal-overlay hidden" id="shareKeyModalOverlay">
  <div class="modal">
    <h3>Your encryption key</h3>
    <p>Share this with someone to let them invite you to a private topic. It is not your signing address — it identifies you only for private-topic encryption, nothing else.</p>
    <input type="text" id="shareKeyValue" readonly class="mono">
    <div class="actions">
      <button class="primary" id="shareKeyCloseBtn">Close</button>
    </div>
  </div>
</div>

<div class="modal-overlay hidden" id="privateTopicModalOverlay">
  <div class="modal">
    <h3>New private topic</h3>
    <p>Only the members whose encryption keys you paste below (plus you) will be able to read this topic. Posted using whichever "Post as" mode is currently selected.</p>
    <input type="text" id="privateTopicTitle" placeholder="Topic title…">
    <textarea id="privateTopicBody" placeholder="Opening message (optional)…" rows="2"></textarea>
    <textarea id="privateTopicMembers" placeholder="Member encryption keys, one per line…" rows="3"></textarea>
    <div class="modal-error hidden" id="privateTopicError"></div>
    <div class="actions">
      <button id="privateTopicCancelBtn">Cancel</button>
      <button class="primary" id="privateTopicCreateBtn">Create</button>
    </div>
  </div>
</div>

<div class="modal-overlay hidden" id="inviteModalOverlay">
  <div class="modal">
    <h3>Invite to private topic</h3>
    <p>Paste the new member's encryption key (not their signing address). They'll be able to read every post already in this topic, not just future ones.</p>
    <input type="text" id="inviteKeyInput" placeholder="Member encryption key…">
    <div class="modal-error hidden" id="inviteError"></div>
    <div class="actions">
      <button id="inviteCancelBtn">Cancel</button>
      <button class="primary" id="inviteConfirmBtn">Invite</button>
    </div>
  </div>
</div>

<script>
(function () {
  "use strict";

  // Temporary diagnostic (see AGENTS.md / issue tracker): records whether
  // the page's own script runs at all, and whether backend events are
  // actually reaching window.__onBackendEvent, directly on-screen -- added
  // because an earlier native-run bug (events apparently not updating the
  // UI) couldn't be reproduced in a standalone browser, so logs alone
  // weren't enough to tell "page script never ran" from "ran fine but
  // events never arrived" from "arrived but a handler threw".
  var __debugEventCount = 0;
  function __setDebugLine(text) {
    var el = document.getElementById("debugLine");
    if (el) el.textContent = "debug: " + text;
  }
  window.onerror = function (message, source, lineno, colno, error) {
    __setDebugLine("UNCAUGHT ERROR: " + message + " (" + source + ":" + lineno + ":" + colno + ")");
    return false;
  };
  __setDebugLine("script running, 0 backend events received");

  // ── Outbound bridge (page -> QML) ────────────────────────────────────────
  window.__outbox = [];
  function dispatch(action, payload) {
    window.__outbox.push({ action: action, payload: payload || {} });
  }
  window.__drainOutbox = function () {
    var q = window.__outbox;
    window.__outbox = [];
    return q;
  };

  // ── State ─────────────────────────────────────────────────────────────────
  var state = {
    status: "",
    nodeReady: false,
    topic: "",
    appVersion: "",
    myAddress: "",
    myLabel: "",
    myEncPublicKey: "",
    accounts: [],
    ready: false
  };
  var topics = {};   // id -> {id,title,body,author,alias,ts,replies,placeholder,delivery,isPrivate,locked}
  var repliesByTopic = {}; // topicId -> array of reply objects, insertion order
  var repliesById = {};    // id -> reply object (for de-dupe + state updates)
  var topicOrder = []; // ids, insertion order
  var selectedTopicId = "";
  var lastError = "";

  function escapeHtml(s) {
    return String(s === undefined || s === null ? "" : s)
      .split("&").join("&amp;")
      .split("<").join("&lt;")
      .split(">").join("&gt;")
      .split('"').join("&quot;");
  }

  function shortAddress(addr) {
    if (!addr || addr.length <= 12) return addr || "";
    return addr.substring(0, 6) + "…" + addr.substring(addr.length - 4);
  }

  function formatTs(tsNs) {
    var n = Number(tsNs);
    var ms = n ? Math.floor(n / 1000000) : Date.now();
    var d = new Date(ms);
    function pad(x) { return (x < 10 ? "0" : "") + x; }
    return pad(d.getMonth() + 1) + "-" + pad(d.getDate()) + " " +
           pad(d.getHours()) + ":" + pad(d.getMinutes()) + ":" + pad(d.getSeconds());
  }

  function authorLabel(author, alias) {
    if (alias && alias.length > 0) {
      return author && author.length > 0 ? alias + " (" + shortAddress(author) + ")" : alias;
    }
    if (author && author.length > 0) return shortAddress(author);
    return "anonymous";
  }

  function deliveryMark(d) {
    if (d === "pending") return " · sending…";
    if (d === "propagated") return " · on the network";
    if (d === "failed") return " · ⚠ not delivered";
    return "";
  }

  // ── Topic/reply bookkeeping (ported from the native UI's model logic) ────
  function addTopic(id, title, body, author, alias, ts, isPrivate, locked) {
    var t = topics[id];
    if (t) {
      // A locked private topic can transition to unlocked later (we were
      // invited after first seeing it) without becoming a new topic -- the
      // backend re-emits the same id with locked=false once that happens.
      // Also still handles the pre-existing placeholder-fill case.
      if (t.placeholder || (t.isPrivate && t.locked && !locked)) {
        t.title = title; t.body = body; t.author = author || ""; t.alias = alias || "";
        t.ts = ts; t.placeholder = false; t.locked = !!locked;
        if (id === selectedTopicId) { renderThread(); renderTopicList(); }
      }
      return;
    }
    topics[id] = {
      id: id, title: title, body: body, author: author || "", alias: alias || "",
      ts: ts, replies: (repliesByTopic[id] || []).length, placeholder: false, delivery: "",
      isPrivate: !!isPrivate, locked: !!locked
    };
    topicOrder.push(id);
  }

  function backfillTopic(topicId, ts) {
    topics[topicId] = {
      id: topicId, title: "⏳ " + topicId.substring(0, 8), body: "", author: "", alias: "",
      ts: ts, replies: 0, placeholder: true, delivery: "", isPrivate: false, locked: false
    };
    topicOrder.push(topicId);
  }

  function addReply(id, topicId, body, author, alias, ts) {
    if (repliesById[id]) return; // de-dupe
    var r = { id: id, topicId: topicId, body: body, author: author || "", alias: alias || "", ts: ts, delivery: "" };
    repliesById[id] = r;
    if (!repliesByTopic[topicId]) repliesByTopic[topicId] = [];
    repliesByTopic[topicId].push(r);

    if (!topics[topicId]) backfillTopic(topicId, ts);
    topics[topicId].replies = repliesByTopic[topicId].length;

    if (topicId === selectedTopicId) renderThread();
  }

  function setMessageState(id, msgState, detail) {
    if (topics[id]) topics[id].delivery = msgState;
    if (repliesById[id]) repliesById[id].delivery = msgState;
    if (msgState === "failed") {
      lastError = "Not delivered" + (detail ? ": " + detail : "");
      renderError();
    }
    renderTopicList();
    if (topics[id] && id === selectedTopicId) renderThread();
    else if (repliesById[id] && repliesById[id].topicId === selectedTopicId) renderThread();
  }

  // ── Rendering ────────────────────────────────────────────────────────────
  function renderProps() {
    var title = document.getElementById("appTitle");
    title.textContent = "Logos Forum" + (state.appVersion ? " v" + state.appVersion : "");

    document.getElementById("topicLine").textContent = "Topics: " + (state.topic || "—");

    var statusEl = document.getElementById("statusLine");
    statusEl.innerHTML = '<span class="dot ' + (state.nodeReady ? "on" : "off") + '">' +
      (state.nodeReady ? "●" : "○") + "</span> " + escapeHtml(state.status || "Connecting to backend…");

    var idLabel = document.getElementById("identityLabel");
    var sel = document.getElementById("accountSelect");
    var hasIdentity = state.myAddress && state.myAddress.length > 0;
    idLabel.textContent = hasIdentity ? "Posting as" : "Preparing identity…";
    document.getElementById("newAccountBtn").classList.toggle("hidden", !hasIdentity);
    document.getElementById("renameAccountBtn").classList.toggle("hidden", !hasIdentity);
    var deleteBtn = document.getElementById("deleteAccountBtn");
    deleteBtn.classList.toggle("hidden", !hasIdentity);
    // Mirrors the backend's refusal to delete the last remaining account --
    // visually disabled rather than a silent no-op on click.
    deleteBtn.disabled = state.accounts.length <= 1;
    sel.classList.toggle("hidden", !hasIdentity);
    document.getElementById("shareKeyBtn").classList.toggle("hidden", !hasIdentity);

    sel.innerHTML = "";
    state.accounts.forEach(function (a) {
      var opt = document.createElement("option");
      opt.value = a.keyId;
      opt.textContent = a.label + " (" + shortAddress(a.keyId) + ")";
      if (a.keyId === state.myAddress) opt.selected = true;
      sel.appendChild(opt);
    });

    var createBtn = document.getElementById("createTopicBtn");
    createBtn.disabled = !state.nodeReady;
    document.getElementById("newTitle").disabled = !state.nodeReady;
    document.getElementById("newBody").disabled = !state.nodeReady;
    // Private topics need our own encryption key to self-wrap with, on top
    // of the usual nodeReady gate.
    document.getElementById("createPrivateTopicBtn").disabled =
      !state.nodeReady || !state.myEncPublicKey;
  }

  function renderError() {
    var el = document.getElementById("errorBanner");
    if (lastError && lastError.length > 0) {
      el.textContent = "⚠ " + lastError;
      el.classList.remove("hidden");
    } else {
      el.classList.add("hidden");
    }
  }

  function topicMetaLine(t) {
    var n = t.replies || 0;
    var replyWord = n === 1 ? " reply" : " replies";
    if (t.isPrivate && t.locked) return n + replyWord + " · 🔒 no access";
    if (t.placeholder) return n + replyWord + " · awaiting topic…";
    var who = authorLabel(t.author, t.alias);
    return n + replyWord + " · " + formatTs(t.ts) + " · by " + who + deliveryMark(t.delivery);
  }

  function topicTitleText(t) {
    if (t.isPrivate && t.locked) return "🔒 Private topic";
    return (t.isPrivate ? "🔒 " : "") + t.title;
  }

  function renderTopicList() {
    var list = document.getElementById("topicList");
    if (topicOrder.length === 0) {
      list.innerHTML = '<div class="empty-list">No topics yet — create one</div>';
      return;
    }
    var html = "";
    topicOrder.forEach(function (id) {
      var t = topics[id];
      if (!t) return;
      html += '<div class="topic-item' + (id === selectedTopicId ? " selected" : "") +
        '" data-id="' + escapeHtml(id) + '">' +
        '<div class="t-title' + (t.placeholder ? " placeholder" : "") + '">' + escapeHtml(topicTitleText(t)) + '</div>' +
        '<div class="t-meta">' + escapeHtml(topicMetaLine(t)) + '</div>' +
        '</div>';
    });
    list.innerHTML = html;
    Array.prototype.forEach.call(list.querySelectorAll(".topic-item"), function (el) {
      el.addEventListener("click", function () { openTopic(el.getAttribute("data-id")); });
    });
  }

  function renderThread() {
    var pane = document.getElementById("rightPane");
    if (!selectedTopicId || !topics[selectedTopicId]) {
      pane.classList.add("empty");
      pane.innerHTML = '<div id="noTopicMsg">' +
        (topicOrder.length > 0 ? "Select a topic to open it" : "No topics yet — create one") + '</div>';
      return;
    }
    pane.classList.remove("empty");
    var t = topics[selectedTopicId];
    var replies = repliesByTopic[selectedTopicId] || [];

    if (t.isPrivate && t.locked) {
      pane.innerHTML = '<div class="thread-title">🔒 Private topic</div>' +
        '<div class="thread-body">You don’t have access to this topic — ' +
        'ask a member to invite your encryption key (see "Share my key").</div>';
      return;
    }

    var html = '<div class="thread-title">' + (t.isPrivate ? "🔒 " : "") + escapeHtml(t.title) +
      (t.isPrivate ? ' <button id="inviteBtn" class="ghost">Invite…</button>' : "") + '</div>';
    if (t.body) html += '<div class="thread-body">' + escapeHtml(t.body) + '</div>';

    if (t.placeholder) {
      html += '<div class="restore-box">' +
        '<p>This topic hasn’t arrived yet. Paste its title to restore it:</p>' +
        '<div class="row">' +
        '<input type="text" id="restoreInput" placeholder="Topic title…">' +
        '<button class="primary" id="restoreBtn">Restore</button>' +
        '</div></div>';
    }

    html += '<div class="thread-list" id="threadList">';
    if (replies.length === 0) {
      html += '<div class="empty-list">No replies yet</div>';
    } else {
      replies.forEach(function (r) {
        var who = authorLabel(r.author, r.alias);
        var mark = deliveryMark(r.delivery);
        html += '<div class="reply-item">' +
          '<div class="r-meta mono">' + escapeHtml(formatTs(r.ts) + " · by " + who) +
          '<span class="delivery-mark' + (r.delivery === "failed" ? " failed" : "") + '">' + escapeHtml(mark) + '</span></div>' +
          '<div class="r-body">' + escapeHtml(r.body) + '</div>' +
          '</div>';
      });
    }
    html += '</div>';

    html += '<div class="composer">' +
      '<textarea id="replyBody" placeholder="' + (state.nodeReady ? "Write a reply…" : "Preparing local store…") +
      '" rows="2" ' + (state.nodeReady ? "" : "disabled") + '></textarea>' +
      '<button class="primary" id="sendReplyBtn" ' + (state.nodeReady ? "" : "disabled") + '>Reply</button>' +
      '</div>';

    pane.innerHTML = html;

    var threadList = document.getElementById("threadList");
    threadList.scrollTop = threadList.scrollHeight;

    var restoreBtn = document.getElementById("restoreBtn");
    if (restoreBtn) {
      restoreBtn.addEventListener("click", function () {
        var input = document.getElementById("restoreInput");
        if (!input.value) return;
        dispatch("reconstructTopic", { topicId: selectedTopicId, title: input.value });
        input.value = "";
      });
    }
    document.getElementById("sendReplyBtn").addEventListener("click", sendReply);
    document.getElementById("replyBody").addEventListener("keydown", function (e) {
      if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); sendReply(); }
    });

    var inviteBtn = document.getElementById("inviteBtn");
    if (inviteBtn) inviteBtn.addEventListener("click", function () { openInviteModal(selectedTopicId); });
  }

  function openTopic(id) {
    selectedTopicId = id;
    renderTopicList();
    renderThread();
  }

  // ── Posting mode (signed / alias / anonymous) ───────────────────────────
  function currentPostMode() {
    var checked = document.querySelector('input[name="postMode"]:checked');
    return checked ? checked.value : "signed";
  }
  function currentAlias() {
    return document.getElementById("aliasInput").value.trim();
  }

  Array.prototype.forEach.call(document.querySelectorAll('input[name="postMode"]'), function (radio) {
    radio.addEventListener("change", function () {
      document.getElementById("aliasInput").classList.toggle("hidden", currentPostMode() !== "alias");
    });
  });

  // ── Actions ──────────────────────────────────────────────────────────────
  function createTopic() {
    var title = document.getElementById("newTitle").value.trim();
    if (!state.nodeReady || title.length === 0) return;
    var body = document.getElementById("newBody").value;
    var mode = currentPostMode();
    dispatch("createTopic", {
      title: title, body: body,
      alias: mode === "alias" ? currentAlias() : "",
      anonymous: mode === "anonymous"
    });
    document.getElementById("newTitle").value = "";
    document.getElementById("newBody").value = "";
  }

  function sendReply() {
    var body = document.getElementById("replyBody").value;
    if (!state.nodeReady || !selectedTopicId || body.length === 0) return;
    var mode = currentPostMode();
    dispatch("replyToTopic", {
      topicId: selectedTopicId, body: body,
      alias: mode === "alias" ? currentAlias() : "",
      anonymous: mode === "anonymous"
    });
    document.getElementById("replyBody").value = "";
  }

  document.getElementById("createTopicBtn").addEventListener("click", createTopic);
  document.getElementById("newTitle").addEventListener("keydown", function (e) {
    if (e.key === "Enter") { e.preventDefault(); document.getElementById("newBody").focus(); }
  });

  document.getElementById("accountSelect").addEventListener("change", function (e) {
    dispatch("selectAccount", { keyId: e.target.value });
  });

  // ── Share-my-key modal ───────────────────────────────────────────────────
  document.getElementById("shareKeyBtn").addEventListener("click", function () {
    document.getElementById("shareKeyValue").value = state.myEncPublicKey;
    document.getElementById("shareKeyModalOverlay").classList.remove("hidden");
  });
  document.getElementById("shareKeyCloseBtn").addEventListener("click", function () {
    document.getElementById("shareKeyModalOverlay").classList.add("hidden");
  });

  // ── New private topic modal ──────────────────────────────────────────────
  function openPrivateTopicModal() {
    document.getElementById("privateTopicTitle").value = "";
    document.getElementById("privateTopicBody").value = "";
    document.getElementById("privateTopicMembers").value = "";
    document.getElementById("privateTopicError").classList.add("hidden");
    document.getElementById("privateTopicModalOverlay").classList.remove("hidden");
    document.getElementById("privateTopicTitle").focus();
  }
  function closePrivateTopicModal() {
    document.getElementById("privateTopicModalOverlay").classList.add("hidden");
  }
  document.getElementById("createPrivateTopicBtn").addEventListener("click", openPrivateTopicModal);
  document.getElementById("privateTopicCancelBtn").addEventListener("click", closePrivateTopicModal);
  document.getElementById("privateTopicCreateBtn").addEventListener("click", function () {
    var title = document.getElementById("privateTopicTitle").value.trim();
    var errEl = document.getElementById("privateTopicError");
    if (title.length === 0) {
      errEl.textContent = "A topic needs a title";
      errEl.classList.remove("hidden");
      return;
    }
    var members = document.getElementById("privateTopicMembers").value
      .split("\n").map(function (s) { return s.trim(); }).filter(function (s) { return s.length > 0; });
    var mode = currentPostMode();
    dispatch("createPrivateTopic", {
      title: title,
      body: document.getElementById("privateTopicBody").value,
      memberEncPublicKeys: members,
      alias: mode === "alias" ? currentAlias() : "",
      anonymous: mode === "anonymous"
    });
    closePrivateTopicModal();
  });

  // ── Invite-to-private-topic modal ────────────────────────────────────────
  var inviteTopicId = "";
  function openInviteModal(topicId) {
    inviteTopicId = topicId;
    document.getElementById("inviteKeyInput").value = "";
    document.getElementById("inviteError").classList.add("hidden");
    document.getElementById("inviteModalOverlay").classList.remove("hidden");
    document.getElementById("inviteKeyInput").focus();
  }
  document.getElementById("inviteCancelBtn").addEventListener("click", function () {
    document.getElementById("inviteModalOverlay").classList.add("hidden");
  });
  document.getElementById("inviteConfirmBtn").addEventListener("click", function () {
    var key = document.getElementById("inviteKeyInput").value.trim();
    var errEl = document.getElementById("inviteError");
    if (key.length === 0) {
      errEl.textContent = "Paste a member's encryption key";
      errEl.classList.remove("hidden");
      return;
    }
    dispatch("inviteToPrivateTopic", { topicId: inviteTopicId, memberEncPublicKey: key });
    document.getElementById("inviteModalOverlay").classList.add("hidden");
  });

  // ── Account modal (shared by New / Rename / Delete) ────────────────────
  var modalMode = null; // "create" | "rename" | "delete"
  function openAccountModal(mode) {
    modalMode = mode;
    var title = document.getElementById("accountModalTitle");
    var body = document.getElementById("accountModalBody");
    var confirmBtn = document.getElementById("accountModalConfirm");
    document.getElementById("accountModalError").classList.add("hidden");
    document.getElementById("accountModalError").textContent = "";

    if (mode === "create") {
      title.textContent = "New account";
      body.innerHTML = '<p>Mints a new signing key and switches to it. Posts already on screen keep the account that signed them.</p>' +
        '<input type="text" id="modalInput" placeholder="Name (optional)">';
      confirmBtn.textContent = "Create";
    } else if (mode === "rename") {
      title.textContent = "Rename account";
      body.innerHTML = '<p>A display name only — the signing key is unchanged.</p>' +
        '<input type="text" id="modalInput" value="' + escapeHtml(state.myLabel) + '">';
      confirmBtn.textContent = "Rename";
    } else if (mode === "delete") {
      title.textContent = "Delete account?";
      body.innerHTML = '<p>“' + escapeHtml(state.myLabel) + '” (' + escapeHtml(shortAddress(state.myAddress)) + ')</p>' +
        '<p class="warn">Its signing key is destroyed permanently — this can’t be undone. Posts it already made stay on other people’s screens.</p>';
      confirmBtn.textContent = "Delete";
    }
    document.getElementById("accountModalOverlay").classList.remove("hidden");
    var input = document.getElementById("modalInput");
    if (input) input.focus();
  }
  function closeAccountModal() {
    document.getElementById("accountModalOverlay").classList.add("hidden");
    modalMode = null;
  }
  function confirmAccountModal() {
    var input = document.getElementById("modalInput");
    var errEl = document.getElementById("accountModalError");
    if (modalMode === "create") {
      dispatch("createAccount", { label: input ? input.value.trim() : "" });
      closeAccountModal();
    } else if (modalMode === "rename") {
      var label = input ? input.value.trim() : "";
      if (label.length === 0) {
        errEl.textContent = "An account needs a name";
        errEl.classList.remove("hidden");
        return;
      }
      dispatch("renameAccount", { keyId: state.myAddress, label: label });
      closeAccountModal();
    } else if (modalMode === "delete") {
      dispatch("deleteAccount", { keyId: state.myAddress });
      closeAccountModal();
    }
  }

  document.getElementById("newAccountBtn").addEventListener("click", function () { openAccountModal("create"); });
  document.getElementById("renameAccountBtn").addEventListener("click", function () { openAccountModal("rename"); });
  document.getElementById("deleteAccountBtn").addEventListener("click", function () {
    if (state.accounts.length <= 1) return; // mirrors backend's "last account" refusal
    openAccountModal("delete");
  });
  document.getElementById("accountModalCancel").addEventListener("click", closeAccountModal);
  document.getElementById("accountModalConfirm").addEventListener("click", confirmAccountModal);

  // ── Inbound bridge (QML -> page) ────────────────────────────────────────
  window.__onBackendEvent = function (evt) {
    __debugEventCount += 1;
    __setDebugLine(__debugEventCount + " backend event(s) received, last: " + evt.type);
    switch (evt.type) {
    case "props":
      state.status = evt.status; state.nodeReady = evt.nodeReady; state.topic = evt.topic;
      state.appVersion = evt.appVersion; state.myAddress = evt.myAddress; state.myLabel = evt.myLabel;
      state.myEncPublicKey = evt.myEncPublicKey || "";
      state.accounts = evt.accounts || []; state.ready = evt.ready;
      renderProps();
      break;
    case "backlog":
      (evt.posts || []).forEach(function (p) {
        if (p.kind === "topic") addTopic(p.id, p.title, p.body, p.author, p.alias, p.ts, p["private"], p.locked);
        else if (p.kind === "reply") addReply(p.id, p.topicId, p.body, p.author, p.alias, p.ts);
      });
      renderTopicList();
      renderThread();
      break;
    case "topicReceived":
      addTopic(evt.id, evt.title, evt.body, evt.author, evt.alias, evt.ts, evt.isPrivate, evt.locked);
      renderTopicList();
      if (evt.id === selectedTopicId) renderThread();
      break;
    case "replyReceived":
      addReply(evt.id, evt.topicId, evt.body, evt.author, evt.alias, evt.ts);
      renderTopicList();
      break;
    case "messageStateChanged":
      setMessageState(evt.id, evt.state, evt.detail);
      break;
    case "actionError":
      lastError = evt.action + " failed: " + evt.error;
      renderError();
      break;
    }
  };

  renderProps();
  renderTopicList();
  renderThread();
})();
</script>
</body>
</html>`;
