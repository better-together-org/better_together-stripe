# frozen_string_literal: true

# A recording stand-in for ::Stripe::StripeClient. Each resource keeps its calls and returns real ::Stripe objects,
# so the adapter is tested against the SDK's own types without a network.
class FakeStripeClient
  Resource = Struct.new(:calls, :builder, :listing) do
    def create(params, opts = {}) = record(:create, params, opts) { builder.call(params.merge(id: next_id)) }
    def update(id, params, opts = {}) = record(:update, params, opts, id) { builder.call(params.merge(id:)) }
    def retrieve(id, *) = record(:retrieve, {}, {}, id) { builder.call(id:) }
    def list(params = {}, *) = record(:list, params, {}) { ::Stripe::ListObject.construct_from(data: listing.call(params)) }

    private

    def next_id = "#{builder.call({}).class.name.demodulize.downcase}_#{calls.count { |c| c[:verb] == :create } + 1}"

    def record(verb, params, opts, id = nil)
      calls << { verb:, id:, params:, opts: }
      result = yield
      raise result if result.is_a?(Exception)

      result
    end
  end

  attr_reader :products, :prices

  def initialize(product: nil, price_list: [], product_list: [])
    @stored_product = product
    @products = Resource.new([], method(:build_product), ->(_) { product_list })
    @prices = Resource.new([], method(:build_price), ->(_) { price_list })
  end

  def v1 = self

  private

  def build_product(attrs)
    base = @stored_product || {}
    ::Stripe::Product.construct_from({ object: 'product', active: true, metadata: {} }.merge(base).merge(attrs))
  end

  def build_price(attrs)
    recurring = attrs[:recurring]
    ::Stripe::Price.construct_from({ object: 'price', active: true, metadata: {} }.merge(attrs).merge(recurring: recurring))
  end
end
