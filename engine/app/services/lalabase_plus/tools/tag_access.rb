# frozen_string_literal: true

module LalabasePlus
  module Tools
    # The lookup half shared by the four tag tools: organisation from the token's
    # reach, tag from that organisation, both answering not_found rather than
    # telling a foreign id from a missing one.
    #
    # A token-wide tool runs without an ambient tenant (Mcp::ToolCall), so the
    # caller wraps every database read in ActsAsTenant.with_tenant(organisation).
    module TagAccess
      def self.organisation(context, raw_id)
        return ::Lalabase::Tools::Result.invalid_input('organisation_id is required') if raw_id.to_s.strip.empty?

        organisation_id = ::Lalabase::Uuid.dashed(raw_id)
        if organisation_id.nil?
          return ::Lalabase::Tools::Result.invalid_input(
            "invalid organisation_id #{raw_id.inspect} (expected a UUID)"
          )
        end
        return not_found('Organisation') unless context.reach&.organisation?(organisation_id)

        organisation = ::Organisation.find_by(id: organisation_id)
        organisation || not_found('Organisation')
      end

      def self.tag(organisation, raw_id)
        return not_found('Tag') if raw_id.to_s.strip.empty?

        tag_id = ::Lalabase::Uuid.dashed(raw_id)
        return not_found('Tag') if tag_id.nil?

        ActsAsTenant.with_tenant(organisation) { ::Tag.find_by(id: tag_id) } || not_found('Tag')
      end

      def self.not_found(what)
        ::Lalabase::Tools::Result.new(error: "#{what} not found or not accessible.", code: :not_found)
      end
      private_class_method :not_found
    end
  end
end
