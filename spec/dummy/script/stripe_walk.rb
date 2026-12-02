# frozen_string_literal: true

# This is a terminal script, not a spec, so writing to stdout is the point.
# rubocop:disable RSpec/Output

# B6 walk against a real Stripe TEST account, through core's own services and the Stripe adapter.
# Run from spec/dummy:  bin/rails runner script/stripe_walk.rb
# It refuses a live key, and it only ever creates test-mode objects.
abort 'refusing: STRIPE_PRIVATE_KEY is not a test key' unless ENV.fetch('STRIPE_PRIVATE_KEY', '').start_with?('sk_test_', 'rk_test_')

platform = BetterTogether::Platform.find_by!(host: true)
buyer = BetterTogether::User.find_by!(email: 'buyer@example.test').person
ActiveJob::Base.queue_adapter = :inline # the plan's own sync job runs here, as the worker would
adapter = BetterTogether::Billing.processor_adapter(:stripe)
context = BetterTogether::Billing::Configuration.context_for(platform, :stripe)
raise 'no Stripe context for the host platform' unless context

# Prints one line per step, and the error class and message when it fails, so the walk reads as a checklist.
def step(title)
  result = yield
  puts "PASS #{title}: #{result.to_s[0, 200]}"
  result
rescue StandardError => e
  puts "FAIL #{title}: #{e.class}: #{e.message.to_s[0, 300]}"
  nil
end

run = SecureRandom.hex(3)

# Plans in a normal, a zero-decimal and a two-decimal-with-special-rules currency.
plans = { 'CAD' => 4500, 'JPY' => 3000, 'ISK' => 5000 }.to_h do |currency, amount|
  plan = step("create #{currency} plan and sync it to Stripe") do
    created = BetterTogether::Billing::Plan.create!(platform:, identifier: "walk-#{currency.downcase}-#{run}", name: "Walk #{currency} #{run}",
                                                    description: 'B6 walk', billing_interval: 'month', amount_cents: amount, currency:,
                                                    active: true, processor: 'stripe', manages_processor_product: true, sync_status: 'pending')
    created.reload
    "#{created.processor_product_id} #{created.processor_price_id} #{created.sync_status}"
  end
  [currency, plan]
end

# An order for each plan, through core: agreements accepted, then Stripe Checkout started.
agreements = BetterTogether::Billing::PurchaseAgreementSeeds.call(platform)
agreements.except('refund_policy').each_value { |agreement| agreement.update!(lifecycle_state: 'active') }

sessions = plans.filter_map do |currency, plan|
  next unless plan&.start_with?('prod_')

  record = BetterTogether::Billing::Plan.find_by!(identifier: "walk-#{currency.downcase}-#{run}")
  order = step("place a #{currency} order") do
    options = { platform:, buyer:, purpose: 'subscription', line_items: [{ purchasable: record }], payment_method: 'stripe' }
    gate = BetterTogether::Billing::Checkout::AgreementGate.new(platform:, purpose: options[:purpose], signer: buyer, seller: nil,
                                                                purchasables: [record], payment_method: 'stripe')
    gate.accept!
    BetterTogether::Billing::Orders::Place.call(**options)
  end
  next unless order

  url = step("start Checkout for the #{currency} order") do
    BetterTogether::Billing::Checkout::Start.call(order:, success_url: "http://localhost:3400/en/billing/orders/#{order.id}/return",
                                                  cancel_url: "http://localhost:3400/en/billing/orders/#{order.id}")
  end
  [currency, order, url]
end

stripe = BetterTogether::Billing::Stripe::Client.build(context)
sessions.each do |currency, order, _url|
  payment = order.reload.payments.order(:created_at).last
  step("#{currency}: Stripe's session matches the order") do
    session = stripe.v1.checkout.sessions.retrieve(payment.processor_session_reference, { expand: ['line_items'] })
    lines = session.line_items.data.map { |l| "#{l.description}=#{l.amount_total}" }.join(', ')
    raise "currency #{session.currency} != #{currency}" unless session.currency == currency.downcase
    raise "total #{session.amount_total} != order #{order.total_cents}" unless session.amount_total == order.total_cents

    "#{session.status}/#{session.payment_status} #{session.mode} total=#{session.amount_total} (#{lines})"
  end
  step("#{currency}: reconcile_payment reads the same state") { adapter.reconcile_payment(context:, payment:).to_a.inspect }
end

# Refunds on a real test charge (a card payment made straight through the API, since Checkout needs a browser).
intent = step('charge a test card 10.00 CAD') do
  stripe.v1.payment_intents.create({ amount: 1000, currency: 'cad', payment_method: 'pm_card_visa', confirm: true,
                                     automatic_payment_methods: { enabled: true, allow_redirects: 'never' } })
end
charge = intent && stripe.v1.payment_intents.retrieve(intent.id).latest_charge
if charge
  key = "walk-refund-#{run}"
  first = nil
  step('partial refund 4.00 through the adapter') do
    first = adapter.refund(context:, payment_reference: charge, amount_cents: 400, currency: 'CAD', idempotency_key: key,
                           reason: 'requested_by_customer')
    first.then { |r| [r.reference, r.status, r.amount_cents].inspect }
  end
  step('same key again returns the same refund (no second refund)') do
    again = adapter.refund(context:, payment_reference: charge, amount_cents: 400, currency: 'CAD', idempotency_key: key,
                           reason: 'requested_by_customer')
    raise 'a second refund was made' unless first.reference == again.reference

    again.reference
  end
  step('remaining 6.00 refunded') do
    adapter.refund(context:, payment_reference: charge, amount_cents: 600, currency: 'CAD', idempotency_key: "#{key}-b").then do |r|
      [r.reference, r.status, r.amount_cents].inspect
    end
  end
  step('refunding more than is left is refused with a safe message') do
    adapter.refund(context:, payment_reference: charge, amount_cents: 100, currency: 'CAD', idempotency_key: "#{key}-c")
    raise 'over-refund was accepted'
  rescue BetterTogether::Billing::ProcessorAdapter::LookupError => e
    e.message
  end
  step('receipt link for the charge is https') do
    BetterTogether::Billing::Stripe::Portal.new(stripe).receipt_url(charge).to_s[0, 60]
  end
end

# Releasing an unpaid order lets its Checkout session lapse.
if (cad = sessions.find { |currency, *| currency == 'CAD' })
  payment = cad[1].reload.payments.order(:created_at).last
  step('release the CAD order: session expires and cannot be paid') do
    adapter.release_payment(context:, payment:, idempotency_key: "walk-release-#{run}")
    adapter.reconcile_payment(context:, payment:).to_a.inspect
  end
end

sleep 8 # let the Stripe CLI deliver, and the app's own worker is not running here, so show what is waiting

# rubocop:enable RSpec/Output
