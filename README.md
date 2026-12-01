# better_together-stripe

Stripe payment processor for [Better Together Community Engine](https://github.com/better-together-org/community-engine-rails) billing, built on the [Pay](https://github.com/pay-rails/pay) gem.

Core billing never calls a vendor SDK. This gem registers a `BetterTogether::Billing::Stripe::Adapter` that implements the core `ProcessorAdapter` contract (`docs/billing/processor-adapters.md` in Community Engine).

Status: B0 skeleton. It registers, advertises no capabilities yet and ignores events. Stages: B1 catalog sync and lookups, B2 checkout and return, B3 webhooks, B4 refunds and disputes, B5 portal and receipts, B6 test-account walk, B7 release.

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
`STRIPE_FORWARD_URL` (default `http://host.docker.internal:3400/pay/webhooks/stripe`), so run a host app or the CE dummy app on port 3400 (see "Dummy app" below).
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
