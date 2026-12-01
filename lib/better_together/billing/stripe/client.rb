# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Builds the Stripe SDK client for one processor context. Keys come from the environment or Rails credentials only,
      # never from the database, and one place reads them so no other class touches global state.
      class Client
        class NotConfigured < StandardError; end

        ENV_KEY = 'STRIPE_PRIVATE_KEY'

        # stripe-ruby 21 takes no retry or timeout option per client (they are SDK-wide settings, default 2 retries), so
        # `lookup:` is kept for the callers and a person-facing call is bounded by Errors.guard(timeout:) instead.
        def self.build(context, lookup: false)
          new(context).build(lookup:)
        end

        def initialize(context)
          @context = context
        end

        def build(lookup: false) # rubocop:disable Lint/UnusedMethodArgument
          ::Stripe::StripeClient.new(api_key, stripe_version: API_VERSION)
        end

        private

        # Only the :environment source exists in v1 (host platform, one account).
        def api_key
          key = ENV.fetch(ENV_KEY, nil).presence || credentials_key
          raise NotConfigured, 'Stripe is not configured for this platform' if key.blank?

          key
        end

        def credentials_key
          Rails.application.credentials.dig(:stripe, :private_key)
        end
      end
    end
  end
end
