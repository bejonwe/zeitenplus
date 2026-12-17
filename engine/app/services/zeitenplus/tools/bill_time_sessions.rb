# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ bill_time_sessions — puts time entries into the Abrechnung of one
    # invoice number and marks it billed, through the same rule object as
    # POST /api/plus/v1/time_sessions/bill (Zeitenplus::TimeSessions::Billing).
    #
    # Admin write: hidden by the MCP+ dispatcher from tokens without the R9
    # grant, and refused here when a call arrives anyway. Token-scoped and
    # record-mode: the rule object asks every policy question through
    # authorize!, which marks the D7 tripwire; a denial is the seam's
    # "Not authorized.". Mutating, so a read-only token never sees or runs it.
    class BillTimeSessions < Base
      def self.scope_mode
        :token
      end

      def self.requires_actor?
        true
      end

      def self.mutating?
        true
      end

      def self.admin?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.tool_name
        'bill_time_sessions'
      end

      def self.foreign_text
        'time entry descriptions, tag names, the names of people and the name of the billing'
      end

      def self.description
        'Puts time entries into the billing (Abrechnung) of one invoice number and marks it billed, ' \
          'all or nothing. The billing is found by invoice_number in the organisation of the entries: ' \
          'if there is none it is created (action created_and_billed); an unbilled one takes the entries ' \
          'and is billed (assigned_and_billed; entries it already held are billed too and listed in ' \
          'other_session_ids); a billed one that already holds every entry answers already_billed and ' \
          'writes nothing, so a repeated call is safe. Refused with a reason: entries not found ' \
          '(sessions_not_found), of several organisations (mixed_organisations), billed outside this ' \
          'billing (sessions_billed), in another unbilled billing (sessions_in_other_group, unless ' \
          'move_from_other_groups is true), a billed billing that lacks some entries ' \
          '(invoice_already_billed), or an unbilled billing holding entries outside this token\'s ' \
          'project scope (group_outside_reach). dry_run: true checks everything and answers ' \
          'would_create_and_bill or would_assign_and_bill without writing. Needs a token with ' \
          'admin writes and an Admin or Finance user; a user who is not an admin bills only their ' \
          'own entries. Returns action, dry_run, billing, other_session_ids and the time entries as JSON.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            invoice_number: { type: 'string',
                              description: 'The invoice number, e.g. "RE-2026-1578": 1 to 64 characters, no ' \
                                           'spaces. Names the billing within the organisation.' },
            time_session_ids: { type: 'array', items: { type: 'string' },
                                description: 'UUIDs of the time entries to bill: 1 to 500, distinct, all of ' \
                                             'one organisation.' },
            name: { type: 'string',
                    description: 'Name of the billing when one is created. Default: the invoice number.' },
            billed_on: { type: 'string', description: 'Billing date, YYYY-MM-DD. Default: today.' },
            dry_run: { type: 'boolean',
                       description: 'true: check everything and answer what would happen, writing nothing.' },
            move_from_other_groups: { type: 'boolean',
                                      description: 'true: move entries that sit in another unbilled billing ' \
                                                   'into this one. Default false: such entries are refused.' }
          },
          required: %w[invoice_number time_session_ids]
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        unless Zeitenplus::Permissions.admin_writes?(context.token)
          return ::Lalabase::Tools::Result.new(
            error: 'This token may not make organisation admin writes.', code: :forbidden
          )
        end

        raw_args = symbolized(args)
        unknown = raw_args.keys - ::Zeitenplus::TimeSessions::Billing::INPUT_KEYS
        return ::Lalabase::Tools::Result.invalid_input("unknown arguments: #{unknown.join(', ')}") if unknown.any?

        input = raw_args.slice(*::Zeitenplus::TimeSessions::Billing::INPUT_KEYS)
        outcome = ::Zeitenplus::TimeSessions::Billing.call(
          actor: context.actor, reach: context.reach,
          authorize: ->(record, query) { authorize!(context, record, query) },
          **input
        )
        return json_result(outcome.payload) if outcome.success?

        result_for(outcome)
      end

      def self.result_for(outcome)
        case outcome.refusal
        when :sessions_not_found
          ::Lalabase::Tools::Result.new(error: outcome.message, code: :not_found, reason: :sessions_not_found)
        when :internal_error
          ::Lalabase::Tools::Result.new(error: 'billing failed: unexpected error')
        else
          ::Lalabase::Tools::Result.refused(outcome.message, reason: outcome.refusal)
        end
      end
      private_class_method :result_for
    end
  end
end
