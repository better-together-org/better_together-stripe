# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # A paid renewal invoice, as core records it: an order and payment, so it is in the tax report and can be refunded.
      class RenewalOrder
        def initialize(client, charges: Charges.new(client))
          @client = client
          @charges = charges
          @rates = TaxRates.new(client)
        end

        # The invoice as Stripe has it now, or nil when it took no money.
        def paid_invoice(id)
          invoice = @client.v1.invoices.retrieve(id)
          invoice if invoice[:status] == 'paid' && invoice[:amount_paid].to_i.positive?
        end

        def charge_for(invoice) = @charges.for_invoice(invoice.id)

        def record(term:, invoice:, charge:, pay_charge:)
          Subscriptions::RecordRenewal.call(term:, reference: invoice.id, amount_cents: invoice[:amount_paid], taxes: taxes(invoice),
                                            charge_reference: charge, pay_charge:, price_references: price_references(invoice))
        end

        private

        # The prices billed, so core can apply a plan change that was waiting for one. Newer API versions nest them.
        def price_references(invoice)
          Array(invoice.to_hash.dig(:lines, :data)).filter_map do |line|
            line.dig(:pricing, :price_details, :price) || line.dig(:price, :id)
          end
        end

        def taxes(invoice)
          Array(invoice[:total_taxes]).map do |tax|
            details = tax[:tax_rate_details]
            ChargedTax.new(rate_ref: details && @rates.ref_for(details[:tax_rate]), amount_cents: tax[:amount])
          end
        end
      end
    end
  end
end
