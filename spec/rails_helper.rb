# frozen_string_literal: true

# Community Engine's own spec setup (dummy app, factories, helpers) comes from the pinned better_together checkout
# that Bundler resolves, so the specs always run against the CE commit in Gemfile.lock.
# Core mounts Pay's webhook routes while the app boots, and only when billing is switched on and a Pay processor gem is
# installed. CE's own bundle has no Stripe gem, so its specs never see them; this gem does, so switch billing on first.
ENV['BT_BILLING_ENABLED'] ||= 'true'
ENV['BT_BILLING_DEFAULT_CURRENCY'] ||= 'USD'

# Stripe sends the buyer back to the platform's own address (www.example.com in the dummy app). A live run lets Chrome
# resolve that name to the local test server, so the return lands where the buyer's session cookie is valid.
ENV['CAPYBARA_HOST_SUFFIXES'] ||= 'test,localhost,example.com' if ENV['STRIPE_LIVE'] == '1'

better_together_path = Gem.loaded_specs.fetch('better_together').full_gem_path

$LOAD_PATH.unshift(File.expand_path('spec', better_together_path))
require File.expand_path('spec/rails_helper', better_together_path)
require 'better_together/billing/stripe'
BetterTogether::StripeGem.load_and_register!
require 'better_together/billing/rspec'
require_relative 'support/stripe_live'
require_relative 'support/stripe_journey'
require_relative 'support/stripe_e2e'
