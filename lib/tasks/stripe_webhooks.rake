# frozen_string_literal: true

namespace :better_together do
  namespace :billing do
    namespace :stripe do
      desc 'Check the webhook endpoint for URL=https://host/pay/webhooks/stripe; APPLY=true SECRET_FILE=path creates or fixes it'
      task webhook_endpoint: :environment do
        flag = ->(name) { ENV[name] == 'true' }
        live = ENV.fetch('STRIPE_PRIVATE_KEY', '').match?(/\A(sk|rk)_live_/)
        abort 'This is a LIVE key: add LIVE=true to change the live account.' if live && flag.call('APPLY') && !flag.call('LIVE')

        result = BetterTogether::Billing::Stripe::WebhookEndpoint.new(BetterTogether::Billing::Stripe::Client.build(nil)).call(
          url: ENV.fetch('URL'), apply: flag.call('APPLY'), secret_file: ENV.fetch('SECRET_FILE', nil),
          disable_others: flag.call('DISABLE_OTHERS')
        )
        puts result.messages
        exit 1 unless result.ok
      end
    end
  end
end
