# Releasing Hindola

## What's ready

- App 1.0.0: universal (Intel and Apple silicon), hardened runtime, macOS 13+.
- Licence keys: Ed25519, checked offline. Signing key is in the login Keychain
  (service `hindola-license-signing`, account `hindola`); public key is built into the app.
  `swift scripts/license.swift sign <email> <seats> <order>` makes a key.
- Updates: Sparkle 2. Update signing key is in the login Keychain (account
  `hindola`); public key is in `project.yml`. Hindola asks before checking
  automatically.
- Trial: 14 days, full app. When it ends Hindola puts windows back and offers
  to buy or enter a licence.
- Website: `site/` (static; light and dark; privacy, terms draft, support).
- Licence delivery: `server/license-worker/` (Cloudflare Worker for a
  Stripe `checkout.session.completed` webhook; tested against the app's verifier).
- Release pipeline: `scripts/release.sh` (tests, simulation gate, Developer ID
  export, DMG with Applications link, notarise, staple, Sparkle appcast).
  `scripts/release.sh --dry-run` proves it without the Apple steps.

## Testing behind it

- `swift test --package-path Packages/HindolaCore`: model and engine tests.
- `hindola-sim` (simulated Mac): random scenarios of real use against the real
  engine, checking that windows never overlap, get lost or stay off screen,
  that the focused window is visible, gestures never stick, nothing moves
  forever, and quit or pause restores every window. The release gate runs
  1,000 scenarios and must be clean.
- `scripts/vm-test.py` (real macOS in a VM via Tart; boot it with
  `tart run hindola-vm --no-graphics --no-audio --dir=share:build/vm-share`,
  then `scripts/vm-setup.sh`): scripted and random
  real input against Safari, TextEdit, Finder, Notes, Calendar and Terminal at
  several screen sizes, checking the same rules against real window frames.

## Owner steps before the first sale

1. Back up both private keys from Keychain Access to 1Password:
   "Hindola licence signing key" and Sparkle's "Private key for signing
   Sparkle updates" (account `hindola`).
2. Developer ID Application certificate (Account Holder): Xcode > Settings >
   Accounts > Manage Certificates > + > Developer ID Application.
3. Notarisation: create an app-specific password at account.apple.com, then
   `xcrun notarytool store-credentials hindola-notary --apple-id <id> --team-id 4QXWG8PZ6T`.
4. Domain and hosting for `site/`, the DMG and `appcast.xml`. Then set:
   `Links` in `App/Updates.swift`, `HINDOLA_APPCAST_URL` in `project.yml`,
   and `site/config.js`.
5. Payments: Stripe Managed Payments product with three prices (1, 3,
   5 Macs). Deploy `server/license-worker` with its secrets (see its README)
   and an email provider for delivering keys.
6. Refund policy: 14 days, no questions (decided 2026-10-24; in the FAQ and terms)
   Terms are live (governing law New York, draft banner removed, Avi 2026-10-24);
   a lawyer's review is still worth doing.
7. Trademark: no app, brand or trademark named Hindola found by web search on
   2026-10-24 (nearest: HINDLA, kitchenware); no USPTO register search yet.
   Attorney clearance before filing. (The 2026-10-20 USPTO search was for RONDEL.)

## Cutting a release

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` (Sparkle compares
   the build number) in `project.yml`; write `docs/release-notes-<version>.html`
   (Sparkle shows it) and add a short entry at the top of `site/changelog.html`.
2. Move the previous `dist/` aside first (`build/releases/<version>-dist`):
   `release.sh` starts with `rm -rf dist`.
3. `scripts/release.sh docs/release-notes-<version>.html`: tests, the
   1000-run simulation (must be "Failed: 0."), Developer ID export,
   notarise, staple, appcast.
4. Install on Razorback and let Avi try it before anything is published:
   quit Hindola from AppleScript (windows go back, crash record cleared),
   move the old app to the session scratchpad, copy the new app out of the
   DMG, open it. Accessibility and the licence carry over when the
   certificate is the same.
5. Publish only on Avi's word. Cloudflare Pages replaces the whole site on
   each deploy, so stage one folder: `site/` plus `download/Hindola.dmg` (+
   `.sha256`) and `updates/` (`appcast.xml`, every `Hindola-<version>.dmg`
   still referenced, release notes), then
   `npx wrangler@4 pages deploy <folder> --project-name hindola --branch main`
   with your Cloudflare Pages API token and account id. Check afterwards: download and
   update DMG checksums match the build, appcast lists the new version, and
   the site renders at 390 px in WebKit (headless Chrome won't go below 500).
6. Don't deploy `site/` from `main` while `site/changelog.html` names a
   version that isn't published yet.
7. Tag `v<version>` and push.
