# Demo video script (draft)

> Planning notes for the required narrated walkthrough. I can't record this
> myself (no GUI access in this environment), but it should be ready to shoot
> as soon as a build is running on a machine with a display. Update this once
> the live-network and Basecamp-loading gaps in FURPS.md are closed, since the
> demo should show real behavior, not describe hoped-for behavior.

## Goal

LP-0026's submission requirements state the video must cover, verbatim:
"deployment/setup, all core functionality execution, Logos stack integration,
success criteria compliance, unique design choices, performance metrics." All
six must be visibly addressed — not just the happy-path functionality — with
real terminal/UI output throughout, not slides.

## Outline

1. **Setup (screen: terminal)**
   - Clone the repo fresh, run `nix build -L` (native Nix, no container).
   - Show the CI badge/link as corroborating evidence this isn't a one-off.

2. **Load in Basecamp (screen: Basecamp)**
   - Build `.#lgx-portable`, install it via `lgpm` (or Basecamp's own package
     manager UI once the module catalog is live), into a real Basecamp
     instance — not just the standalone `nix run` harness.
   - Open the Logos Forum tab; narrate the identity bar (per-install account
     auto-created on first run) and the status line (connecting -> subscribed
     -> peer state).
   - **Logos stack integration, named explicitly on screen**: point out which
     module backs which behavior as it happens — `delivery_module` (Waku
     pub/sub) for the broadcast/backfill just shown, `keystore_signer` for
     the signing identity, `storage_module` for the durability snapshot
     bridge (see step 4a). Naming these here is what satisfies the RFP's
     "Logos stack integration" requirement, rather than leaving it implicit.

3. **Core flow: two instances (screen: split, instance A / instance B)**
   - A creates a topic. Show it appear on B (or document propagation delay
     honestly if there is one).
   - B replies. Show it threading correctly on A.
   - Narrate: the message state badges (pending/propagated/sent/failed) and
     why they matter — the local echo on A is not proof anyone received it,
     the badge is.

4. **Identity modes (screen: instance A)**
   - Post once Signed (show the account address), once as an Alias (show the
     label with no key), once Anonymous (show neither appears).
   - Narrate the privacy tradeoff explicitly: alias/anonymous trade
     verifiability for not revealing a persistent identity, which is the
     point of LP-0026's "without revealing any id" criterion.
   - Show switching/creating/renaming/deleting an account (manual identity
     rotation) and narrate *why* it's manual (see FURPS.md's Usability note).

5. **Private topics — unique design choice beyond RFP scope (screen: instance
   A + instance B)**
   - On A: create a private topic, inviting B's encryption key (Identities ->
     Share my encryption key, copied from B first). Show the "Private…"
     control in Compose.
   - Open the SQLite store directly on screen (`sqlite3 cloud_data.sqlite3
     "SELECT ... FROM documents WHERE collection='topics'"`) and show the
     stored `title`/`body` as ciphertext, next to a public topic's plaintext
     row in the same table — this is the single most convincing five seconds
     in the whole video: it proves the encryption is real, not a UI-layer
     hide, on screen, not asserted.
   - On B (if invited): open the topic, show it decrypts. On a third,
     never-invited instance: show it stays locked (title/body never
     rendered, replying is refused client-side).
   - Narrate explicitly: this is **beyond LP-0026's base scope** — the RFP
     lists group-encrypted posts as optional V2, not required — and call out
     the honest limits (no forward secrecy, no retroactive protection on
     removing a member; FURPS.md's Private Topics section states this
     plainly).

6. **Reliability (screen: instance A)**
   - Kill networking on A mid-session; compose a reply; show it stays pending
     locally rather than being lost, with the UI clearly saying so.
   - Restore networking; show it resolves to sent/propagated.
   - If storeQuery backfill is confirmed working by then: stop A, have B post
     something, restart A, show A catching up. If not confirmed, narrate the
     honest status from FURPS.md instead of staging something that doesn't
     actually work end to end.

7. **Placeholder recovery (screen: either instance)** — *skip until the
   native UI gets a hook for this (see FURPS.md "What's missing"); the
   backend slot (`reconstructTopic`) works, it's just not wired into a
   button yet.*
   - Trigger the out-of-order case: a reply arrives before its topic, shows
     as a placeholder; paste the real title to resolve it.

8. **Performance metrics (screen: terminal)** — the RFP requires this
   explicitly; don't skip it even though this app has no heavy compute path.
   - Build time: `nix build -L` (module artifact, cache-assisted) vs. `nix
     run .` (standalone harness, compiles delivery_module's full nwaku/
     lsquic/ls-qpack tree from source, no public binary cache) — show the
     actual wall-clock difference, as measured in FURPS.md's Performance
     section (minutes vs. up to an hour on first run).
   - Local-write latency: time from pressing "Post topic" to it appearing in
     the feed — should be near-instant, since it's gated on local store
     readiness, not network readiness (narrate why: see FURPS.md
     Reliability).
   - If the testnet connectivity gap is still open by recording time, say so
     here rather than fake a peer-to-peer timing number: "network-delivery
     latency is not measured because peer-to-peer send isn't currently
     completing on `logos.test` — see FURPS.md for the diagnosed root
     cause," is a true, demo-appropriate sentence.

9. **Wrap-up (screen: terminal/README, then FURPS.md)**
   - **Success criteria compliance, shown not just claimed**: scroll
     FURPS.md's "Success Criteria Checklist" on screen and read the
     checked/partial/unchecked items honestly, including anything still
     open at recording time (module catalog listing, testnet end-to-end,
     narrated demo itself being the thing currently being recorded).
   - Point at the issue tracker as the live status record beyond this video.

## Things to capture on screen, not just say

- Actual terminal output of the build commands (not a slide).
- The status line's exact text at each stage (connecting/subscribed/error).
- At least one real error (network down, a failed send) and its on-screen
  handling — the RFP explicitly asks for error-handling to be shown, not just
  the happy path.

## Open questions for whoever records this

- Multi-instance setup is resolved: `nix run . -- --user-dir <dir>` gives
  genuinely separate signing/encryption identities per process on one
  machine (verified this session). **Caveat found the same session**: the
  view module's own local SQLite store is *not* isolated per `--user-dir`
  (a gap in the host app's `ViewModuleHost`, not this repo — see FURPS.md
  Reliability) — all instances on one machine currently share one
  `cloud_data.sqlite3`. This doesn't block the private-topics demo (step 5
  above works regardless — arguably it's *more* convincing, since the
  ciphertext is verifiably sitting on disk already), but it does mean the
  two-instance reliability test (step 6) needs either a real second
  machine, or narrating this caveat honestly on screen rather than silently
  relying on a store split that isn't actually there.
- Is there an actual Basecamp build/install available by recording time? If
  not, the demo should say so and show the standalone `nix run` harness
  instead, clearly labeled as such.
