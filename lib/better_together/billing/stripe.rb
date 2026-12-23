# frozen_string_literal: true

require 'better_together'
require 'pay'
require 'stripe'
require 'better_together/billing/stripe/version'
# Nothing here may reopen BetterTogether::Billing: core defines it through Zeitwerk and a plain
# `module Billing` loaded first would hide it. The classes load from the railtie, once Rails has booted.
require 'better_together/billing/stripe/railtie' if defined?(Rails::Railtie)

# Loads the adapter and registers it. Safe to call again.
def (BetterTogether::StripeGem).load_and_register!
  %w[client errors catalog lookups customers charges tax_rates subscription_taxes subscription_price renewal_order checkout
     payload_sanitizer refunding portal events webhook_events webhook_endpoint
     adapter].each do |name|
    require "better_together/billing/stripe/#{name}"
  end
  BetterTogether::Billing::Stripe.register!
end
