# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # The Stripe tax rates standing for Community Engine's. One is made per CE rate, percentage and inclusiveness and
      # then reused: Stripe cannot change either, so a changed rate gets a new one and invoices already made keep theirs.
      class TaxRates
        REF = 'bt_tax_rate_id'
        # Stripe accepts a state only for these.
        STATE_COUNTRIES = %w[US CA].freeze

        def initialize(client)
          @client = client
          @by_id = {}
        end

        def ids_for(components) = components.map { |component| id_for(component) }

        def matches?(rate, component)
          rate.metadata.to_h.stringify_keys[REF] == component.ref.to_s &&
            BigDecimal(rate.percentage.to_s) == component.rate * 100 && rate.inclusive == component.inclusive
        end

        # The CE rate a Stripe tax rate stands for, or nil for one made in the Dashboard.
        def ref_for(id)
          @by_id[id] ||= @client.v1.tax_rates.retrieve(id)
          @by_id[id].metadata.to_h.stringify_keys[REF]
        end

        private

        def id_for(component)
          found = active.find { |rate| matches?(rate, component) }
          (found || create(component)).id
        end

        def active
          @active ||= @client.v1.tax_rates.list({ active: true, limit: 100 }).auto_paging_each.to_a
        end

        def create(component)
          params = params_for(component)
          rate = @client.v1.tax_rates.create(params, { idempotency_key: "bt-tax-rate:#{Digest::SHA256.hexdigest(params.to_json)}" })
          active << rate
          rate
        end

        def params_for(component)
          params = { display_name: component.label.to_s.truncate(50), percentage: (component.rate * 100).to_s('F'),
                     inclusive: component.inclusive, metadata: { bt_tax_rate_id: component.ref.to_s } }
          params.merge(place(component))
        end

        def place(component)
          state = component.region_code if STATE_COUNTRIES.include?(component.country_iso)
          { country: component.country_iso, state: }.compact
        end
      end
    end
  end
end
