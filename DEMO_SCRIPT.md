# Demo video script (draft)

> Planning notes for the required narrated walkthrough. I can't record this
> myself (no GUI access in this environment), but it should be ready to shoot
> as soon as a build is running on a machine with a display. Update this once
> the live-network and Basecamp-loading gaps in FURPS.md are closed, since the
> demo should show real behavior, not describe hoped-for behavior.

## Goal

Per LP-0026's submission requirements, the demo must let an evaluator verify:
end-to-end deployment/setup, every major user scenario, error handling, any
Logos-stack integration, and unique/innovative design choices — with real
terminal/UI output visible throughout.

## Outline

1. **Setup (screen: terminal)**
   - Clone the repo fresh, run `./docker/nix-shell.sh nix build -L`.
   - Narrate: Nix is intentionally not on the host; show the Docker container
     doing the build instead, so the demo also proves the README's build
     instructions are accurate from a clean clone.
   - Show the CI badge/link as corroborating evidence this isn't a one-off.

2. **Load in Basecamp (screen: Basecamp)**
   - Build `.#lgx`, install it into a Basecamp instance (local module dir or
     package manager, whichever ends up verified).
   - Open the Logos Forum tab; narrate the identity bar (per-install account
     auto-created on first run) and the status line (connecting -> subscribed
     -> peer state).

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

5. **Reliability (screen: instance A)**
   - Kill networking on A mid-session; compose a reply; show it stays pending
     locally rather than being lost, with the UI clearly saying so.
   - Restore networking; show it resolves to sent/propagated.
   - If storeQuery backfill is confirmed working by then: stop A, have B post
     something, restart A, show A catching up. If not confirmed, narrate the
     honest status from FURPS.md instead of staging something that doesn't
     actually work end to end.

6. **Placeholder recovery (screen: either instance)**
   - Trigger the out-of-order case (or narrate it if hard to trigger live):
     a reply arrives before its topic, shows as a placeholder with a restore
     box; paste the real title to resolve it.

7. **Wrap-up (screen: terminal/README)**
   - Point at FURPS.md and the issue tracker as the honest status record.
   - Name what's NOT done (module catalog listing, anything else still open)
     rather than let the demo imply full completion.

## Things to capture on screen, not just say

- Actual terminal output of the build commands (not a slide).
- The status line's exact text at each stage (connecting/subscribed/error).
- At least one real error (network down, a failed send) and its on-screen
  handling — the RFP explicitly asks for error-handling to be shown, not just
  the happy path.

## Open questions for whoever records this

- Do we have a second physical/VM machine for the two-instance test, or does
  it have to be two processes on one machine? (Affects whether "offline" is
  simulated via a firewall rule, killing the process, or something else.)
- Is there an actual Basecamp build/install available by recording time? If
  not, the demo should say so and show the standalone `nix run` harness
  instead, clearly labeled as such.
