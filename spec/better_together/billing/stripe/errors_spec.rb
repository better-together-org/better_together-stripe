# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::Errors do
  describe '.guard' do
    it 'turns a call that outlives its timeout into a message safe to show' do
      expect { described_class.guard(timeout: 0.01) { sleep 1 } }
        .to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError, /unavailable/)
    end

    it 'runs the block without a timeout when none is given' do
      expect(described_class.guard { :done }).to eq(:done)
    end
  end
end
