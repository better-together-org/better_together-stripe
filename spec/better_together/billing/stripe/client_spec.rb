# frozen_string_literal: true

require 'rails_helper'

# Builds the real SDK client (no fake), so an option the installed stripe-ruby no longer accepts fails here.
RSpec.describe BetterTogether::Billing::Stripe::Client do
  around do |example|
    original = ENV.fetch('STRIPE_PRIVATE_KEY', nil)
    ENV['STRIPE_PRIVATE_KEY'] = 'sk_test_walk'
    example.run
  ensure
    ENV['STRIPE_PRIVATE_KEY'] = original
  end

  describe '.build' do
    it 'returns a Stripe client for a normal and for a lookup call' do
      expect(described_class.build(nil)).to be_a(Stripe::StripeClient)
      expect(described_class.build(nil, lookup: true)).to be_a(Stripe::StripeClient)
    end

    it 'refuses to build with no key' do
      ENV['STRIPE_PRIVATE_KEY'] = ''
      allow(Rails.application.credentials).to receive(:dig).and_return(nil)

      expect { described_class.build(nil) }.to raise_error(described_class::NotConfigured)
    end
  end
end
