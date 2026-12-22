# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Turns one logged Stripe event into a change in core. The payload only says which Stripe object to look at: the object
      # is fetched again and core acts on what Stripe says now, so a forged, replayed or out-of-order event cannot grant or
      # take anything away.
      class Events # rubocop:disable Metrics/ClassLength
        HANDLERS = {
          'checkout.session.completed' => :session_paid,
          'checkout.session.async_payment_succeeded' => :session_paid,
          'checkout.session.async_payment_failed' => :session_failed,
          'checkout.session.expired' => :session_expired,
          'payment_intent.payment_failed' => :intent_failed,
          'refund.created' => :refund_changed,
          'refund.updated' => :refund_changed,
          'refund.failed' => :refund_changed,
          'charge.dispute.created' => :dispute_opened,
          'charge.dispute.closed' => :dispute_closed,
          'invoice.paid' => :invoice_paid,
          'invoice.payment_failed' => :invoice_failed
        }.freeze
        TYPES = HANDLERS.keys.map { |type| "stripe.#{type}" }.freeze
        # Pay mirrors the charge from its own webhook; give it a few tries before linking without it.
        PAY_SYNC_ATTEMPTS = 3

        def initialize(client, event:, context:)
          @client = client
          @event = event
          @context = context
          @checkout = Checkout.new(client)
          @charges = Charges.new(client)
        end

        def call
          handler = HANDLERS[type]
          return ignored("stripe #{type} is not handled") unless handler

          send(handler)
        end

        private

        attr_reader :event, :context

        def type = event.event_type.to_s.delete_prefix('stripe.')
        def object = event.payload.to_h.deep_stringify_keys.dig('data', 'object').to_h

        # One-time payments and the first payment of a subscription.
        def session_paid
          payment = payment_for_session or return missing_payment
          session = @checkout.fetch(object['id'])
          return ignored('the session does not belong to this payment') unless ours?(session.metadata, payment)
          return processing(payment) unless session.payment_status == 'paid'

          settle(payment, session)
        end

        def settle(payment, session)
          charge = session_charge(payment, session)
          pay_charge = pay_charge_for(charge)
          return waiting('pay_charge_missing') if charge && pay_charge.nil? && event.attempt_count.to_i < PAY_SYNC_ATTEMPTS

          Payments::Succeed.call(payment, reference: charge || session.id, amount_cents: session.amount_total, pay_charge:,
                                          taxes: session_taxes(session))
          adopt(payment, session) || done(:processed, :payment_succeeded, payment)
        end

        # What Stripe charged by rate; nil when the tax was not billed as rates, so core keeps what it worked out.
        def session_taxes(session)
          return unless session.metadata && session.metadata['bt_tax_mode'] == 'rates'

          breakdown = session[:total_details] && session[:total_details][:breakdown]
          return unless breakdown

          breakdown[:taxes].map do |tax|
            ChargedTax.new(rate_ref: tax[:rate].metadata.to_h.stringify_keys[TaxRates::REF], amount_cents: tax[:amount])
          end
        end

        # The session's charge; a payment already saved with the session id is put right on a redelivery.
        def session_charge(payment, session)
          charge = @charges.for_session(session)
          @charges.repair(payment, charge) if charge && payment.processor_reference.to_s.start_with?(Charges::SESSION_PREFIX)
          charge
        end

        # Binds the subscription Stripe made to the order that bought it, once Pay has mirrored it.
        def adopt(payment, session)
          return unless session.mode == 'subscription'

          pay_subscription = pay_subscription_for(session.subscription)
          return waiting('pay_subscription_missing') unless pay_subscription

          Subscriptions::Adopt.call(pay_subscription:, order: payment.order)
          done(:processed, :subscription_started, payment)
        rescue Subscriptions::Adopt::Refused => e
          done(:alerted, nil, payment, e.message)
        end

        def session_failed
          payment = payment_for_session or return replaced_or_missing

          Payments::Fail.call(payment, failure_code: 'declined')
          done(:alerted, :payment_failed, payment)
        end

        # The buyer let the session lapse. The order stays open and can be paid again.
        def session_expired
          payment = payment_for_session or return replaced_or_missing

          fail_unless_replaced(payment)
        end

        # A newer session is opened while the payment is locked, with the earlier one expired first, so the payment just
        # found may have moved on by the time the lock is ours. `with_lock` reads it again.
        def fail_unless_replaced(payment)
          payment.with_lock do
            next replaced_or_missing unless payment.processor_session_reference == object['id'].to_s

            Payments::Fail.call(payment, failure_code: 'expired')
            done(:processed, :payment_expired, payment)
          end
        end

        def intent_failed
          intent = @client.v1.payment_intents.retrieve(object['id'])
          return ignored('the payment went through after all') if intent.status == 'succeeded'

          payment = payment_for_id(intent.metadata['bt_payment_id']) or return missing_payment(intent.metadata)
          Payments::Fail.call(payment, failure_code: 'declined')
          done(:alerted, :payment_failed, payment)
        end

        # A refund is fetched again and acted on by what Stripe says now. One core made (by approving a request) is found by its
        # Stripe id and settled; one made in the Stripe dashboard is recorded here, so the order and credit follow it.
        def refund_changed
          refund = @client.v1.refunds.retrieve(object['id'])
          payment = payment_for_charge(refund.charge) or return ignored('the refund is not for a payment of ours')
          status = Refunding.status(refund.status)
          record = payment.refunds.find_by(processor_reference: refund.id) || record_refund(payment, refund, status)
          settle_refund(record, status, payment)
        end

        def record_refund(payment, refund, status)
          Refunds::Record.call(payment:, amount_cents: refund.amount, idempotency_key: "stripe:#{refund.id}", status:,
                               processor_reference: refund.id)
        end

        def settle_refund(record, status, payment)
          case status
          when 'succeeded' then Refunds::Resolve.call(record, status:) && done(:processed, :refund_issued, payment)
          when 'failed' then Refunds::Resolve.call(record, status:) && done(:alerted, :refund_failed, payment)
          else done(:processed, nil, payment, 'the refund is still pending at Stripe')
          end
        end

        # Money a buyer disputed is the operators' to answer at Stripe, so opening one is an alert and nothing is reversed here.
        def dispute_opened
          dispute = @client.v1.disputes.retrieve(object['id'])
          payment = payment_for_charge(dispute.charge) or return ignored('the dispute is not for a payment of ours')

          done(:alerted, :dispute_opened, payment)
        end

        def dispute_closed
          dispute = @client.v1.disputes.retrieve(object['id'])
          payment = payment_for_charge(dispute.charge) or return ignored('the dispute is not for a payment of ours')

          done(dispute.status == 'won' ? :processed : :alerted, :dispute_resolved, payment, "the dispute was #{dispute.status}")
        end

        # Stripe renews a subscription by itself, so its state stays Pay's (see Subscriptions::Adopt): a paid renewal invoice means
        # the subscription has moved to its next period, and a failed one that it is past due. Either way Pay's row is brought up to
        # date from what Stripe says now; core recomputes access when that row changes.
        # The first invoice is settled through its Checkout session.
        def invoice_paid
          result = renewed(:processed, :subscription_renewing)
          return result unless result.status == :processed

          record_renewal || result
        end

        # A paid renewal is an order in core. Nil when it was recorded or there is nothing to record.
        def record_renewal
          term = renewing_term or return
          renewal = RenewalOrder.new(@client, charges: @charges)
          invoice = renewal.paid_invoice(object['id']) or return
          charge = renewal.charge_for(invoice)
          pay_charge = pay_charge_for(charge)
          return waiting('pay_charge_missing') if charge && pay_charge.nil? && event.attempt_count.to_i < PAY_SYNC_ATTEMPTS

          renewal.record(term:, invoice:, charge:, pay_charge:)
          nil
        end

        def renewing_term
          pay_subscription = pay_subscription_for(invoice_subscription_id)
          SubscriptionTerm.find_by(platform_id: context.platform.id, pay_subscription_id: pay_subscription.id)
        end

        def invoice_failed
          renewed(:alerted, :subscription_past_due)
        end

        def renewed(status, kind)
          return ignored('the first invoice is settled through its Checkout session') if object['billing_reason'] == 'subscription_create'

          id = invoice_subscription_id or return ignored('the invoice is not for a subscription')
          pay_subscription = pay_subscription_for(id) or return waiting_for_subscription

          sync_subscription(pay_subscription)
          order = Order.find_by(pay_subscription_id: pay_subscription.id)
          EventResult.new(status:, outcome_kind: kind, subject: order, billable_owner: order&.buyer)
        end

        # Stripe puts the subscription on the invoice directly, or under `parent` in newer API versions.
        def invoice_subscription_id
          (object['subscription'] || object.dig('parent', 'subscription_details', 'subscription')).presence
        end

        # Fetched with this platform's own client, so Pay never reaches for a global key.
        def sync_subscription(pay_subscription)
          stripe = @client.v1.subscriptions.retrieve(pay_subscription.processor_id)
          ::Pay::Stripe::Subscription.sync(pay_subscription.processor_id, object: stripe)
        end

        def waiting_for_subscription
          return waiting('pay_subscription_missing') if event.attempt_count.to_i < PAY_SYNC_ATTEMPTS

          ignored('the subscription is not one of ours')
        end

        def payment_for_charge(charge) = @charges.payment_for(charge, platform: context.platform)

        def payment_for_session
          Payment.where(processor: 'stripe', processor_session_reference: object['id'].to_s)
                 .find { |payment| payment.order.platform_id == context.platform.id }
        end

        def payment_for_id(id)
          payment = Payment.find_by(id: id.presence, processor: 'stripe')
          payment if payment&.order&.platform_id == context.platform.id
        end

        def ours?(metadata, payment) = metadata && metadata['bt_payment_id'].to_s == payment.id.to_s

        def pay_charge_for(charge)
          return if charge.blank?

          Pay::Charge.joins(:customer).where(pay_customers: { platform_id: context.platform.id }).find_by(processor_id: charge)
        end

        def pay_subscription_for(id)
          return if id.blank?

          Pay::Subscription.joins(:customer).where(pay_customers: { platform_id: context.platform.id }).find_by(processor_id: id.to_s)
        end

        # Paying again expires the earlier session on purpose, so its expiry or failure arrives for a session the payment no longer
        # holds. Nothing is left to do for it, and waiting would only retry until it dead-letters. A session that was PAID is never
        # treated this way: money taken on a replaced session must stay a visible retry, not be dropped.
        def replaced_or_missing
          payment_id = object['metadata'].to_h['bt_payment_id']
          return ignored('the session was replaced by a newer one for the same payment') if payment_for_id(payment_id)

          missing_payment
        end

        # An event for an object we made carries our ids, so a missing payment may only be one we have not saved yet.
        def missing_payment(metadata = object['metadata'])
          return waiting('payment_not_recorded') if metadata.to_h['bt_payment_id'].present?

          ignored("stripe #{type} is not for a payment of ours")
        end

        def ignored(message) = EventResult.new(status: :ignored, message:)
        def processing(payment) = done(:processed, :payment_processing, payment)
        def waiting(reason) = EventResult.new(status: :retry, retry_reason: reason)

        def done(status, kind, payment, message = nil)
          EventResult.new(status:, outcome_kind: kind, subject: payment.order, billable_owner: payment.order.buyer, message:)
        end
      end
    end
  end
end
