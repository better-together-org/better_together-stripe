# better_together-stripe

Stripe payment processor for [Better Together Community Engine](https://github.com/better-together-org/community-engine-rails) billing, built on the [Pay](https://github.com/pay-rails/pay) gem.

Core billing never calls a vendor SDK. This gem registers a `BetterTogether::Billing::Stripe::Adapter` that implements the core `ProcessorAdapter` contract (`docs/billing/processor-adapters.md` in Community Engine).

Status: B0 to B5 are built (catalog sync and lookups, checkout and return, webhooks, refunds and disputes, portal and receipts). Left: B6, the walk against a Stripe test account, and B7, the release. CI runs on GitHub Actions (see `.github/workflows`).

## Requirements

- Community Engine 0.11 or later with billing (`feature/billing`)
- `pay >= 13.4`, `stripe ~> 21.0`
- Scope of v1: the host platform only, one Stripe account, no Connect

## Setup

Add `gem 'better_together-stripe'` to the host app. Keys come from the environment or Rails credentials only, never from the database.

## Stripe CLI for local development

`docker-compose.yml` defines a `stripe-cli` service, pinned to a release, that forwards Stripe's test-mode webhooks to your local app.
Copy `.env.example` to `.env`, set your **test** `STRIPE_PRIVATE_KEY`, then use `bin/dc` (it adds the service whenever the key is set):

```bash
bin/dc up -d              # starts the CLI and keeps it running (restart: unless-stopped)
bin/dc logs -f stripe-cli # watch events arrive
bin/dc down               # stop it
```

The first run fills a blank `STRIPE_SIGNING_SECRET` in `.env` with the CLI's own `whsec_` value, without printing it. Webhooks go to
`STRIPE_FORWARD_URL` (default `http://app:3000/pay/webhooks/stripe`), so run a host app or the CE dummy app on port 3400 (see "Dummy app" below).
The key is passed through the environment only, never on a command line, and the CLI verifies TLS like any client.

## Tests

Run from a Community Engine checkout (siblings by default, or set `BETTER_TOGETHER_PATH`):

    bundle exec rspec

The shared suite `a conforming processor adapter` from `better_together/billing/rspec` checks the contract.

## License

LGPL-3.0-or-later

## Dummy app for development

`spec/dummy` is a small Rails app that mounts Community Engine with this gem, so there is always something to point the Stripe CLI at.
It shares Community Engine's PostGIS, Redis and dev image: from a Community Engine checkout, start its stack, then run these with
the gem mounted at `/work/g` and `BUNDLE_GEMFILE=/work/g/Gemfile`, working directory `/work/g/spec/dummy`:

```bash
bin/rails dummy:prepare   # creates better_together_stripe_development and loads Community Engine's own schema
bin/rails dummy:seed      # host platform, steward@example.test and buyer@example.test (password in DUMMY_PASSWORD)
bin/rails server -b 0.0.0.0 -p 3000    # publish as 3400 so the Stripe CLI container reaches /pay/webhooks/stripe
bundle exec sidekiq -C config/sidekiq.yml   # with its own REDIS_URL database, so no other app's worker takes its jobs
bin/rails runner script/stripe_walk.rb      # the B6 walk against your Stripe TEST account (refuses live keys)
```

Set `BT_BILLING_ENABLED=true` and the `STRIPE_*` variables for each process; Pay's routes only mount when billing is enabled.

## Docker stack, browser specs and coverage

The stack mirrors Community Engine's: `docker-compose.yml` (PostGIS, Redis, the dummy app on 3400, Sidekiq, MailHog, Stripe CLI) and
`Dockerfile.dev` (Ruby, Chromium and its driver). First run: `bin/dc build test && bin/dc-setup`.

- `bin/dc-ci` runs every hermetic spec, including Capybara and Selenium feature specs (axe and 320px checks) in `spec/features`.
- `bin/docs_screenshots` runs `spec/docs_screenshots` (none yet).
- A deployed app needs a webhook endpoint created on `API_VERSION` (an endpoint keeps the version it was created with) that
  sends the events in `BetterTogether::Billing::Stripe::WebhookEvents.all` to `/pay/webhooks/stripe`. To check it, then
  create or fix it (the new signing secret goes to `SECRET_FILE`, never to the terminal):

      bin/rails better_together:billing:stripe:webhook_endpoint URL=https://host/pay/webhooks/stripe
      bin/rails better_together:billing:stripe:webhook_endpoint URL=... APPLY=true SECRET_FILE=/tmp/whsec DISABLE_OTHERS=true

  With a live key, changes also need `LIVE=true`.
- `bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live'` drives a real browser on Stripe's hosted page against a TEST account.
  It pays on the hosted page, returns to the order, and runs renewals on Stripe test clocks.
- `bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/e2e'` runs the card journeys on the local app. To drive a listed test app
  instead, set `E2E_TARGET_URL` and `E2E_ACCOUNTS_FILE` (see Community Engine's `docs/billing/e2e_browser_suite.md`); no key is needed.
  Set `FEATURE_SPEC_ATTEMPT_TIMEOUT=600` for the Stripe runs; renewals on test clocks can pass the default 180s.
  A live run creates real test orders and subscriptions on that app, and its mail must be cleared afterwards.
- `docs/user_stories_and_coverage.md` is the story matrix; `bin/check_stripe_matrix` keeps it honest.

Two defects the browser found and this gem works around: core's Pay form lets Turbo follow a cross-origin redirect (needs `data-turbo=false`
in core), and core's CSP `form-action 'self'` blocked the redirect to Stripe (the railtie now adds the two hosted origins).

Flow diagrams and annotated screenshots of every screen this gem touches: [docs/stripe_flows.md](docs/stripe_flows.md). Regenerate with `bin/docs_screenshots` then `bin/stripe_docs`.
