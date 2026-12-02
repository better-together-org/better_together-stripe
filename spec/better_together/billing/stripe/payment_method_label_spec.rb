# frozen_string_literal: true

require 'rails_helper'

# "Stripe" means nothing to most buyers, so the method is offered as a credit card. A host renames it by setting
# better_together.billing.plans.payment_method_names.stripe in its own locale files.
RSpec.describe 'Stripe payment method label', type: :helper do
  before { helper.extend(BetterTogether::BillingHelper) }

  it 'defaults to a name a buyer recognises' do
    expect(helper.billing_payment_method_label('stripe')).to eq('Credit card')
  end

  it 'is translated' do
    expect(I18n.t('better_together.billing.plans.payment_method_names.stripe', locale: :fr)).to eq('Carte de crédit')
  end

  it 'can be renamed by the host app' do
    I18n.backend.store_translations(:en, better_together: { billing: { plans: { payment_method_names: { stripe: 'Card or Apple Pay' } } } })

    expect(helper.billing_payment_method_label('stripe')).to eq('Card or Apple Pay')
  ensure
    I18n.backend.reload!
  end
end
