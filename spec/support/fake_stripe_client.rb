# frozen_string_literal: true

# A recording stand-in for ::Stripe::StripeClient. Each resource keeps its calls and returns real ::Stripe objects,
# so the adapter is tested against the SDK's own types without a network.
class FakeStripeClient # rubocop:disable Metrics/ClassLength
  Resource = Struct.new(:calls, :builder, :listing) do
    def create(params, opts = {}) = record(:create, params, opts) { remember(params.merge(id: next_id)) }
    def update(id, params, opts = {}) = record(:update, params, opts, id) { remember(known(id).merge(params).merge(id:)) }
    def expire(id, params, opts = {}) = record(:expire, params, opts, id) { builder.call(id:, status: 'expired') }
    def retrieve(id, *) = record(:retrieve, {}, {}, id) { known(id).empty? ? builder.call(id:) : remember(known(id)) }
    def list(params = {}, *) = record(:list, params, {}) { page(listing.call(params)) }

    private

    def page(data) = ::Stripe::ListObject.construct_from(data:, has_more: false)

    # Stripe returns the whole object on every call, so what was created is what an update or a later read returns.
    def remember(attrs) = builder.call(attrs).tap { (@made ||= {})[attrs[:id]] = attrs }
    def known(id) = (@made ||= {})[id] || {}

    def next_id = "#{builder.call({}).class.name.demodulize.downcase}_#{calls.count { |c| c[:verb] == :create } + 1}"

    def record(verb, params, opts, id = nil)
      calls << { verb:, id:, params:, opts: }
      result = yield
      raise result if result.is_a?(Exception)

      result
    end
  end

  Checkout = Struct.new(:sessions)

  attr_reader :products, :prices, :customers, :checkout, :payment_intents, :refunds, :disputes, :billing_portal, :charges, :subscriptions,
              :invoices, :invoice_payments, :tax_rates

  def initialize(product: nil, price_list: [], product_list: [], session: {}, intent: {}, refund: {}, dispute: {}, charge: {},
                 subscription: {}, invoice: {}, invoice_payments: [], session_list: [], tax_rate_list: [])
    @tax_rate_list = tax_rate_list
    @invoice = invoice
    @invoice_payment_list = invoice_payments
    @session_list = session_list
    @subscription = subscription
    @charge = charge
    @refund = refund
    @dispute = dispute
    @stored_product = product
    @session = session
    @intent = intent
    build_resources(product_list, price_list)
  end

  def build_resources(product_list, price_list)
    @products = Resource.new([], method(:build_product), ->(_) { product_list })
    @prices = Resource.new([], method(:build_price), ->(_) { price_list })
    @customers = Resource.new([], method(:build_customer), ->(_) { [] })
    @payment_intents = Resource.new([], method(:build_intent), ->(_) { [] })
    build_refund_resources
    build_checkout_resource
  end

  def build_checkout_resource
    @checkout = Checkout.new(Resource.new([], method(:build_session), ->(_) { @session_list }))
    build_invoice_resources
  end

  def build_invoice_resources
    @tax_rates = Resource.new([], method(:build_tax_rate), ->(_) { @tax_rate_list })
    @invoices = Resource.new([], method(:build_invoice), ->(_) { [] })
    @invoice_payments = Resource.new([], method(:build_invoice), ->(_) { @invoice_payment_list })
  end

  Portal = Struct.new(:sessions)

  def build_refund_resources
    @charges = Resource.new([], method(:build_charge), ->(_) { [] })
    @billing_portal = Portal.new(Resource.new([], method(:build_portal_session), ->(_) { [] }))
    @refunds = Resource.new([], method(:build_refund), ->(_) { [] })
    @subscriptions = Resource.new([], method(:build_subscription), ->(_) { [] })
    @disputes = Resource.new([], method(:build_dispute), ->(_) { [] })
  end

  def v1 = self

  private

  def build_tax_rate(attrs)
    listed = @tax_rate_list.find { |rate| rate[:id] == attrs[:id] } || {}
    ::Stripe::TaxRate.construct_from({ object: 'tax_rate', active: true, metadata: {} }.merge(listed).merge(attrs))
  end

  def build_invoice(attrs) = ::Stripe::Invoice.construct_from({ object: 'invoice' }.merge(@invoice).merge(attrs))

  def build_product(attrs)
    base = @stored_product || {}
    ::Stripe::Product.construct_from({ object: 'product', active: true, metadata: {} }.merge(base).merge(attrs))
  end

  def build_customer(attrs) = ::Stripe::Customer.construct_from({ object: 'customer' }.merge(attrs))

  def build_intent(attrs)
    base = { object: 'payment_intent', status: 'requires_payment_method', metadata: {} }
    ::Stripe::PaymentIntent.construct_from(base.merge(@intent).merge(attrs))
  end

  def build_charge(attrs)
    ::Stripe::Charge.construct_from({ object: 'charge', receipt_url: 'https://pay.stripe.test/receipts/r_1' }.merge(@charge).merge(attrs))
  end

  def build_portal_session(attrs)
    ::Stripe::BillingPortal::Session.construct_from({ object: 'billing_portal.session',
                                                      url: 'https://billing.stripe.test/p/s_1' }.merge(attrs))
  end

  def build_refund(attrs)
    base = { object: 'refund', status: 'succeeded', amount: 4500, charge: 'ch_1' }
    ::Stripe::Refund.construct_from(base.merge(@refund).merge(attrs))
  end

  def build_dispute(attrs)
    base = { object: 'dispute', status: 'needs_response', charge: 'ch_1' }
    ::Stripe::Dispute.construct_from(base.merge(@dispute).merge(attrs))
  end

  def build_session(attrs)
    base = { object: 'checkout.session', status: 'open', payment_status: 'unpaid', url: 'https://checkout.stripe.test/c/pay',
             expires_at: 1.hour.from_now.to_i }
    ::Stripe::Checkout::Session.construct_from(base.merge(@session).merge(attrs))
  end

  def build_subscription(attrs)
    base = { object: 'subscription', status: 'active', customer: 'cus_1', created: 1_700_000_000, metadata: {},
             items: { object: 'list', has_more: false, data: [{ price: { id: 'price_1' }, quantity: 1, current_period_start: 1_700_000_000,
                                                                current_period_end: 1_702_592_000 }] } }
    ::Stripe::Subscription.construct_from(base.merge(@subscription).merge(attrs))
  end

  def build_price(attrs)
    recurring = attrs[:recurring]
    ::Stripe::Price.construct_from({ object: 'price', active: true, metadata: {} }.merge(attrs).merge(recurring: recurring))
  end
end
