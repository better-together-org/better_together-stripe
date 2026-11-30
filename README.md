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

## Tests

Run from a Community Engine checkout (siblings by default, or set `BETTER_TOGETHER_PATH`):

    bundle exec rspec

The shared suite `a conforming processor adapter` from `better_together/billing/rspec` checks the contract.

## License

LGPL-3.0-or-later
