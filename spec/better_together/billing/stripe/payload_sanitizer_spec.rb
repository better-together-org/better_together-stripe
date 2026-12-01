# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::PayloadSanitizer do
  let(:payload) do
    { 'id' => 'evt_1', 'type' => 'checkout.session.completed', 'created' => 1, 'livemode' => false,
      'data' => { 'object' => { 'id' => 'cs_1', 'object' => 'checkout.session', 'status' => 'complete', 'payment_status' => 'paid',
                                'amount_total' => 4500, 'customer_email' => 'a@b.c',
                                'customer_details' => { 'name' => 'Sam', 'address' => { 'line1' => '1 Main' } },
                                'metadata' => { 'bt_order_id' => 'o1', 'note' => 'private' },
                                'payment_intent' => { 'id' => 'pi_1', 'client_secret' => 'pi_1_secret' } } } }
  end

  it 'keeps ids, states and amounts and our own metadata' do
    object = described_class.call(payload).dig('data', 'object')

    expect(object).to include('id' => 'cs_1', 'payment_status' => 'paid', 'amount_total' => 4500, 'payment_intent' => 'pi_1',
                              'metadata' => { 'bt_order_id' => 'o1' })
  end

  it 'drops personal data, free text and secrets' do
    text = described_class.call(payload).to_s

    expect(text).not_to include('a@b.c', 'Sam', '1 Main', 'private', 'pi_1_secret')
  end

  it 'keeps only identifiers for a kind of object it does not know' do
    object = described_class.call('data' => { 'object' => { 'id' => 'x_1', 'object' => 'mystery', 'status' => 's', 'email' => 'a@b.c' } })
                            .dig('data', 'object')

    expect(object).to eq('id' => 'x_1', 'object' => 'mystery', 'status' => 's')
  end
end
