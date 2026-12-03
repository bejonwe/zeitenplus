# frozen_string_literal: true

module LalabasePlus
  module ExternalRefs
    # Looks one external id up for a token and answers the record it belongs to,
    # but only when the token's holder may read that record.
    #
    # Reach is checked twice, in the order the REST base controller uses: the
    # token reaches the organisation and the project, and the Pundit policy
    # allows reading the ticket or the comment. Anything outside either answers
    # nil, so the controller can return the same 404 as a missing id.
    class Lookup
      def self.call(user:, token:, kind:, value:)
        new(user: user, token: token, kind: kind, value: value).call
      end

      def initialize(user:, token:, kind:, value:)
        @user = user
        @token = token
        @kind = kind.to_s.strip
        @value = value.to_s.strip
      end

      # @return [Array(LalabasePlus::ExternalRef, Ticket|Post), nil]
      def call
        return nil if @kind.blank? || @value.blank?

        candidates.each do |ref|
          organisation = Organisation.find_by(id: ref.organisation_id)
          next if organisation.nil?
          next unless @token.accessible_organisation?(organisation)

          found = ActsAsTenant.with_tenant(organisation) { readable_pair(ref, organisation) }
          return found if found
        end
        nil
      end

      private

      def candidates
        ActsAsTenant.without_tenant do
          ExternalRef.where(organisation_id: @token.reach.organisation_ids, kind: @kind, value: @value)
                     .order(created_at: :desc, id: :desc)
                     .to_a
        end
      end

      def readable_pair(ref, organisation)
        record = ref.record
        return nil if record.nil?

        case record
        when Ticket
          return nil unless readable_ticket?(record, organisation)
          return nil unless Pundit.policy!(@user, record).show?

          [ref, record]
        when Post
          return nil unless record.ticket && readable_ticket?(record.ticket, organisation)
          return nil unless Pundit.policy!(@user, record).show?

          [ref, record]
        end
      end

      def readable_ticket?(ticket, organisation)
        ::Tickets::ReadableForToken.call(
          user: @user, organisation: organisation, relation: Ticket.where(id: ticket.id), token: @token
        ).exists?
      end
    end
  end
end
