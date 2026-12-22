# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::WebhookEndpoint do
  subject(:setup) { described_class.new(client) }

  let(:url) { 'https://app.example.test/pay/webhooks/stripe' }
  let(:version) { BetterTogether::Billing::Stripe::API_VERSION }
  let(:all_events) { BetterTogether::Billing::Stripe::WebhookEvents.all }
  let(:endpoints) { [] }
  let(:service) { double('webhook_endpoints', create: nil, update: nil) } # rubocop:disable RSpec/VerifiedDoubles
  let(:client) { double('client', v1: double('v1', webhook_endpoints: service)) } # rubocop:disable RSpec/VerifiedDoubles
  let(:secret_file) { File.join(Dir.mktmpdir, 'secret') }

  before do
    page = double(auto_paging_each: endpoints.each)
    allow(service).to receive_messages(list: page, create: endpoint('we_new', secret: 'whsec_test_value'))
  end

  def endpoint(id, api_version: version, events: all_events, secret: nil)
    double(id, id:, url:, status: 'enabled', api_version:, enabled_events: events, secret:) # rubocop:disable RSpec/VerifiedDoubles
  end

  context 'with no endpoint on the pinned version' do
    let(:endpoints) { [endpoint('we_old', api_version: '2026-11-18.endive')] }

    it 'only reports without apply', :aggregate_failures do
      expect(setup.call(url:).ok).to be(false)
      expect(service).not_to have_received(:create)
      expect(service).not_to have_received(:update)
    end

    it 'creates one, keeps the secret out of the output and disables the old one when asked', :aggregate_failures do
      result = setup.call(url:, apply: true, secret_file:, disable_others: true)

      expect(service).to have_received(:create).with({ url:, api_version: version, enabled_events: all_events })
      expect(service).to have_received(:update).with('we_old', { disabled: true })
      expect(File.read(secret_file)).to eq('whsec_test_value')
      expect(File.stat(secret_file).mode & 0o777).to eq(0o600)
      expect(result.messages.join).not_to include('whsec_test_value')
    end

    it 'creates nothing when the secret has nowhere safe to go', :aggregate_failures do
      File.write(secret_file, 'taken')

      expect(setup.call(url:, apply: true, secret_file:).ok).to be(false)
      expect(service).not_to have_received(:create)
    end
  end

  context 'with an endpoint missing events' do
    let(:endpoints) { [endpoint('we_1', events: ['invoice.paid'])] }

    it 'adds them to the same endpoint, so its secret is unchanged', :aggregate_failures do
      expect(setup.call(url:, apply: true).ok).to be(true)
      expect(service).to have_received(:update).with('we_1', { enabled_events: all_events })
      expect(service).not_to have_received(:create)
    end
  end

  it 'refuses an address that is not https' do
    expect { setup.call(url: 'http://app.example.test') }.to raise_error(ArgumentError)
  end
end
