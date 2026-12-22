# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Finds the charge behind a payment. A subscription Checkout Session has no payment intent: its money is on the first
      # invoice. Payments saved with the session id (`cs_...`) before this was known are repaired when a refund or dispute needs them.
      class Charges
        SESSION_PREFIX = 'cs_'

        def initialize(client)
          @client = client
        end

        # The charge that paid this session (fetched with its payment intent), or nil when none did (a zero total).
        def for_session(session)
          intent = session[:payment_intent]
          return latest_charge(intent) if intent

          for_invoice(id_of(session[:invoice]))
        end

        # What to send Stripe for a payment's saved reference: the charge, repairing the payment on the way.
        def charge_for(reference, platform:)
          return reference unless reference.to_s.start_with?(SESSION_PREFIX)

          session = @client.v1.checkout.sessions.retrieve(reference, { expand: ['payment_intent'] })
          charge = for_session(session) or raise ProcessorAdapter::LookupError, 'Stripe has no charge for this payment.'
          saved_as(reference, platform).each { |payment| repair(payment, charge) }
          charge
        end

        # The platform's Stripe payment a charge paid, however its reference was saved.
        def payment_for(charge, platform:)
          return if charge.blank?

          saved_as(charge.to_s, platform).first || repaired_payment(charge.to_s, platform)
        end

        def repair(payment, charge)
          pay_charge = Pay::Charge.joins(:customer).where(pay_customers: { platform_id: payment.platform_id }).find_by(processor_id: charge)
          payment.update!(processor_reference: charge, pay_charge: payment.pay_charge || pay_charge)
          payment
        end

        # The charge that paid an invoice, or nil when none did.
        def for_invoice(invoice_id)
          return if invoice_id.blank?

          paid = @client.v1.invoice_payments.list({ invoice: invoice_id, status: 'paid', expand: ['data.payment.payment_intent'] })
          paid.data.filter_map { |item| charge_of(item.payment) }.first
        end

        private

        def charge_of(payment)
          payment[:type] == 'charge' ? id_of(payment[:charge]) : latest_charge(payment[:payment_intent])
        end

        def latest_charge(intent)
          intent = @client.v1.payment_intents.retrieve(intent) if intent.is_a?(String)
          id_of(intent && intent[:latest_charge])
        end

        def id_of(value) = (value.respond_to?(:id) ? value.id : value).presence

        def saved_as(reference, platform)
          Payment.where(processor: 'stripe', processor_reference: reference).select { |payment| payment.order.platform_id == platform.id }
        end

        # A charge nobody saved may be the first invoice of a subscription whose payment still holds the session id.
        def repaired_payment(charge, platform)
          return unless Payment.where(processor: 'stripe', platform_id: platform.id)
                               .where(Payment.arel_table[:processor_reference].matches("#{SESSION_PREFIX}%")).exists?

          session_id = first_invoice_session(charge) or return
          payment = saved_as(session_id, platform).first
          payment && repair(payment, charge)
        end

        def first_invoice_session(charge)
          invoice = invoice_paid_by(charge)
          return unless invoice && invoice[:billing_reason] == 'subscription_create'

          subscription = invoice_subscription(invoice) or return
          @client.v1.checkout.sessions.list({ subscription: }).data.first&.id
        end

        def invoice_paid_by(charge)
          intent = id_of(@client.v1.charges.retrieve(charge)[:payment_intent]) or return
          paid = @client.v1.invoice_payments.list({ payment: { type: 'payment_intent', payment_intent: intent } }).data.first
          paid && @client.v1.invoices.retrieve(id_of(paid[:invoice]))
        end

        def invoice_subscription(invoice)
          parent = invoice[:parent]
          details = parent && parent[:subscription_details]
          id_of(details && details[:subscription])
        end
      end
    end
  end
end
