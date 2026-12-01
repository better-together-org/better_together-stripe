# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Stripe's billing portal (update the card, see invoices) and a charge's hosted receipt. Both return an https address
      # or nothing; core only ever redirects to https, and neither is worth failing a page over.
      class Portal
        def initialize(client)
          @client = client
        end

        # The portal for a person who already has a Stripe customer on this platform; there is none to open before they pay.
        def session_url(owner:, platform:, return_url:)
          customer = Pay::Customer.find_by(owner:, platform_id: platform.id, processor: 'stripe')
          raise ProcessorAdapter::LookupError, 'There is no billing account to manage yet.' if customer&.processor_id.blank?

          https(@client.v1.billing_portal.sessions.create({ customer: customer.processor_id, return_url: }).url)
        end

        def receipt_url(charge)
          return if charge.blank?

          https(@client.v1.charges.retrieve(charge).receipt_url)
        rescue ::Stripe::InvalidRequestError
          nil
        end

        private

        def https(url)
          uri = URI.parse(url.to_s)
          uri.to_s if uri.is_a?(URI::HTTPS) && uri.host.present?
        rescue URI::InvalidURIError
          nil
        end
      end
    end
  end
end
