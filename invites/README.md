# CanPark's TestFlight invites

Someone types their email on [freeparkldn.pages.dev/beta](https://freeparkldn.pages.dev/beta), and Apple emails them a
TestFlight invite. The page is `../beta.html`; this folder is the Worker behind it (`canpark-invites`), adapted from
JTBF's (`jtbf-jobs-api`, `betaInvite.ts`). No emails are kept here: Apple holds the tester list.

`.github/workflows/deploy-invites.yml` deploys it when this folder changes on `dev` or `main`. There is one Worker, so
both the preview and the live page use it. Tests: `tests/invites.test.mjs` (`npm test`).

## Setting it up

Until all five secrets are set, the page says "Invites aren't open yet". Never commit them: this repo is public.

1. **Apple key.** App Store Connect › Users and Access › Integrations › App Store Connect API: a team key called
   `canpark-invites` with the App Manager role. Download the `.p8` (offered once), and note the Key ID and Issuer ID.
   A team key works on every app in the Apple account, so keep it separate from fastlane's and JTBF's: it can then be
   revoked alone.
2. **Turnstile.** Cloudflare dashboard › Turnstile: a Managed widget for `freeparkldn.pages.dev` (this covers
   `dev.freeparkldn.pages.dev`). It gives a site key and a secret key.
3. **Save them**, from the repo's root. Each command asks for its value:

   ```bash
   npx wrangler secret put ASC_KEY_ID -c invites/wrangler.jsonc
   npx wrangler secret put ASC_ISSUER_ID -c invites/wrangler.jsonc
   npx wrangler secret put ASC_PRIVATE_KEY -c invites/wrangler.jsonc < path/to/AuthKey.p8
   npx wrangler secret put TURNSTILE_SITE_KEY -c invites/wrangler.jsonc
   npx wrangler secret put TURNSTILE_SECRET -c invites/wrangler.jsonc
   ```

4. **Beta App Review.** Apple only sends invites once a build in the external group **Public testers** is approved.
   Each new version (0.1.0, 0.2.0) needs a review; later builds of the same version usually go straight out, but each
   has to be added to the group.

## Changing things

- **Tester limit:** `BETA_TESTER_CAP` in `wrangler.jsonc` (Apple allows 10,000).
- **Removing someone:** App Store Connect › CanPark › TestFlight › Public testers.
- **Something's wrong:** `npx wrangler tail canpark-invites` shows Apple's status codes, never addresses.
