# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::WebhookEvents do
  # Read from the installed Pay, so a release that starts listening for something new fails here.
  let(:pay_listens_for) do
    source = File.read(File.join(Gem.loaded_specs['pay'].full_gem_path, 'lib/pay/stripe.rb'))
    source.scan(/events\.subscribe "stripe\.([a-z_.]+)"/).flatten.uniq
  end

  it 'covers every event Pay listens for, apart from those named as unused' do
    expect(pay_listens_for).not_to be_empty
    expect(pay_listens_for - described_class::UNUSED).to match_array(described_class::PAY)
  end

  it 'covers every event core acts on' do
    expect(described_class.all).to include(*BetterTogether::Billing::Stripe::Events::HANDLERS.keys)
  end
end
