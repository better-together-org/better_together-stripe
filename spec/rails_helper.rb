# frozen_string_literal: true

# Community Engine's own spec setup (dummy app, factories, helpers) comes from the pinned better_together checkout
# that Bundler resolves, so the specs always run against the CE commit in Gemfile.lock.
better_together_path = Gem.loaded_specs.fetch('better_together').full_gem_path

$LOAD_PATH.unshift(File.expand_path('spec', better_together_path))
require File.expand_path('spec/rails_helper', better_together_path)
require 'better_together/billing/stripe'
BetterTogether::StripeGem.load_and_register!
require 'better_together/billing/rspec'
