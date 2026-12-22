# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Checks, and with `apply` sets up, the webhook endpoint an app needs: on API_VERSION (fixed when an endpoint is
      # made) and sending WebhookEvents.all. A new endpoint's signing secret is shown by Stripe only once, so it is
      # written to a file only its owner can read, and never printed.
      class WebhookEndpoint
        Result = Data.define(:ok, :messages)

        def initialize(client)
          @client = client
          @messages = []
        end

        def call(url:, apply: false, secret_file: nil, disable_others: false)
          raise ArgumentError, 'the URL must be https' unless url.to_s.start_with?('https://')

          current, others = endpoints(url).partition { |endpoint| endpoint.api_version == API_VERSION }
          ok = current.any? ? repair(current.first, apply) : create(url, apply, secret_file)
          retire(others + current.drop(1), apply && ok && disable_others)
          Result.new(ok:, messages: @messages)
        end

        private

        def endpoints(url)
          @client.v1.webhook_endpoints.list({ limit: 100 }).auto_paging_each.select do |endpoint|
            endpoint.url == url && endpoint.status == 'enabled'
          end
        end

        def missing(endpoint)
          endpoint.enabled_events.include?('*') ? [] : WebhookEvents.all - endpoint.enabled_events
        end

        # Events can be changed on an endpoint, and its signing secret stays the same.
        def repair(endpoint, apply)
          lacking = missing(endpoint)
          return say(true, "#{endpoint.id} is on #{API_VERSION} and sends every event needed") if lacking.empty?
          return say(false, "#{endpoint.id} is missing: #{lacking.join(', ')}") unless apply

          add_events(endpoint)
          say(true, "#{endpoint.id}: added #{lacking.join(', ')}")
        end

        def add_events(endpoint)
          events = (endpoint.enabled_events | WebhookEvents.all).sort
          @client.v1.webhook_endpoints.update(endpoint.id, { enabled_events: events })
        end

        def create(url, apply, secret_file)
          return say(false, "no endpoint for #{url} on #{API_VERSION}; APPLY=true creates one") unless apply
          return say(false, 'set SECRET_FILE to a new file for the signing secret') if secret_file.to_s.empty?

          # Opened before the call: a path that cannot be written must not leave an endpoint whose secret is lost.
          File.open(secret_file, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
            endpoint = @client.v1.webhook_endpoints.create({ url:, api_version: API_VERSION, enabled_events: WebhookEvents.all })
            file.write(endpoint.secret)
            say(true, "created #{endpoint.id}; its signing secret is in #{secret_file} (set STRIPE_SIGNING_SECRET from it, then delete it)")
          end
        rescue Errno::EEXIST
          say(false, "#{secret_file} already exists")
        end

        def retire(endpoints, disable)
          endpoints.each do |endpoint|
            @client.v1.webhook_endpoints.update(endpoint.id, { disabled: true }) if disable
            state = disable ? 'disabled' : 'still enabled (DISABLE_OTHERS=true disables it)'
            @messages << "#{endpoint.id} on #{endpoint.api_version} is #{state}"
          end
        end

        def say(success, message)
          @messages << message
          success
        end
      end
    end
  end
end
